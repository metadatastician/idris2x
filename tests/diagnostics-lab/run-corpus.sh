#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell
# run-corpus.sh — record the stock and the lab output for every corpus program.
#
# usage: run-corpus.sh IDRIS2 IDRIS2_DIAG [--check]
#   IDRIS2       the stock compiler (idris2 0.8.0, unmodified)
#   IDRIS2_DIAG  the lab renderer built from src/lab/diagnostics
#   --check      compare with the committed outputs instead of writing them;
#                exit 1 on any difference (the golden test)
#
# Each program is copied into a fresh scratch directory and checked there, so
# no build/ directory lands in the corpus. Outputs are stored under results/:
#   stock/<C>.txt  new/<C>.txt  new/<C>.json
# Every program is meant to fail: a program that checks is a corpus error and
# fails this script loudly.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
IDRIS2=${1:?usage: run-corpus.sh IDRIS2 IDRIS2_DIAG [--check]}
DIAG=${2:?usage: run-corpus.sh IDRIS2 IDRIS2_DIAG [--check]}
mode=${3:-write}
out="$here/results"
[ "$mode" = "--check" ] && out=$(mktemp -d)
mkdir -p "$out/stock" "$out/new"
fail=0
for src in "$here"/corpus/C*.idr; do
  name=$(basename "$src" .idr)
  work=$(mktemp -d)
  cp "$src" "$work/"
  ( cd "$work"
    set +e
    "$IDRIS2" --no-color --check "$name.idr" > stock.txt 2>&1; s=$?
    "$DIAG" "$name.idr" > new.txt 2>&1; n=$?
    "$DIAG" --json "$name.idr" > new.json 2>&1; j=$?
    set -e
    if [ "$s" -eq 0 ] || [ "$n" -ne 1 ] || [ "$j" -ne 1 ]; then
      echo "FAIL $name: expected a failing program (stock=$s text=$n json=$j)" >&2
      exit 1
    fi ) || fail=1
  cp "$work/stock.txt" "$out/stock/$name.txt"
  cp "$work/new.txt" "$out/new/$name.txt"
  cp "$work/new.json" "$out/new/$name.json"
  rm -rf "$work"
done
if [ "$mode" = "--check" ]; then
  if diff -r "$here/results" "$out" > "$out.diff"; then
    echo "golden: all outputs match the committed results"
  else
    cat "$out.diff" >&2; echo "golden: outputs differ from the committed results" >&2; fail=1
  fi
  rm -rf "$out" "$out.diff"
fi
exit "$fail"
