// SPDX-License-Identifier: MPL-2.0
// SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell (metadatastician) <j.d.a.jewell@open.ac.uk>
#![forbid(unsafe_code)]

use idris2x::msg::{self, embedded, host, Fail, R};
use idris2x::{doctor, gc, lock, pin, run, store};
use std::path::Path;

/// The commands this build has, as `usage|description`, for `help` and the usage messages. A command joins this list
/// in the milestone that builds it, so the binary never offers what it lacks.
const USAGE: &str = include_str!("definitions/commands.txt");
const COMMANDS: &str =
    "pin, install, exec, run, env, verify, gc, fetch, doctor, selftest, explain, help";

/// The usage line of `command`.
fn usage(command: &str) -> &'static str {
    let u = USAGE.lines().find(|u| u.split(' ').nth(1) == Some(command));
    u.and_then(|u| u.split('|').next()).unwrap_or("idris2x help")
}
/// The usage error for a missing value: `what` names it.
fn missing(command: &'static str, what: &'static str) -> Fail {
    let (usage, what) = (embedded(usage(command)).into(), embedded(what).into());
    Fail::UsageMissingArgument { usage, command: embedded(command).into(), what }
}
/// The flags after `command`, as (flag, value). `spec` lists each flag the command takes; a flag that takes a value
/// says what the value is, for the message when it is missing.
fn flags<'a>(
    rest: &'a [String],
    command: &'static str,
    spec: &[(&str, Option<&'static str>)],
) -> R<std::collections::BTreeMap<&'a str, &'a str>> {
    let mut it = rest.iter();
    let mut got = std::collections::BTreeMap::new();
    while let Some(w) = it.next() {
        let v = match spec.iter().find(|f| f.0 == w) {
            Some((_, None)) => "",
            Some((_, Some(what))) => it.next().ok_or_else(|| missing(command, what))?.as_str(),
            None => {
                let (word, usage) = (host(w).into(), embedded(usage(command)).into());
                let command = embedded(command).into();
                return Err(Fail::UsageUnknownFlag { word, usage, command });
            }
        };
        got.insert(w.as_str(), v);
    }
    Ok(got)
}
fn run(args: &[String]) -> R<()> {
    let rest = args.get(1..).unwrap_or_default();
    match args.first().map(String::as_str) {
        Some("pin") => {
            let v = rest.first().ok_or_else(|| missing("pin", "a version to pin"))?;
            flags(&rest[1..], "pin", &[])?;
            pin::pin(v)
        }
        Some("install") => {
            let spec = [("--locked", None), ("--from", Some("a bundle file, after --from"))];
            let got = flags(rest, "install", &spec)?;
            let from = got.get("--from").copied();
            let pin = lock::resolve()?;
            if let Some(f) = from.filter(|f| !Path::new(f).is_file()) {
                let (path, dir) = (host(f).into(), host(lock::cwd()).into());
                return Err(Fail::UsageNoSuchFile { path, dir });
            }
            let dir = store::install(&pin, from.map(Path::new))?;
            msg::out(&format!("{}\n", dir.display()))
        }
        Some(c @ ("exec" | "run")) => {
            // The launcher's own flags come first. From the first other word, or after a `--`, every word is the
            // program's, so `run --script a.ss` reaches Chez. `--locked` changes nothing: exec never reads the channel.
            let n = rest
                .iter()
                .take_while(|w| ["--locked", "--inherit-env"].contains(&w.as_str()))
                .count();
            let inherit = rest[..n].iter().any(|w| w == "--inherit-env");
            let words = &rest[n + rest.get(n).is_some_and(|w| w == "--") as usize..];
            let what = "a program from the capsule, such as idris2";
            let (name, args) = match (c, words.split_first()) {
                ("run", _) => ("chez", words),
                (_, Some((p, a))) => (p.as_str(), a),
                _ => return Err(missing("exec", what)),
            };
            run::exec(name, args, inherit)
        }
        Some("env") => run::env(flags(rest, "env", &[("--json", None)])?.contains_key("--json")),
        Some("verify") => {
            flags(rest, "verify", &[])?;
            store::verify(&lock::resolve()?)
        }
        Some("gc") => {
            let what = "a whole number, after --keep-last";
            let spec = [("--keep-last", Some(what)), ("--dry-run", None), ("--yes", None)];
            let got = flags(rest, "gc", &spec)?;
            let keep = got.get("--keep-last").map_or(Some(3), |k| k.parse().ok());
            let (dry, yes) = (got.contains_key("--dry-run"), got.contains_key("--yes"));
            gc::gc(keep.ok_or_else(|| missing("gc", what))?, dry, yes)
        }
        Some("fetch") => {
            let what = "a file to write, after -o";
            let got = flags(rest, "fetch", &[("-o", Some(what))])?;
            let out = got.get("-o").ok_or_else(|| missing("fetch", what))?;
            store::bundle(&lock::resolve()?, Path::new(out))
        }
        Some("doctor") => {
            let got = flags(rest, "doctor", &[("--json", None), ("--offline", None)])?;
            let (json, offline) = (got.contains_key("--json"), got.contains_key("--offline"));
            doctor::doctor(json, offline)
        }
        Some("selftest") => {
            flags(rest, "selftest", &[])?;
            run::selftest()
        }
        Some("explain") => msg::explain(args.get(1).map(String::as_str)),
        Some("__render") => msg::render_hook(rest),
        Some("version" | "--version") => msg::out(&format!("{}\n", idris2x::about())),
        Some("help" | "--help" | "-h") => {
            let row = |u: &str| u[8..].split_once('|').map(|(c, d)| format!("  {c:<40} {d}\n"));
            let rows: String = USAGE.lines().filter_map(row).collect();
            msg::out(&format!("usage: idris2x <command>\n{rows}"))
        }
        w => Err(Fail::UsageUnknownCommand {
            word: host(w.unwrap_or("(nothing)")).into(),
            commands: embedded(COMMANDS).into(),
        }),
    }
}

fn main() {
    // A panic is a launcher bug: report it as E-INTERNAL (exit 70), naming only where it happened.
    std::panic::set_hook(Box::new(|info| {
        let at = info
            .location()
            .map_or("an unknown place".into(), |l| format!("{}:{}", l.file(), l.line()));
        msg::fail(msg::bug(format!("panic at {at}")))
    }));
    // Past a file size limit (ulimit -f) a write must fail with EFBIG and be reported, not kill the
    // launcher silently. A caught signal is reset to its default in a child at exec.
    if let Err(e) =
        signal_hook::flag::register(signal_hook::consts::SIGXFSZ, std::sync::Arc::default())
    {
        msg::fail(msg::bug(format!("cannot catch SIGXFSZ ({e})")))
    }
    let args: Vec<String> = std::env::args().skip(1).collect();
    if let Err(f) = run(&args) {
        msg::fail(f)
    }
}
