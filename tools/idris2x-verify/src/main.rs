// SPDX-License-Identifier: MPL-2.0
//! Compare an installed capsule to a caller-supplied archive under the lock's SHA-256.
#![forbid(unsafe_code)]

use idris2x::lock::{self, Pin};
use idris2x::msg::{self, host, lock as lock_fact, Fail, R};
use idris2x::store::{self, hex, plain, sha_file, write_failed};
use std::collections::BTreeMap;
use std::fs::{self, File, OpenOptions};
use std::io::{self, Read, Seek};
use std::os::unix::fs::MetadataExt;
use std::path::{Component, Path, PathBuf};

struct HashReader<R> {
    inner: R,
    hash: ring::digest::Context,
}

impl<R: Read> HashReader<R> {
    fn new(inner: R) -> Self {
        Self {
            inner,
            hash: ring::digest::Context::new(&ring::digest::SHA256),
        }
    }

    // Include trailing archive bytes, even when the tar reader stops at its end marker.
    fn finish(mut self) -> io::Result<String> {
        io::copy(&mut self, &mut io::sink())?;
        Ok(hex(self.hash.finish().as_ref()))
    }
}

impl<R: Read> Read for HashReader<R> {
    fn read(&mut self, buf: &mut [u8]) -> io::Result<usize> {
        let n = self.inner.read(buf)?;
        self.hash.update(&buf[..n]);
        Ok(n)
    }
}

enum Member {
    Directory,
    File(String),
    Symlink(PathBuf),
    Hardlink(PathBuf),
}

/// The original tar supplies even files omitted from its own checksum list. tar may omit parent directories.
fn archive_members(f: &mut impl Read) -> io::Result<BTreeMap<PathBuf, Member>> {
    let mut tar = tar::Archive::new(flate2::read::GzDecoder::new(f));
    let mut members = BTreeMap::new();
    for entry in tar.entries()? {
        let mut entry = entry?;
        let kind = entry.header().entry_type();
        let raw = entry.path()?;
        if !plain(&raw) {
            return Err(io::Error::other("invalid archive member"));
        }
        let name: PathBuf = raw
            .components()
            .filter(|c| *c != Component::CurDir)
            .collect();
        if name.as_os_str().is_empty() {
            continue;
        }
        for parent in name
            .ancestors()
            .skip(1)
            .take_while(|p| !p.as_os_str().is_empty())
        {
            members
                .entry(parent.to_owned())
                .or_insert(Member::Directory);
        }
        if kind == tar::EntryType::XGlobalHeader {
            continue;
        }
        let member = if kind.is_file() {
            Member::File(HashReader::new(&mut entry).finish()?)
        } else if kind.is_dir() {
            Member::Directory
        } else {
            let link = entry
                .link_name()?
                .ok_or_else(|| io::Error::other("missing link target"))?
                .into_owned();
            if kind.is_symlink() {
                Member::Symlink(link)
            } else if kind.is_hard_link() && plain(&link) {
                Member::Hardlink(link)
            } else {
                return Err(io::Error::other("invalid archive member type"));
            }
        };
        members.insert(name, member);
    }
    Ok(members)
}

/// Walk real directories only. Compare regular-file contents, link targets and all archive member paths.
fn first_difference(
    dir: &Path,
    mut members: BTreeMap<PathBuf, Member>,
) -> io::Result<Option<PathBuf>> {
    let mut pending = vec![PathBuf::new()];
    while let Some(parent) = pending.pop() {
        for entry in fs::read_dir(dir.join(&parent))? {
            let entry = entry?;
            let name = parent.join(entry.file_name());
            if name == Path::new(".complete") {
                continue;
            }
            let path = entry.path();
            let kind = entry.file_type()?;
            match members.remove(&name) {
                Some(Member::Directory) if kind.is_dir() => pending.push(name),
                Some(Member::File(digest)) if kind.is_file() && sha_file(&path)? == digest => {}
                Some(Member::Symlink(target))
                    if kind.is_symlink()
                        && fs::read_link(&path)?.as_os_str() == target.as_os_str() => {}
                Some(Member::Hardlink(target)) if kind.is_file() => {
                    let actual = fs::symlink_metadata(&path)?;
                    let original = match fs::symlink_metadata(dir.join(&target)) {
                        Ok(m) => m,
                        Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(Some(target)),
                        Err(e) => return Err(e),
                    };
                    if actual.dev() != original.dev() || actual.ino() != original.ino() {
                        return Ok(Some(name));
                    }
                }
                _ => return Ok(Some(name)),
            }
        }
    }
    Ok(members.into_keys().next())
}

