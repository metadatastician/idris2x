#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# check.sh — build the sudoku package with a locked capsule and compare the executable with an independent oracle.
# usage: check.sh PATH_TO_IDRIS2X        (run it from a project with an installed lock; see below)
#
# The oracle is awk: it enumerates all 288 legal 4x4 grids itself (rows are permutations of 1234; the 2x2 box rule and
# the column rule hold) and answers every board from that list, so it shares no code with the Idris 2 solver it checks.
# Per board: not 16 characters of [1-4.] -> INVALID; exactly one matching grid -> "UNIQUE <grid>"; several -> MULTIPLE;
# none -> NONE. The corpus is the 288 grids, fixed edge cases and seeded partial boards (a fixed integer generator, seed 84017: deterministic on any awk,
# and not the same boards as the retired Python oracle), without repeats. It is fed on stdin with alternating LF and CRLF
# endings and no newline after the last board.
#
# Env: IDRIS2X_LOCK (default ./idris2x.lock, must exist), IDRIS2X_CACHE (made absolute when set). IDRIS2X_OFFLINE=1 is set.
# Exit: 0 every answer agrees; 1 a mismatch, or the build or the solver failed; 2 a usage or setup error (no lock, no
# launcher, the enumeration is not 288 grids, the unsatisfiable control is not NONE).
#
# The comparison is a set of functions (gen_corpus, gen_expected, make_payload, run_check) so that
# tests/sudoku_oracle_test.sh can drive them with stub solvers, without a capsule.
set -euo pipefail

SUDOKU_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

# The awk library: enumerate() fills G[1..NG]; expect(board) is the oracle; control() checks the unsatisfiable control.
read -r -d '' AWK_LIB <<'AWK' || true
function distinct(s,   i, j, n) {
  n = length(s)
  for (i = 1; i < n; i++) for (j = i + 1; j <= n; j++) if (substr(s, i, 1) == substr(s, j, 1)) return 0
  return 1
}
# rows is k*4 characters; every column of those rows has distinct digits
function colsok(rows,   j, k, s) {
  k = length(rows) / 4
  for (j = 1; j <= 4; j++) { s = ""; for (i = 0; i < k; i++) s = s substr(rows, i * 4 + j, 1); if (!distinct(s)) return 0 }
  return 1
}
function box(a, b) { return distinct(substr(a, 1, 2) substr(b, 1, 2)) && distinct(substr(a, 3, 2) substr(b, 3, 2)) }
function enumerate(   i1, i2, i3, i4, ia, ib, ic, id, a, b, c, d, np) {
  np = 0; NG = 0
  for (i1 = 1; i1 <= 4; i1++) for (i2 = 1; i2 <= 4; i2++) for (i3 = 1; i3 <= 4; i3++) for (i4 = 1; i4 <= 4; i4++)
    if (distinct(i1 "" i2 i3 i4)) P[++np] = i1 "" i2 i3 i4
  for (ia = 1; ia <= np; ia++) { a = P[ia]
    for (ib = 1; ib <= np; ib++) { b = P[ib]; if (!colsok(a b) || !box(a, b)) continue
      for (ic = 1; ic <= np; ic++) { c = P[ic]; if (!colsok(a b c)) continue
        for (id = 1; id <= np; id++) { d = P[id]; if (!colsok(a b c d) || !box(c, d)) continue
          G[++NG] = a b c d } } } }
  if (NG != 288) { printf "check.sh: the enumeration found %d grids, expected 288\n", NG > "/dev/stderr"; exit 2 }
}
function expect(board,   g, i, c, ok, cnt, first) {
  if (length(board) != 16 || board ~ /[^1-4.]/) return "INVALID"
  cnt = 0
  for (g = 1; g <= NG; g++) {
    ok = 1
    for (i = 1; i <= 16; i++) { c = substr(board, i, 1); if (c != "." && c != substr(G[g], i, 1)) { ok = 0; break } }
    if (ok) { cnt++; if (cnt == 1) first = G[g] }
  }
  if (cnt == 1) return "UNIQUE " first
  return cnt > 1 ? "MULTIPLE" : "NONE"
}
function control() {
  if (expect("12.4..3.........") != "NONE") { print "check.sh: the unsatisfiable control admits a completion" > "/dev/stderr"; exit 2 }
}
# A fixed generator (Park-Miller MINSTD, seed 84017): awk's own srand/rand differ between implementations, and mawk's
# srand(seed) is not even repeatable, so the corpus must not depend on them. The products stay below 2^53, so it is exact.
function rng(n) { SEED = (SEED * 48271) % 2147483647; return SEED % n }
function rep(c, n,   s) { s = ""; while (n-- > 0) s = s c; return s }
AWK

# gen_corpus: the boards, one per line, no repeats (first occurrence kept).
gen_corpus() {
  awk "$AWK_LIB"'
  function emit(b) { if (!(b in seen)) { seen[b] = 1; print b } }
  BEGIN {
    enumerate(); control()
    for (g = 1; g <= NG; g++) emit(G[g])
    emit(rep(".", 16)); emit("11" rep(".", 14)); emit("1234234134124123"); emit("12.4..3.........")
    emit(""); emit(rep(".", 15)); emit(rep(".", 17)); emit(rep("0", 16)); emit(" " rep(".", 15))
    emit(rep(".", 15) "x"); emit(G[1] sprintf("%c", 0) "x")
    SEED = 84017
    for (n = 1; n <= 15; n++) for (rnd = 0; rnd < 8; rnd++) {
      g = G[1 + rng(NG)]
      for (i = 1; i <= 16; i++) pos[i] = i
      for (i = 1; i <= n; i++) { j = i + rng(17 - i); t = pos[i]; pos[i] = pos[j]; pos[j] = t; keep[pos[i]] = 1 }
      b = ""; for (i = 1; i <= 16; i++) b = b (i in keep ? substr(g, i, 1) : ".")
      delete keep
      emit(b)
    }
  }'
}

