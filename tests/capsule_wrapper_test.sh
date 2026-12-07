#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0 AND CC-BY-SA-4.0
# MPL-2.0 (code) and CC-BY-SA-4.0 (prose)
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
#
# Hermetic test of the bin/idris2 wrapper that scripts/proto/make-capsule.sh writes from capsule.json (ADR 0018).
# Canary 13 (wrapper_by_name) checks the same wrapper on a real capsule, but only in the factory workflow, after a full
# Chez Scheme and Idris 2 build. This test needs neither: stub prefixes stand in for them. The stub idris2.so's #! names
# the stub Chez prefix, which is deleted after packing, so "the build machine's Chez is absent" holds literally. The
# stub scheme prints the argv and environment it was given.
# Checks: by name on PATH, by path, through a symlink, from a path with a space; the argv is capsule.json's exec.idris2;
# the caller's values stand and unset ones get the capsule's default; LD_LIBRARY_PATH is prepended, not replaced.
# Negative controls: upstream's wrapper shape exits 127 in the same tree, and a capsule.json value that sh would not
# take literally fails the build with no capsule written.
# Linux only: the wrapper's macOS branch (zsh :A) is covered by canary 13 on the macOS factory runners.
# Run: bash tests/capsule_wrapper_test.sh
set -euo pipefail
repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
mk="$repo/scripts/proto/make-capsule.sh"
command -v jq >/dev/null 2>&1 || { echo 'FAIL: jq is required' >&2; exit 1; }
[ "$(uname)" = Linux ] || { echo "FAIL: this test runs on Linux only (got $(uname)); macOS is covered by canary 13" >&2; exit 1; }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fails=0
pass() { echo "[PASS] $1"; }
fail() { echo "[FAIL] $1: $2" >&2; fails=$((fails + 1)); }
verdict() { # NAME MESSAGE-IF-FAILED, with the condition's status in $?
  if [ "$1" = 0 ]; then pass "$2"; else fail "$2" "$3"; fi
}

# Stub prefixes. The stub scheme answers `--program FILE ARGS...` by printing what it was given.
chez="$work/build-machine/chez-prefix"; idris="$work/build-machine/idris2-prefix"
mkdir -p "$chez/bin" "$chez/lib/csv10.4.1/ta6le" "$idris/bin/idris2_app"
cat > "$chez/bin/scheme" <<'EOF'
#!/bin/sh
[ "$1" = --program ] || { echo "stub scheme: expected --program, got $1" >&2; exit 64; }
[ -f "$2" ] || { echo "stub scheme: no program file $2" >&2; exit 66; }
printf 'program=%s\n' "$2"; shift 2
for a in "$@"; do printf 'arg=%s\n' "$a"; done
printf 'IDRIS2_PREFIX=%s\nCHEZ=%s\nSCHEMEHEAPDIRS=%s\nIDRIS2_INC_SRC=%s\nLD_LIBRARY_PATH=%s\n' \
  "${IDRIS2_PREFIX-<unset>}" "${CHEZ-<unset>}" "${SCHEMEHEAPDIRS-<unset>}" "${IDRIS2_INC_SRC-<unset>}" "${LD_LIBRARY_PATH-<unset>}"
EOF
# idris2.so names the build machine's Chez in its #!, as upstream's install does; upstream's wrapper runs it directly.
printf '#!%s/bin/scheme --program\n;; stub compiler\n' "$chez" > "$idris/bin/idris2_app/idris2.so"
cat > "$idris/bin/idris2" <<'EOF'
#!/bin/sh
DIR="$(dirname "$(readlink -f -- "$0")")"
exec "$DIR/idris2_app/idris2.so" "$@"
EOF
chmod 755 "$chez/bin/scheme" "$idris/bin/idris2_app/idris2.so" "$idris/bin/idris2"
cp "$idris/bin/idris2" "$work/upstream-wrapper"

build() { # build OUT CHEZ_VERSION
  bash "$mk" --chez "$chez" --idris2 "$idris" --chez-version "$2" --idris2-version 0.8.0 \
    --target x86_64-unknown-linux-gnu --machine ta6le --out "$1" --gzip-only
}

