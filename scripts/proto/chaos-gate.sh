#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0 AND CC-BY-SA-4.0
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
# MPL-2.0 (code) and CC-BY-SA-4.0 (prose).
# chaos-gate.sh — the launcher's CI gate: run the chaos suite against the Rust launcher in both message styles.
# usage: chaos-gate.sh CHEZ_PREFIX IDRIS2_PREFIX CHEZ_SRC IDRIS2_SRC
# Runs scripts/proto/chaos.sh twice (Rust a, Rust b), each with its own fresh work directory and port, from the binaries
# under target/release. The bash prototype is retired as an oracle and no longer run (ADR 0016).
# Fails loudly (no silent shrink) when:
#   - any of the four arguments is missing, or a prefix or source directory does not exist (without the Idris 2 prefix
#     the suite quietly drops about 10 checks);
#   - a binary is missing;
#   - a run does not end with a `== RESULT: N passed, M failed` line, or M is not 0, or its exit status is not 0;
#   - the two N differ;
#   - the check IDs a run recorded differ from scripts/proto/chaos-manifest.txt (which replaces the count stopgap
#     chaos.expected of ADR 0016): an ID the manifest lists is missing (a drill was deleted, renamed or skipped), an ID it
#     does not list appears (a drill was added without being announced), an ID repeats, or the recorded passes and failures
#     do not add up to the RESULT line. A change that adds, renames or removes a drill updates the manifest in the same pull
#     request;
#   - a check the manifest marks XFAIL (an expected failure) passes: an XPASS. The upstream bug it documents is gone and a
#     person has to move the check to the passing set. A failing XFAIL check is not a gate failure; any other failure is.
# Manifest lines: "ID" (must pass) or "ID XFAIL" (must fail); "#" starts a comment.
# Env: CHAOS_GATE_WORK (parent of the work directories; default a fresh mktemp -d), PORT_BASE (default 8099),
#   CHAOS_MANIFEST (default scripts/proto/chaos-manifest.txt; tests point it at a doctored copy).
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd); root=$(cd "$here/../.." && pwd)
die() { echo "chaos-gate: FAIL: $*" >&2; exit 1; }
[ "$#" = 4 ] || die "usage: chaos-gate.sh CHEZ_PREFIX IDRIS2_PREFIX CHEZ_SRC IDRIS2_SRC (all four are required)"
for i in 1 2 3 4; do [ -n "${!i}" ] || die "argument $i is empty; refusing to run a smaller suite"; done
chez_prefix=$1; idris2_prefix=$2; chez_src=$3; idris2_src=$4
[ -d "$chez_prefix" ] || die "CHEZ_PREFIX is not a directory: $chez_prefix"
[ -d "$idris2_prefix" ] || die "IDRIS2_PREFIX is not a directory: $idris2_prefix (the suite would drop about 10 checks)"
[ -d "$chez_src" ] || die "CHEZ_SRC is not a directory: $chez_src"
[ -d "$idris2_src" ] || die "IDRIS2_SRC is not a directory: $idris2_src"
manifest=${CHAOS_MANIFEST:-$here/chaos-manifest.txt}
[ -s "$manifest" ] || die "missing or empty manifest: $manifest"
rust_bin=$root/target/release/idris2x; fixture=$root/target/release/examples/fixture_server
[ -x "$rust_bin" ] || die "missing $rust_bin (cargo build --locked --release --bin idris2x)"
[ -x "$fixture" ] || die "missing $fixture (cargo build --locked --release --example fixture_server)"
work=${CHAOS_GATE_WORK:-$(mktemp -d)}; mkdir -p "$work" || die "cannot create $work"
port=${PORT_BASE:-8099}
results=(); counts=(); bad=0; n=0
for style in a b; do
  label="rust/$style"; dir="$work/rust-$style"; mkdir -p "$dir"
  echo "== chaos: $label (port $((port+n)))"
  : > "$dir/ids.tsv"
  CHAOS_IDS=$dir/ids.tsv IDRIS2X_STYLE=$style IDRIS2X_BIN=$rust_bin FIXTURE_SERVER=$fixture CHAOS_WORK=$dir PORT=$((port+n)) \
    "$here/chaos.sh" "$chez_prefix" "$idris2_prefix" "$chez_src" "$idris2_src" 2>&1 | tee "$dir/log.txt"
  rc=${PIPESTATUS[0]}
  line=$(grep -E '^== RESULT: [0-9]+ passed, [0-9]+ failed' "$dir/log.txt" | tail -n 1)
  if [ -z "$line" ]; then
    echo "chaos-gate: $label: no RESULT line" >&2; bad=1; results+=("$label: no RESULT line (exit $rc)"); counts+=("?"); n=$((n+1)); continue
  fi
  p=$(printf '%s\n' "$line" | sed -E 's/^== RESULT: ([0-9]+) passed, ([0-9]+) failed.*/\1/')
  f=$(printf '%s\n' "$line" | sed -E 's/^== RESULT: ([0-9]+) passed, ([0-9]+) failed.*/\2/')
  results+=("$label: $p passed, $f failed (exit $rc)"); counts+=("$p")
  # The manifest decides what a failure is: only a check marked XFAIL may fail, and it must.
  problems=$("$here/chaos-manifest-check.sh" "$manifest" "$dir/ids.tsv")
  if [ $? != 0 ]; then printf 'chaos-gate: %s: check IDs differ from %s\n' "$label" "$manifest" >&2; printf '    %s\n' "$problems" >&2; bad=1
  else echo "chaos-gate: $label: $problems"; fi
  recorded=$(wc -l < "$dir/ids.tsv")
  [ "$recorded" = "$((p+f))" ] || { echo "chaos-gate: $label: recorded $recorded check IDs but the RESULT line counts $((p+f))" >&2; bad=1; }
  xf=$(grep -c 'FAIL$' "$dir/ids.tsv")
  if [ "$xf" = 0 ]; then [ "$rc" = 0 ] || { echo "chaos-gate: $label: failures or non-zero exit" >&2; bad=1; }
  else [ "$f" = "$xf" ] && [ "$rc" != 0 ] || { echo "chaos-gate: $label: failed checks and exit status disagree" >&2; bad=1; }; fi
  n=$((n+1))
done
echo; echo "== chaos-gate results"; printf '   %s\n' "${results[@]}"
for c in "${counts[@]}"; do
  [ "$c" = "${counts[0]}" ] || { echo "chaos-gate: pass counts differ across runs: ${counts[*]}" >&2; bad=1; break; }
done
[ "$bad" = 0 ] || die "the chaos gate failed"
echo "chaos-gate: OK, ${#counts[@]} runs of ${counts[0]} passed, 0 failed, check IDs as the manifest says"