# gen_expected < corpus: the oracle's answer for each board, one per line.
gen_expected() { awk "$AWK_LIB"'BEGIN { enumerate(); control() } { print expect($0) }'; }

# make_payload < corpus: the stdin the solver gets: LF after boards 1, 3, 5.. and CRLF after boards 2, 4, 6.., and no
# newline after the last one.
make_payload() { awk '{ if (NR > 1) printf "%s", end; printf "%s", $0; end = (NR % 2 == 0) ? "\r\n" : "\n" }'; }

# compare_answers CORPUS EXPECTED GOT: 0 when the solver's stdout GOT is exactly the expected answers, else 1 with each
# problem on stderr.
compare_answers() {
  local corpus=$1 expected=$2 got=$3 want
  want=$(awk 'END { print NR }' "$corpus")
  if [ -s "$got" ] && [ "$(tail -c 1 "$got" | od -An -c | tr -d ' ')" != '\n' ]; then
    echo "check.sh: the solver's output has no final newline" >&2; return 1
  fi
  awk -v want="$want" '
    FILENAME == ARGV[1] { b[FNR] = $0; next }
    FILENAME == ARGV[2] { e[FNR] = $0; next }
    { g[FNR] = $0; ng = FNR }
    END {
      if (ng != want) { printf "check.sh: expected %d answers, got %d\n", want, ng + 0 > "/dev/stderr"; exit 1 }
      bad = 0
      for (i = 1; i <= want; i++) if (g[i] != e[i]) {
        shown = b[i]; gsub(/[^ -~]/, "?", shown)
        printf "check.sh: board %d %c%s%c: expected %c%s%c, got %c%s%c\n", i, 39, shown, 39, 39, e[i], 39, 39, g[i], 39 > "/dev/stderr"
        if (++bad >= 10) { print "check.sh: (more mismatches not shown)" > "/dev/stderr"; break }
      }
      exit bad > 0
    }' "$corpus" "$expected" "$got"
}

# run_check CORPUS EXPECTED WORKDIR SOLVER...: feed the payload to SOLVER (run in WORKDIR), then require exit 0, empty
# stderr and exactly the expected answers. 0 pass, 1 fail.
run_check() {
  local corpus=$1 expected=$2 work=$3 rc=0; shift 3
  make_payload < "$corpus" > "$work/payload"
  (cd "$work" && timeout 90 "$@" < payload > got 2> err) || rc=$?
  if [ "$rc" != 0 ]; then echo "check.sh: the solver failed (exit $rc)" >&2; return 1; fi
  if [ -s "$work/err" ]; then echo "check.sh: the solver wrote to stderr:" >&2; head -c 400 "$work/err" >&2; return 1; fi
  compare_answers "$corpus" "$expected" "$work/got"
}

main() {
  if [ "$#" != 1 ]; then echo "usage: check.sh PATH_TO_IDRIS2X (with an installed project lock)" >&2; exit 2; fi
  local launcher lock n
  launcher=$(command -v -- "$1" 2>/dev/null || true); [ -n "$launcher" ] || launcher=$1
  [ -f "$launcher" ] && [ -x "$launcher" ] || { echo "check.sh: no launcher at $1" >&2; exit 2; }
  launcher=$(cd "$(dirname "$launcher")" && pwd)/$(basename "$launcher")
  lock=${IDRIS2X_LOCK:-idris2x.lock}
  [ -f "$lock" ] || { echo "check.sh: no lock file at $lock (set IDRIS2X_LOCK or run in a project with idris2x.lock)" >&2; exit 2; }
  export IDRIS2X_LOCK="$(cd "$(dirname "$lock")" && pwd)/$(basename "$lock")" IDRIS2X_OFFLINE=1
  if [ -n "${IDRIS2X_CACHE:-}" ]; then mkdir -p "$IDRIS2X_CACHE"; IDRIS2X_CACHE=$(cd "$IDRIS2X_CACHE" && pwd); export IDRIS2X_CACHE; fi
  work=$(mktemp -d "${TMPDIR:-/tmp}/idris2x-sudoku.XXXXXXXX"); trap 'rm -rf -- "$work"' EXIT   # global: the trap runs after main returns
  gen_corpus > "$work/corpus" || exit 2
  gen_expected < "$work/corpus" > "$work/expected" || exit 2
  cp -R "$SUDOKU_DIR/src" "$SUDOKU_DIR/sudoku.ipkg" "$work/"
  if ! (cd "$work" && timeout 90 "$launcher" exec --locked -- idris2 --build sudoku.ipkg) > "$work/build.log" 2>&1; then
    cat "$work/build.log" >&2; echo "check.sh: the build failed" >&2; exit 1
  fi
  run_check "$work/corpus" "$work/expected" "$work" "$work/build/exec/sudoku" || exit 1
  n=$(wc -l < "$work/corpus")
  echo "Sudoku: $n checked, including all 288 completed grids"
  awk '{ split($0, w, " "); c[w[1]]++ } END { printf "UNIQUE %d\nMULTIPLE %d\nNONE %d\nINVALID %d\n", c["UNIQUE"], c["MULTIPLE"], c["NONE"], c["INVALID"] }' "$work/expected"
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then main "$@"; fi