// Both GC and the launcher coordinate using this same per-digest file. Some older caches
// restored from just store/ need their otherwise empty coordination files recreated.
fn shared_lease(cache: &Path, digest: &str) -> R<File> {
    let locks = cache.join("locks");
    let path = locks.join(format!("sha256-{digest}.lock"));
    let file = File::open(&path)
        .or_else(|e| {
            if e.kind() != io::ErrorKind::NotFound {
                return Err(e);
            }
            fs::create_dir_all(&locks)?;
            OpenOptions::new()
                .read(true)
                .write(true)
                .create(true)
                .truncate(false)
                .open(&path)
        })
        .map_err(|e| write_failed("opening the capsule lock", &e, &path))?;
    file.lock_shared()
        .map_err(|e| write_failed("taking the capsule lock", &e, &path))?;
    Ok(file)
}

fn archive_inventory(source: &Path, pin: &Pin) -> R<BTreeMap<PathBuf, Member>> {
    if !source.is_file() {
        return Err(Fail::UsageNoSuchFile {
            path: host(source.display().to_string()).into(),
            dir: host(lock::cwd()).into(),
        });
    }
    let reading = |e| write_failed("reading the capsule", &e, source);
    let mut file = File::open(source).map_err(reading)?;
    let size = file.metadata().map_err(reading)?.len();
    let check = |digest: String| {
        if digest == pin.digest {
            return Ok(());
        }
        Err(Fail::HashMismatchBundle {
            want: lock_fact(format!("sha256:{}", pin.digest)).into(),
            got: host(format!("sha256:{digest}")).into(),
            bytes: lock_fact(format!("{size} bytes (the lock says {})", pin.size)).into(),
            source: host(source.display().to_string()).into(),
            lock: host(&pin.lock).into(),
        })
    };
    // Check before decompression. Hash the exact stream used to form the inventory as well,
    // so replacing or editing the input during the check cannot bless a different inventory.
    check(HashReader::new(&mut file).finish().map_err(reading)?)?;
    file.rewind().map_err(reading)?;
    let mut checked = HashReader::new(file);
    let inventory = archive_members(&mut checked);
    check(checked.finish().map_err(reading)?)?;
    inventory.map_err(|_| Fail::CapsuleInvalidTreeMismatch {
        digest: lock_fact(format!("sha256:{}", pin.digest)).into(),
    })
}

fn verify(source: &Path) -> R<()> {
    let pin = lock::resolve()?;
    let cache = store::cache()?;
    let dir = cache.join(format!("store/sha256-{}", pin.digest));
    let digest = || lock_fact(format!("sha256:{}", pin.digest)).into();
    let missing = || Fail::PinNotFoundNotInstalled { digest: digest() };
    if !dir.join(".complete").is_file() {
        return Err(missing());
    }
    let _lease = shared_lease(&cache, &pin.digest)?;
    if !fs::symlink_metadata(dir.join(".complete")).is_ok_and(|m| m.is_file()) {
        return Err(missing());
    }
    let inventory = archive_inventory(source, &pin)?;
    let modified = || Fail::HashMismatchStoreModified {
        digest: digest(),
        dir: host(dir.display().to_string()).into(),
    };
    if let Some(path) = first_difference(&dir, inventory)
        .map_err(|e| write_failed("reading the installed capsule", &e, &dir))?
    {
        if !matches!(msg::form(), msg::Form::Json) {
            eprintln!(
                "idris2x-verify: archive and store differ at {}",
                msg::clean(&path.to_string_lossy())
            );
        }
        return Err(modified());
    }
    if !idris2x::capsule::valid(&dir)
        || !idris2x::capsule::holds(&dir, &pin.version)
        || !store::sums(&dir)
    {
        return Err(modified());
    }
    idris2x::capsule::probe(&dir)?;
    println!(
        "OK sha256:{} matches the archive; startup probes passed",
        pin.digest
    );
    Ok(())
}

fn main() -> std::process::ExitCode {
    let args: Vec<_> = std::env::args_os().skip(1).collect();
    if matches!(args.as_slice(), [flag] if flag == "--help" || flag == "-h") {
        println!("Usage: idris2x-verify --from FILE\nCompare the installed capsule to its pinned gzip archive, offline.");
        return std::process::ExitCode::SUCCESS;
    }
    match args.as_slice() {
        [flag, path] if flag == "--from" => match verify(Path::new(path)) {
            Ok(()) => std::process::ExitCode::SUCCESS,
            Err(f) => msg::fail(f),
        },
        _ => {
            eprintln!("Usage: idris2x-verify --from FILE");
            std::process::ExitCode::from(2)
        }
    }
}
