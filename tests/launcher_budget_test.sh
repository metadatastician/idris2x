#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# launcher_budget_test.sh — positive and negative cases for scripts/check-launcher-budget.sh (ADR 0015).
# Needs rust-code-analysis-cli at the pinned version (RCA, or on PATH); without it the test fails, it does not skip.
set -euo pipefail
R=$(cd "$(dirname "$0")/.." && pwd); CHECK="$R/scripts/check-launcher-budget.sh"
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
pass=0; fail=0
ok()   { printf 'ok   %s\n' "$1"; pass=$((pass + 1)); }
bad()  { printf 'FAIL %s\n' "$1"; fail=$((fail + 1)); }

# A tree with src/definitions/budget.toml and the given sources. $1: name, $2: L, $3: C, $4: tools, then path=content.
tree() {
  local t="$W/$1" L=$2 C=$3 tools=$4; shift 4
  mkdir -p "$t/src/definitions"
  printf 'logical_lines = %s\ncognitive = %s\nrca_version = "0.0.25"\ntools = %s\n' "$L" "$C" "$tools" > "$t/src/definitions/budget.toml"
  local kv; for kv in "$@"; do mkdir -p "$t/$(dirname "${kv%%=*}")"; printf '%s\n' "${kv#*=}" > "$t/${kv%%=*}"; done
  printf '%s' "$t"
}
expect() { # expect <0|1> <name> <tree> [grep pattern for stderr]
  local want=$1 name=$2 t=$3 pat=${4:-} got=0
  "$CHECK" "$t" > "$W/out" 2> "$W/err" || got=1
  if [ "$got" != "$want" ]; then bad "$name (exit $got, wanted $want)"; sed 's/^/     /' "$W/out" "$W/err"; return; fi
  if [ -n "$pat" ] && ! grep -q -- "$pat" "$W/err"; then bad "$name (no '$pat' in the error)"; sed 's/^/     /' "$W/err"; return; fi
  ok "$name"
}

LOGIC='pub fn f(x: i32) -> i32 { if x > 0 { x } else { -x } }'
TABLE=$'// budget: table\npub const T: [&str; 2] = ["a|b", "for if match?"];\npub trait In {}\nimpl In for u8 {}\n// budget: end'

expect 0 "a small tree within budget passes" "$(tree pos 100 100 '[]' "src/lib.rs=$LOGIC")"
expect 0 "a data-only table, with | ? and keywords inside strings, is excluded" "$(tree table 100 100 '[]' "src/lib.rs=$LOGIC" "src/t.rs=$TABLE")"
expect 1 "logic in a table region fails" \
  "$(tree tablefn 100 100 '[]' $'src/lib.rs=// budget: table\nfn g() {}\n// budget: end')" "logic in a table region"
expect 1 "a closure in a table region fails" \
  "$(tree tableclo 100 100 '[]' $'src/lib.rs=// budget: table\nconst F: fn(u8) -> u8 = |x| x;\n// budget: end')" "logic in a table region"
expect 1 "a table region that never ends fails" \
  "$(tree unclosed 100 100 '[]' $'src/lib.rs=// budget: table\nconst A: u8 = 1;')" "never ends"
expect 1 "an end without a start fails" "$(tree unopened 100 100 '[]' $'src/lib.rs=const A: u8 = 1;\n// budget: end')" "never opened"
expect 1 "over the logical-line budget fails" "$(tree overl 1 100 '[]' "src/lib.rs=$LOGIC" "src/b.rs=$LOGIC")" "logical lines"
expect 1 "over the cognitive budget fails" "$(tree overc 100 1 '[]' "src/lib.rs=$LOGIC")" "cognitive complexity"
TESTS=$'#[cfg(test)]\nmod tests {\n    fn h(x: i32) -> i32 { if x > 0 { if x > 1 { 2 } else { 1 } } else { 0 } }\n}'
expect 0 "#[cfg(test)] code is not counted" "$(tree cfgtest 1 1 '[]' "src/lib.rs=$TESTS")"
expect 0 "src/errors_gen.rs is not counted" "$(tree generated 1 1 '[]' "src/lib.rs=pub const A: u8 = 1;" "src/errors_gen.rs=$LOGIC")"
expect 1 "a shipped tool counts toward the budget" \
  "$(tree tool 1 100 '["tools/x"]' "src/lib.rs=$LOGIC" "tools/x/src/main.rs=$LOGIC")" "logical lines"
expect 0 "an unshipped tool does not count" "$(tree notool 1 100 '[]' "src/lib.rs=$LOGIC" "tools/x/src/main.rs=$LOGIC")"
expect 1 "a shipped tool without src fails" "$(tree notoolsrc 100 100 '["tools/y"]' "src/lib.rs=$LOGIC")" "has no tools/y/src"
RCA=/nonexistent/rust-code-analysis-cli expect 1 "a missing tool fails, it does not skip" "$(tree norca 100 100 '[]' "src/lib.rs=$LOGIC")" "is not installed"
sed -i 's/0.0.25/0.0.1/' "$W/pos/src/definitions/budget.toml"
expect 1 "a tool at another version than the pin fails" "$W/pos" "ADR 0015 pins"
expect 0 "this repository is within its budget" "$R"

printf '%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
