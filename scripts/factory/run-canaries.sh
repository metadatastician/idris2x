#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0 AND CC-BY-SA-4.0
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
# MPL-2.0 (code) and CC-BY-SA-4.0 (prose).
# run-canaries.sh — run tests/canaries/run.sh against a capsule root for the factory, and refuse anything short of a
# full run.
# usage: run-canaries.sh CAPSULE_ROOT
# Fails (exit 1) on a failed canary, on an [XPASS], on a skipped canary, and on results that do not account for all 12.
# Known upstream failures are listed in ONE place, tests/canaries/expected-fail.txt (by canary and Idris 2 version), and
# tests/canaries/run.sh applies it: a listed canary that fails is reported [XFAIL] and does not fail the run; one that
# passes is reported [XPASS] and does fail it, so the exception cannot outlive the bug. This script names each [XFAIL],
# so the exception is never silent. It keeps no list of its own.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd); root=$(cd "$here/../.." && pwd)
die() { echo "run-canaries: FAIL: $*" >&2; exit 1; }
[ "$#" = 1 ] || die "usage: run-canaries.sh CAPSULE_ROOT"
[ -d "$1" ] || die "not a directory: $1"
log=$(mktemp -t canaries.XXXXXX); trap 'rm -f "$log"' EXIT
"$root/tests/canaries/run.sh" "$1" 2>&1 | tee "$log"
rc=${PIPESTATUS[0]}
count() { grep -c "^\[$1\]" "$log"; }
passed=$(count PASS); failed=$(count FAIL); xfail=$(count XFAIL); xpass=$(count XPASS); skipped=$(count skip)
names() { grep "^\[$1\]" "$log" | awk '{printf " %s", $2}'; }
[ "$skipped" = 0 ] || die "$skipped canary skipped (a skip is not a pass):$(names skip)"
[ $((passed + failed + xfail + xpass)) = 12 ] ||
  die "expected 12 canary results, got $passed passed, $failed failed, $xfail known failures, $xpass unexpected passes"
[ "$failed" = 0 ] || die "canaries failed:$(names FAIL)"
[ "$xpass" = 0 ] || die "listed in tests/canaries/expected-fail.txt but passed (remove them there):$(names XPASS)"
for n in $(names XFAIL); do
  echo "run-canaries: KNOWN UPSTREAM BUG: canary $n failed, as listed in tests/canaries/expected-fail.txt" \
    "(docs/status/UPSTREAM-NOTES.adoc); not counted as a failure"
done
[ "$rc" = 0 ] || die "tests/canaries/run.sh exited $rc"
echo "run-canaries: OK ($passed passed, $xfail known upstream failure(s))"
