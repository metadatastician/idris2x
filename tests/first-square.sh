#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Run against the prepared Linux preview described in docs/QUICKSTART.adoc.
set -euo pipefail
preview=${1:?pass the prepared first-square folder}
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
kit="$work/first square ü"
visitor_home="$work/visitor home"
mkdir "$kit" "$visitor_home"
cp -- "$preview"/{Square.idr,draw,idris2x,idris2x.lock,capsule.tar.gz} "$kit/"

# The visitor has no compiler on PATH and no pre-existing idris2x cache.
draw() {
  env -i HOME="$visitor_home" PATH=/usr/bin:/bin LANG=C.UTF-8 timeout 60 "$kit/draw"
}

# A broken download must fail before either a program or a cached install can mask it.
mv "$kit/capsule.tar.gz" "$work/good.tar.gz"
printf 'damaged' > "$kit/capsule.tar.gz"
status=0
draw </dev/null >"$work/out" 2>"$work/err" || status=$?
[[ $status == 11 && ! -s "$work/out" ]]
grep -Fq 'E-HASH-MISMATCH' "$work/err"
mv "$work/good.tar.gz" "$kit/capsule.tar.gz"

# Exact rows catch a missing program, a stale binary, or a recovery that only echoes its hint.
printf 'large\n4\n\n' | draw >"$work/out"
diff -u - "$work/out" <<'DRAWING'
###
###
###
Type a size from 1 to 9 to redraw. Press Enter on an empty line to finish.
A size is a whole number from 1 to 9. Type 4 and press Enter.
####
####
####
####
DRAWING

sed -i "s/ink = '#'/ink = '*'/" "$kit/Square.idr"
draw </dev/null >"$work/out"
diff -u - "$work/out" <<'DRAWING'
***
***
***
Type a size from 1 to 9 to redraw. Press Enter on an empty line to finish.
DRAWING

# A recent successful draw must never hide a failed source edit.
sed -i '/^import Data.List/a import FirstSquareMissingModule' "$kit/Square.idr"
status=0
draw </dev/null >"$work/out" 2>"$work/err" || status=$?
[[ $status == 1 ]]
grep -Fq 'Module FirstSquareMissingModule not found' "$work/out"
grep -Fq 'undo the last change' "$work/err"
if grep -Eq '^[#*]+$' "$work/out"; then
  echo 'first-square drew a stale square after a failed edit' >&2
  exit 1
fi

echo 'first-square passed: damaged bundle, cold draw, recovery, source edit, missing import and end-of-input'
