#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# chaos_gate_test.sh — the count logic of scripts/proto/chaos-gate.sh (ADR 0016), against a stub chaos.sh.
# The real gate builds nothing and needs a capsule toolchain; this test copies the gate next to a stub suite that
# prints the RESULT line it is told to, so each refusal can be checked in seconds.
set -euo pipefail
R=$(cd "$(dirname "$0")/.." && pwd)
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
pass=0; fail=0

# A fake repository: the real gate, a stub suite, stub binaries, and four existing directories for its arguments.
setup() {
  rm -rf "$W/r"; mkdir -p "$W/r/scripts/proto" "$W/r/target/release/examples" "$W/a" "$W/b" "$W/c" "$W/d"
  cp "$R/scripts/proto/chaos-gate.sh" "$W/r/scripts/proto/"
  printf '#!/bin/sh\nexit 0\n' > "$W/r/target/release/idris2x"
  cp "$W/r/target/release/idris2x" "$W/r/target/release/examples/fixture_server"
  # The stub prints the RESULT line named by CANNED_<style> ("passed failed exit"), defaulting to CANNED.
  cat > "$W/r/scripts/proto/chaos.sh" <<'EOF'
#!/usr/bin/env bash
v="CANNED_${IDRIS2X_STYLE}"; set -- ${!v:-$CANNED}
echo "== RESULT: $1 passed, $2 failed"; exit "$3"
EOF
  chmod +x "$W/r/scripts/proto/"*.sh "$W/r/target/release/idris2x" "$W/r/target/release/examples/fixture_server"
}
expect() { # expect <0|1> <name> <expected-file content or -> <pattern on failure>; CANNED* set by the caller
  local want=$1 name=$2 exp=$3 pat=${4:-} got=0
  setup; [ "$exp" = - ] || printf '%s\n' "$exp" > "$W/r/scripts/proto/chaos.expected"
  CHAOS_GATE_WORK="$W/work" "$W/r/scripts/proto/chaos-gate.sh" "$W/a" "$W/b" "$W/c" "$W/d" > "$W/out" 2>&1 || got=1
  if [ "$got" != "$want" ]; then printf 'FAIL %s (exit %s, wanted %s)\n' "$name" "$got" "$want"; sed 's/^/     /' "$W/out"; fail=$((fail + 1)); return; fi
  if [ -n "$pat" ] && ! grep -q -- "$pat" "$W/out"; then printf 'FAIL %s (no "%s")\n' "$name" "$pat"; fail=$((fail + 1)); return; fi
  printf 'ok   %s\n' "$name"; pass=$((pass + 1))
}

CANNED="128 0 0" expect 0 "both runs pass with the expected count" 128 "2 runs of 128 passed"
CANNED="127 0 0" expect 1 "a count below chaos.expected fails" 128 "chaos.expected says 128"
CANNED="129 0 0" expect 1 "a count above chaos.expected fails" 128 "chaos.expected says 128"
CANNED_a="128 0 0" CANNED_b="127 0 0" expect 1 "the two styles disagreeing fails" 128 "pass counts differ"
CANNED="127 1 1" expect 1 "a failed check fails" 128 "failures or non-zero exit"
CANNED="128 0 3" expect 1 "a non-zero exit with no failed check fails" 128 "failures or non-zero exit"
CANNED="128 0 0" expect 1 "a missing chaos.expected fails" - "missing"
CANNED="128 0 0" expect 1 "a chaos.expected that is not a number fails" "many" "one whole number"
n=$(tr -d ' \n' < "$R/scripts/proto/chaos.expected" 2>/dev/null || true)
if [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -gt 0 ]; then printf 'ok   %s\n' "this repository has a chaos.expected"; pass=$((pass + 1))
else printf 'FAIL %s (got "%s")\n' "this repository has a chaos.expected with a positive whole number" "$n"; fail=$((fail + 1)); fi

printf '%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