# Negative control first, while the stub Chez still exists: a value with a " must fail the build and write no capsule.
if build "$work/bad" '10.4"1' >"$work/bad.log" 2>&1; then
  fail unsafe_value_fails_build "make-capsule.sh succeeded with a \" in SCHEMEHEAPDIRS"
elif grep -q 'not safe for sh' "$work/bad.log" && ! ls "$work/bad"/*.tar.gz >/dev/null 2>&1; then
  pass unsafe_value_fails_build
else
  fail unsafe_value_fails_build "failed, but not on the safety check: $(tr '\n' '|' < "$work/bad.log")"
fi

build "$work/out" 10.4.1 >"$work/build.log" 2>&1 || { cat "$work/build.log" >&2; echo 'FAIL: make-capsule.sh failed' >&2; exit 1; }
rm -rf "$work/build-machine"   # the build machine's Chez is now absent
cap="$work/installed capsule"; mkdir -p "$cap"
tar -xzf "$work/out"/idris2-0.8.0-x86_64-unknown-linux-gnu-chez10.4.1.tar.gz -C "$cap"
[ ! -e "$chez/bin/scheme" ] || { echo 'FAIL: the build-time Chez prefix still exists' >&2; exit 1; }
head -n1 "$cap/bin/idris2_app/idris2.so" | grep -qF "#!$chez/bin/scheme" ||
  { echo 'FAIL: idris2.so does not name the (deleted) build-time Chez' >&2; exit 1; }

set +e
if cmp -s "$cap/bin/idris2" "$work/upstream-wrapper"; then false; fi; verdict $? wrapper_replaced 'capsule still holds upstream bin/idris2'
(cd "$cap" && sha256sum -c --quiet sha256sums.txt); verdict $? sums_cover_wrapper 'sha256sums.txt does not match'

expect_run() { # NAME OUTPUT EXIT
  local want="program=$cap/bin/idris2_app/idris2.so
arg=--version
arg=a b"
  [ "$3" = 0 ] && [ "$(printf '%s\n' "$2" | sed -n 1,3p)" = "$want" ]
  verdict $? "$1" "exit $3, got: $(printf '%s' "$2" | tr '\n' '|')"
}
out=$(env -i HOME="$work" PATH="$cap/bin:/usr/bin:/bin" idris2 --version 'a b' 2>&1); expect_run by_name "$out" $?
out=$(env -i HOME="$work" PATH=/usr/bin:/bin "$cap/bin/idris2" --version 'a b' 2>&1); expect_run by_path "$out" $?
ln -s "$cap/bin/idris2" "$work/idris2-link"
out=$(env -i HOME="$work" PATH=/usr/bin:/bin "$work/idris2-link" --version 'a b' 2>&1); expect_run via_symlink "$out" $?

# Defaults only where the caller set none: CHEZ and LD_LIBRARY_PATH come from the caller here, the rest are unset.
out=$(env -i HOME="$work" PATH="$cap/bin:/usr/bin:/bin" CHEZ=/caller/scheme LD_LIBRARY_PATH=/caller/lib idris2 2>&1); rc=$?
want="IDRIS2_PREFIX=$cap
CHEZ=/caller/scheme
SCHEMEHEAPDIRS=$cap/lib/csv10.4.1/%m
IDRIS2_INC_SRC=$cap/bin/idris2_app
LD_LIBRARY_PATH=$cap/bin/idris2_app:/caller/lib"
[ $rc = 0 ] && [ "$(printf '%s\n' "$out" | grep -v '^program=')" = "$want" ]
verdict $? env_defaults_not_reset "exit $rc, got: $(printf '%s' "$out" | tr '\n' '|')"

# Negative control: upstream's wrapper shape in the same tree must fail as reported (exit 127), or the checks above
# prove nothing about the #! line.
cp "$work/upstream-wrapper" "$cap/bin/idris2-upstream"
env -i HOME="$work" PATH="$cap/bin:/usr/bin:/bin" idris2-upstream --version >/dev/null 2>&1; rc=$?
[ $rc = 127 ]; verdict $? upstream_shape_fails_127 "expected exit 127, got $rc"
set -e

[ $fails = 0 ] || { echo "capsule_wrapper_test: $fails failed" >&2; exit 1; }
echo 'capsule_wrapper_test: OK'
