#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0 AND CC-BY-SA-4.0
# This script is MPL-2.0; it holds no prose.
# check-launcher-budget.sh — the complexity budget of ADR 0015, in place of the 2,000-line cap.
# usage: check-launcher-budget.sh [ROOT]          (ROOT defaults to the repository this script is in)
# Reads ROOT/src/definitions/budget.toml: logical_lines (L), cognitive (C), rca_version, and tools (the tools/ crates a
# release ships; their src/ counts too). Counts the hand-written Rust of src/ and of each shipped tool, without
#   - src/errors_gen.rs (generated from errors.toml);
#   - every item marked #[cfg(test)];
#   - table regions between a line `// budget: table` and a line `// budget: end`, which may hold data only: a region
#     line that, without its strings and comments, has fn, let, if, match, for, while, loop, =>, | or ? fails the check
#     (`impl Trait for Type {}` is allowed). An unclosed, nested or unopened region fails too.
# Measures the rest with rust-code-analysis-cli at the pinned version (RCA names the binary; default: the one on PATH)
# and fails if the logical lines (loc.lloc) exceed L or the cognitive complexity (cognitive.sum) exceeds C. Prints both
# per file. Prints the launcher's normal dependency count beside the budget when cargo can read the lock; it is
# reported, not limited (ADR 0015). A missing or wrong-version tool is a failure, never a skip.
set -euo pipefail
R=${1:-$(cd "$(dirname "$0")/.." && pwd)}
RCA=${RCA:-rust-code-analysis-cli}
die() { printf 'check-launcher-budget: %s\n' "$*" >&2; exit 1; }

limits="$R/src/definitions/budget.toml"
[ -f "$limits" ] || die "no $limits"
val() { awk -F= -v k="$1" '{ gsub(/[ \t]/, "", $1) } $1 == k { sub(/#.*/, "", $2); gsub(/[ \t"]/, "", $2); print $2; exit }' "$limits"; }
L=$(val logical_lines); C=$(val cognitive); want=$(val rca_version)
tools=$(awk -F= '{ gsub(/[ \t]/, "", $1) } $1 == "tools" { sub(/#.*/, "", $2); gsub(/[][",]/, " ", $2); print $2; exit }' "$limits")
[[ "$L" =~ ^[0-9]+$ && "$C" =~ ^[0-9]+$ ]] || die "$limits needs whole numbers for logical_lines and cognitive"
[ -n "$want" ] || die "$limits needs rca_version"

command -v "$RCA" >/dev/null 2>&1 || die "$RCA is not installed; install it with: cargo install --locked --version $want rust-code-analysis-cli"
have=$("$RCA" --version 2>/dev/null | awk '{ print $2 }')
[ "$have" = "$want" ] || die "$RCA is version ${have:-unknown}; ADR 0015 pins $want"

W=$(mktemp -d); trap 'rm -rf "$W" "$W.json"' EXIT
dirs=("$R/src"); for t in $tools; do [ -d "$R/$t/src" ] || die "shipped tool $t has no $t/src"; dirs+=("$R/$t/src"); done

# Strip the excluded parts, keeping line numbers. Region lines and test items become empty lines.
strip() {
  awk -v f="$1" '
    function bare(s) { gsub(/"([^"\\]|\\.)*"/, "\"\"", s); sub(/\/\/.*/, "", s); return s }
    function bad(m) { printf "check-launcher-budget: %s:%d: %s\n", f, NR, m > "/dev/stderr"; failed = 1 }
    /^[ \t]*\/\/ budget: table[ \t]*$/ { if (table) bad("a table region opens inside another"); table = NR; print ""; next }
    /^[ \t]*\/\/ budget: end[ \t]*$/   { if (!table) bad("a table region ends that never opened"); table = 0; print ""; next }
    table {
      s = bare($0)
      if (s !~ /^[ \t]*(pub[ \t]+)?impl[ \t].*[ \t]for[ \t].*\{[ \t]*\}[ \t]*$/ &&
          s ~ /(^|[^A-Za-z0-9_])(fn|let|if|match|for|while|loop)([^A-Za-z0-9_]|$)|=>|\||\?/)
        bad("logic in a table region: " $0)
      print ""; next
    }
    skip {
      s = bare($0); print ""
      if (!open && s ~ /;[ \t]*$/ && s !~ /\{/) { skip = 0; next }
      n = gsub(/\{/, "{", s); m = gsub(/\}/, "}", s); depth += n - m; if (n) open = 1
      if (open && depth <= 0) skip = 0
      next
    }
    /^[ \t]*#\[cfg\(test\)\]/ { skip = 1; open = 0; depth = 0; print ""; next }
    { print }
    END { if (table) { NR = table; bad("a table region never ends") } if (failed) exit 1 }
  ' "$1"
}
fail=0
for d in "${dirs[@]}"; do
  while IFS= read -r f; do
    rel=${f#"$R"/}; mkdir -p "$W/$(dirname "$rel")"
    strip "$f" > "$W/$rel" || fail=1
  done < <(find "$d" -name '*.rs' ! -path "$R/src/errors_gen.rs" | sort)
done
[ "$fail" -eq 0 ] || die "a table region holds logic or is malformed (see above)"

"$RCA" -m -p "$W" -O json > "$W.json" 2>/dev/null || die "$RCA failed on $W"
rows=$(jq -rs --arg w "$W/" '.[] | "\(.metrics.loc.lloc|floor)\t\(.metrics.cognitive.sum|floor)\t\(.name|ltrimstr($w))"' "$W.json" | sort -k3)
[ -n "$rows" ] || die "$RCA measured no file under $W"
printf '%s\n' "$rows" | awk -F'\t' '{ printf "%6d %5d  %s\n", $1, $2, $3 }'
read -r lloc cog < <(printf '%s\n' "$rows" | awk -F'\t' '{ l += $1; c += $2 } END { print l + 0, c + 0 }')
printf '%6d %5d  total: logical lines (budget %d), cognitive complexity (budget %d)\n' "$lloc" "$cog" "$L" "$C"

if command -v cargo >/dev/null 2>&1 && [ -f "$R/Cargo.lock" ]; then
  if deps=$(cd "$R" && cargo tree --locked --offline -p idris2x -e normal --prefix none 2>/dev/null | sort -u | wc -l); then
    printf 'dependencies: %d crates in the launcher'"'"'s normal graph (reported, not limited)\n' "$deps"
  else
    printf 'dependencies: not measured (cargo tree could not read the lock offline)\n'
  fi
else
  printf 'dependencies: not measured (no cargo or no Cargo.lock)\n'
fi

over=0
[ "$lloc" -le "$L" ] || { printf 'check-launcher-budget: %d logical lines; the budget is %d (ADR 0015)\n' "$lloc" "$L" >&2; over=1; }
[ "$cog" -le "$C" ] || { printf 'check-launcher-budget: cognitive complexity %d; the budget is %d (ADR 0015)\n' "$cog" "$C" >&2; over=1; }
exit "$over"
