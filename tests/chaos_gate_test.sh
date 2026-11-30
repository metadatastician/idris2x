#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# chaos_gate_test.sh — the refusals of scripts/proto/chaos-gate.sh (ADR 0016, and the check-ID manifest that replaced
# its count stopgap), against a stub chaos.sh.
# The real gate builds nothing and needs a capsule toolchain; this test copies the gate and the manifest checker next to a
# stub suite that prints the RESULT line and records the check IDs it is told to, so each refusal is checked in seconds.
set -euo pipefail
R=$(cd "$(dirname "$0")/.." && pwd)
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
pass=0; fail=0
M3=$'T1/a\nT1/b\nT1/c'      # a three-check manifest

# A fake repository: the real gate and checker, a stub suite, stub binaries, and four existing directories for its arguments.
setup() {
  rm -rf "$W/r"; mkdir -p "$W/r/scripts/proto" "$W/r/target/release/examples" "$W/a" "$W/b" "$W/c" "$W/d"
  cp "$R/scripts/proto/chaos-gate.sh" "$R/scripts/proto/chaos-manifest-check.sh" "$W/r/scripts/proto/"
  printf '#!/bin/sh\nexit 0\n' > "$W/r/target/release/idris2x"
  cp "$W/r/target/release/idris2x" "$W/r/target/release/examples/fixture_server"
  # The stub prints the RESULT line named by CANNED_<style> ("passed failed exit") and records the IDs named by
  # IDS_<style> ("ID:PASS ID:FAIL ..."); each defaults to CANNED and IDS.
  cat > "$W/r/scripts/proto/chaos.sh" <<'EOF'
#!/usr/bin/env bash
v="CANNED_${IDRIS2X_STYLE}"; set -- ${!v:-$CANNED}
i="IDS_${IDRIS2X_STYLE}"; for x in ${!i:-$IDS}; do printf '%s\t%s\n' "${x%%:*}" "${x##*:}" >> "$CHAOS_IDS"; done
echo "== RESULT: $1 passed, $2 failed"; exit "$3"
EOF
  chmod +x "$W/r/scripts/proto/"*.sh "$W/r/target/release/idris2x" "$W/r/target/release/examples/fixture_server"
}
expect() { # expect <0|1> <name> <manifest text or -> <pattern>; CANNED* and IDS* are set by the caller
  local want=$1 name=$2 man=$3 pat=${4:-} got=0
  setup; [ "$man" = - ] || printf '%s\n' "$man" > "$W/r/scripts/proto/chaos-manifest.txt"
  CHAOS_GATE_WORK="$W/work" "$W/r/scripts/proto/chaos-gate.sh" "$W/a" "$W/b" "$W/c" "$W/d" > "$W/out" 2>&1 || got=1
  if [ "$got" != "$want" ]; then printf 'FAIL %s (exit %s, wanted %s)\n' "$name" "$got" "$want"; sed 's/^/     /' "$W/out"; fail=$((fail + 1)); return; fi
  if [ -n "$pat" ] && ! grep -q -- "$pat" "$W/out"; then printf 'FAIL %s (no "%s")\n' "$name" "$pat"; sed 's/^/     /' "$W/out"; fail=$((fail + 1)); return; fi
  printf 'ok   %s\n' "$name"; pass=$((pass + 1))
}

ALL="T1/a:PASS T1/b:PASS T1/c:PASS"
CANNED="3 0 0" IDS="$ALL" expect 0 "both runs pass and match the manifest" "$M3" "2 runs of 3 passed"
CANNED="3 0 0" IDS="T1/a:PASS T1/b:PASS" expect 1 "a deleted drill is MISSING" "$M3" "MISSING T1/c"
CANNED="3 0 0" IDS="$ALL T1/new:PASS" expect 1 "an unannounced drill is UNEXPECTED" "$M3" "UNEXPECTED T1/new"
CANNED="3 0 0" IDS="T1/a:PASS T1/a:PASS T1/c:PASS" expect 1 "a repeated ID fails" "$M3" "DUPLICATE T1/a"
CANNED="2 1 1" IDS="T1/a:PASS T1/b:PASS T1/c:FAIL" expect 1 "a failed check fails" "$M3" "FAILED T1/c"
CANNED="3 0 0" IDS="$ALL" expect 1 "an expected failure that passes is XPASS" $'T1/a\nT1/b\nT1/c XFAIL' "XPASS T1/c"
CANNED="2 1 1" IDS="T1/a:PASS T1/b:PASS T1/c:FAIL" expect 0 "an expected failure that fails is not a gate failure" $'T1/a\nT1/b\nT1/c XFAIL' "2 runs of 2 passed"
CANNED="3 0 0" IDS="$ALL" CANNED_b="2 0 0" expect 1 "the two styles disagreeing fails" "$M3" "pass counts differ"
CANNED="4 0 0" IDS="$ALL" expect 1 "a RESULT count that does not match the recorded IDs fails" "$M3" "recorded 3 check IDs but the RESULT line counts 4"
CANNED="3 0 3" IDS="$ALL" expect 1 "a non-zero exit with no failed check fails" "$M3" "failures or non-zero exit"
CANNED="3 0 0" IDS="$ALL" expect 1 "a missing manifest fails" - "missing or empty manifest"
if [ -s "$R/scripts/proto/chaos-manifest.txt" ]; then printf 'ok   %s\n' "this repository has a chaos-manifest.txt"; pass=$((pass + 1))
else printf 'FAIL %s\n' "this repository has a non-empty chaos-manifest.txt"; fail=$((fail + 1)); fi

printf '%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
