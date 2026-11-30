#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# sudoku_oracle_test.sh — the awk oracle of tests/e2e/sudoku/check.sh, and its refusals, without a capsule.
# The oracle must pass a solver that answers correctly and FAIL every wrong one: a stub that answers NONE to everything,
# one wrong answer, a missing final newline, a missing answer, output on stderr, and a non-zero exit.
set -euo pipefail
R=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=e2e/sudoku/check.sh
. "$R/tests/e2e/sudoku/check.sh"
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
pass=0; fail=0
ok()  { printf 'ok   %s\n' "$1"; pass=$((pass + 1)); }
bad() { printf 'FAIL %s\n' "$1"; fail=$((fail + 1)); }
is()  { if "${@:2}" >/dev/null 2>&1; then ok "$1"; else bad "$1"; fi; }
isnt() { if "${@:2}" >/dev/null 2>&1; then bad "$1"; else ok "$1"; fi; }

gen_corpus > "$W/corpus"; gen_expected < "$W/corpus" > "$W/expected"
n=$(wc -l < "$W/corpus")
is   "the enumeration is 288 grids and the control is NONE (gen_corpus succeeded)" test "$n" -gt 288
is   "the first 288 boards are the completed grids, each answered UNIQUE itself" \
     awk 'FNR == NR { b[FNR] = $0; next } FNR <= 288 && $0 != "UNIQUE " b[FNR] { bad = 1 } END { exit bad || FNR < 288 }' "$W/corpus" "$W/expected"
is   "288 distinct completed grids" test "$(head -n 288 "$W/corpus" | sort -u | wc -l)" = 288
is   "the corpus has no repeats" test "$(sort "$W/corpus" | uniq -d | wc -l)" = 0
is   "the unsatisfiable board is NONE" test "$(grep -anxF '12.4..3.........' "$W/corpus" | head -1 | cut -d: -f1 | xargs -I{} sed -n '{}p' "$W/expected")" = NONE
is   "an empty board is INVALID" test "$(grep -anx '' "$W/corpus" | head -1 | cut -d: -f1 | xargs -I{} sed -n '{}p' "$W/expected")" = INVALID
is   "the NUL case is in the corpus" bash -c 'tr -d "\n" < "$1" | grep -qa "$(printf "\\0")x"' _ "$W/corpus"
is   "the corpus is the same on every awk (sha256 pinned; identical under mawk 1.3.4 and gawk)" \
     test "$(sha256sum < "$W/corpus" | cut -d' ' -f1)" = b830aea05e68485e21466a6618f76c818c56729931d867249778ebe28daf0f20
make_payload < "$W/corpus" > "$W/payload"
isnt "the payload has no newline after the last board" test "$(tail -c 1 "$W/payload" | od -An -c | tr -d ' ')" = '\n'
is   "the payload alternates CRLF" test "$(tr -cd '\r' < "$W/payload" | wc -c)" = "$(( (n - 1) / 2 ))"

solve() { # solve NAME WANT COMMAND...: run_check with a stub solver; WANT is 0 or 1
  local name=$1 want=$2 got=0; shift 2
  rm -rf "$W/run"; mkdir "$W/run"
  run_check "$W/corpus" "$W/expected" "$W/run" "$@" >/dev/null 2>"$W/stderr" || got=1
  if [ "$got" = "$want" ]; then ok "$name"; else bad "$name (exit $got, wanted $want)"; sed 's/^/     /' "$W/stderr" | head -5; fi
}
good() { cat "$W/expected"; }
export -f good; export W
solve "a correct solver passes"                                   0 bash -c 'cat "$W/expected"'
solve "a solver that answers NONE to everything fails"            1 awk '{ print "NONE" }'
solve "one wrong answer fails"                                    1 bash -c 'sed "5s/.*/NONE/" "$W/expected"'
solve "a missing final newline fails"                             1 bash -c 'printf %s "$(cat "$W/expected")"'
solve "a missing answer fails"                                    1 bash -c 'head -n -1 "$W/expected"'
solve "an extra answer fails"                                     1 bash -c 'cat "$W/expected"; echo NONE'
solve "output on stderr fails even with right answers"            1 bash -c 'cat "$W/expected"; echo oops >&2'
solve "a non-zero exit fails even with right answers"             1 bash -c 'cat "$W/expected"; exit 3'
solve "empty output fails"                                        1 true

printf '%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
