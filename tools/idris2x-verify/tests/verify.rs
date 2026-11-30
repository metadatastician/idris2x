// SPDX-License-Identifier: MPL-2.0
use std::fs;
use std::io::Write;
use std::os::unix::fs::{symlink, PermissionsExt};
use std::path::PathBuf;
use std::process::{Command, Output};
use std::time::{SystemTime, UNIX_EPOCH};

struct Kit {
    root: PathBuf,
    installed: PathBuf,
}

impl Kit {
    fn new(name: &str) -> Self {
        let nonce = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap()
            .as_nanos();
        let root = std::env::temp_dir().join(format!(
            "idris2x-verify-{name}-{}-{nonce}",
            std::process::id()
        ));
        fs::create_dir(&root).unwrap();
        let tree = root.join("original");
        fs::create_dir_all(tree.join("bin")).unwrap();
        fs::create_dir_all(tree.join("lib/empty")).unwrap();
        fs::write(
            tree.join("capsule.json"),
            br#"{"name":"lesson","chez":"10.0.0"}"#,
        )
        .unwrap();
        // A Chez-only fixture answers the launcher's built-in arithmetic startup probe.
        fs::write(
            tree.join("bin/scheme"),
            b"#!/bin/sh\ncat >/dev/null\nprintf '42\\n'\n",
        )
        .unwrap();
        fs::set_permissions(tree.join("bin/scheme"), fs::Permissions::from_mode(0o755)).unwrap();
        fs::write(tree.join("lib/lesson.ipkg"), b"package lesson\n").unwrap();
        symlink("lesson.ipkg", tree.join("lib/latest")).unwrap();
        fs::hard_link(tree.join("lib/lesson.ipkg"), tree.join("lib/lesson.copy")).unwrap();
        let mut sums = fs::File::create(tree.join("sha256sums.txt")).unwrap();
        for file in ["capsule.json", "bin/scheme"] {
            writeln!(
                sums,
                "{}  {file}",
                idris2x::store::sha_file(&tree.join(file)).unwrap()
            )
            .unwrap();
        }
        let bundle = root.join("capsule.tar.gz");
        let gzip = flate2::write::GzEncoder::new(
            fs::File::create(&bundle).unwrap(),
            flate2::Compression::fast(),
        );
        let mut tar = tar::Builder::new(gzip);
        tar.follow_symlinks(false);
        for item in [
            "capsule.json",
            "bin/scheme",
            "sha256sums.txt",
            "lib/lesson.ipkg",
            "lib/latest",
        ] {
            tar.append_path_with_name(tree.join(item), item).unwrap();
        }
        tar.append_dir("lib/empty", tree.join("lib/empty")).unwrap();
        let mut h = tar::Header::new_gnu();
        h.set_entry_type(tar::EntryType::Link);
        h.set_mode(0o644);
        h.set_size(0);
        tar.append_link(&mut h, "lib/lesson.copy", "lib/lesson.ipkg")
            .unwrap();
        tar.into_inner().unwrap().finish().unwrap();
        let digest = idris2x::store::sha_file(&bundle).unwrap();
        let target = idris2x::lock::target().ok().unwrap();
        let size = bundle.metadata().unwrap().len();
        fs::write(root.join("idris2x.lock"), format!(
            r#"{{"schema":1,"toolchain":{{"idris2":"0.7.0"}},"capsules":{{"{target}":{{"sha256":"{digest}","size":{size},"urls":[]}}}}}}"#
        )).unwrap();
        let installed = root.join("cache/store").join(format!("sha256-{digest}"));
        fs::create_dir_all(installed.parent().unwrap()).unwrap();
        fs::rename(tree, &installed).unwrap();
        fs::write(installed.join(".complete"), format!("sha256:{digest}\n")).unwrap();
        Self { root, installed }
    }

    fn run(&self, args: &[&str]) -> Output {
        Command::new(env!("CARGO_BIN_EXE_idris2x-verify"))
            .args(args)
            .current_dir(&self.root)
            .env_clear()
            .env("PATH", "/usr/bin:/bin")
            .env("IDRIS2X_LOCK", self.root.join("idris2x.lock"))
            .env("IDRIS2X_CACHE", self.root.join("cache"))
            .env("IDRIS2X_OFFLINE", "1")
            .output()
            .unwrap()
    }
}

impl Drop for Kit {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.root);
    }
}

fn expect_status(out: Output, status: i32) {
    assert_eq!(
        out.status.code(),
        Some(status),
        "{}",
        String::from_utf8_lossy(&out.stderr)
    );
}

#[test]
fn checks_a_legacy_store_then_reports_added_and_missing_package_files_without_repair() {
    let kit = Kit::new("package");
    let args = ["--from", "capsule.tar.gz"];
    let out = kit.run(&args);
    assert!(String::from_utf8_lossy(&out.stdout).contains("matches the archive"));
    expect_status(out, 0);
    let extra = kit.installed.join("lib/second.ipkg");
    fs::write(&extra, "package second").unwrap();
    expect_status(kit.run(&args), 11);
    let json = Command::new(env!("CARGO_BIN_EXE_idris2x-verify"))
        .args(args)
        .current_dir(&kit.root)
        .env_clear()
        .env("IDRIS2X_CACHE", kit.root.join("cache"))
        .env("IDRIS2X_JSON", "1")
        .env("IDRIS2X_ERROR_FILE", kit.root.join("report.json"))
        .output()
        .unwrap();
    assert_eq!(json.stderr, fs::read(kit.root.join("report.json")).unwrap());
    expect_status(json, 11);
    assert_eq!(fs::read_to_string(&extra).unwrap(), "package second");
    fs::remove_file(extra).unwrap();
    fs::rename(
        kit.installed.join("lib/lesson.ipkg"),
        kit.root.join("lesson.ipkg"),
    )
    .unwrap();
    expect_status(kit.run(&args), 11);
    fs::rename(
        kit.root.join("lesson.ipkg"),
        kit.installed.join("lib/lesson.ipkg"),
    )
    .unwrap();
    fs::remove_file(kit.installed.join("lib/latest")).unwrap();
    expect_status(kit.run(&args), 11);
    symlink("lesson.ipkg", kit.installed.join("lib/latest")).unwrap();
    fs::remove_file(kit.installed.join("lib/lesson.copy")).unwrap();
    fs::copy(
        kit.installed.join("lib/lesson.ipkg"),
        kit.installed.join("lib/lesson.copy"),
    )
    .unwrap();
    expect_status(kit.run(&args), 11);
}

#[test]
fn archive_covers_unlisted_package_contents_and_its_digest_covers_trailing_bytes() {
    let kit = Kit::new("contents");
    let args = ["--from", "capsule.tar.gz"];
    let unlisted = kit.installed.join("lib/lesson.ipkg");
    fs::write(&unlisted, "package revised\n").unwrap();
    expect_status(kit.run(&args), 11);
    fs::write(&unlisted, "package lesson\n").unwrap();
    expect_status(kit.run(&args), 0);
    fs::OpenOptions::new()
        .append(true)
        .open(kit.root.join("capsule.tar.gz"))
        .unwrap()
        .write_all(b"note")
        .unwrap();
    let out = kit.run(&args);
    assert!(String::from_utf8_lossy(&out.stderr).contains("E-HASH-MISMATCH"));
    expect_status(out, 11);
    expect_status(kit.run(&[]), 2);
    expect_status(kit.run(&["--from", "missing.tar.gz"]), 2);
    assert!(unlisted.is_file());
}
