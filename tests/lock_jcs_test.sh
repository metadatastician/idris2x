#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# lock_jcs_test.sh — the lock `idris2x pin` writes is I-JSON in JCS form (owner ruling 2026-11-30), as the estate's own
# checker sees it, and the checker is not blind: an indented copy of the same lock must fail it (negative control).
# It runs the pin test in tests/pin.rs with IDRIS2X_TEST_LOCK_OUT, then scripts/check-ijson-jcs.sh --enforce on the bytes.
# Needs cargo, and ijson-jcs or bun for the checker (as estate-rules.yml provides); a missing checker fails (exit 2).
set -euo pipefail
R=$(cd "$(dirname "$0")/.." && pwd)
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
pass=0; fail=0
check() { # check <want-exit> <name> <file>
  local got=0
  bash "$R/scripts/check-ijson-jcs.sh" --enforce "$3" > "$W/out" 2>&1 || got=$?
  if [ "$got" = "$1" ]; then printf 'ok   %s\n' "$2"; pass=$((pass + 1)); else
    printf 'FAIL %s (exit %s, wanted %s)\n' "$2" "$got" "$1"; sed 's/^/     /' "$W/out"; fail=$((fail + 1)); fi
}

mkdir -p "$W/pinned" "$W/indented"
(cd "$R" && IDRIS2X_TEST_LOCK_OUT="$W/pinned/idris2x.lock.json" \
  cargo test -q --locked --test pin pin_writes_a_lock_that_the_executor_reads_and_pins_again_offline > "$W/cargo.log" 2>&1) \
  || { sed 's/^/     /' "$W/cargo.log"; echo "FAIL the pin test did not pass"; exit 1; }
[ -s "$W/pinned/idris2x.lock.json" ] || { echo "FAIL the pin test wrote no lock to IDRIS2X_TEST_LOCK_OUT"; exit 1; }

check 0 "the lock pin writes is I-JSON in JCS form" "$W/pinned/idris2x.lock.json"
jq . "$W/pinned/idris2x.lock.json" > "$W/indented/idris2x.lock.json"
check 1 "negative control: the same lock, indented as earlier launchers wrote it, is refused" "$W/indented/idris2x.lock.json"
printf '%s' "$(cat "$W/pinned/idris2x.lock.json")" > "$W/indented/no-newline.json"
check 1 "negative control: the canonical bytes without the final newline are refused" "$W/indented/no-newline.json"

printf '%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
