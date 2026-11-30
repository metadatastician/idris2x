#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
# chaos-manifest-selftest.sh — prove that chaos-manifest-check.sh fails when it should. No toolchain needed (seconds).
# Each case doctors a small manifest/run pair and states the verdict it must get; a checker that has gone soft fails here.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd); chk=$here/chaos-manifest-check.sh
w=$(mktemp -d); trap 'rm -rf "$w"' EXIT; bad=0; n=0
mf() { printf '%s\n' "$@" > "$w/m"; }
run() { : > "$w/r"; local x; for x in "$@"; do printf '%s\n' "${x/ /$'\t'}" >> "$w/r"; done; }
case_() { local name=$1 want=$2 needle=$3 out rc; out=$("$chk" "$w/m" "$w/r"); rc=$?; n=$((n+1))
  if [ "$rc" = "$want" ] && { [ -z "$needle" ] || printf '%s\n' "$out" | grep -q "$needle"; }; then echo "[PASS] $name"
  else echo "[FAIL] $name (exit $rc, wanted $want, wanted output to contain '$needle')"; printf '       %s\n' "$out"; bad=1; fi; }
mf 'T1/a' 'T1/b' 'T2/c XFAIL' '# a comment'
run 'T1/a PASS' 'T1/b PASS' 'T2/c FAIL'
case_ "a run that matches the manifest passes (an expected failure may fail)" 0 "3 checks match"
run 'T1/a PASS' 'T2/c FAIL'
case_ "a deleted drill is MISSING and fails" 1 "^MISSING T1/b"
run 'T1/a PASS' 'T1/b PASS' 'T1/new PASS' 'T2/c FAIL'
case_ "an unannounced drill is UNEXPECTED and fails" 1 "^UNEXPECTED T1/new"
run 'T1/a PASS' 'T1/b PASS' 'T2/c PASS'
case_ "an expected failure that passes is XPASS and fails" 1 "^XPASS T2/c"
run 'T1/a PASS' 'T1/b FAIL' 'T2/c FAIL'
case_ "an ordinary failure fails" 1 "^FAILED T1/b"
run 'T1/a PASS' 'T1/a PASS' 'T1/b PASS' 'T2/c FAIL'
case_ "a repeated ID fails" 1 "^DUPLICATE T1/a"
run 'T1/a PASS' 'T1/b PASS' 'T2/c FAIL' 'garbage'
case_ "a malformed line fails" 1 "^BADLINE"
: > "$w/r"; case_ "an empty run fails" 1 "no check IDs"
mf 'T1/a' 'T1/a'; run 'T1/a PASS'
case_ "a manifest that lists an ID twice fails" 1 "^DUPLICATE manifest"
mf 'T1/a MAYBE'; run 'T1/a PASS'
case_ "an unknown manifest mark fails" 1 "^BADLINE manifest"
echo "== chaos-manifest-selftest: $n cases, $([ "$bad" = 0 ] && echo all as expected || echo FAILED)"; exit "$bad"
