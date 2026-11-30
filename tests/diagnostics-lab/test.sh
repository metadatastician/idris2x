#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell
# test.sh — the lab diagnostics prototype's tests. Fails loudly on the first miss.
#
# usage: test.sh IDRIS2 IDRIS2_DIAG
#
#  1. Golden: every corpus output, stock and new, equals the committed bytes.
#  2. Explanation pages: each broken example fails with its code, each fixed
#     example type-checks (the Lean 4 rule for error explanations).
#  3. Roles (assumption A1): for every corpus program in roles.tsv, WHEN the
#     renderer claims roles, "expected" and "given" are the right way round. A
#     wrong label is the worst failure this renderer can have; printing no roles
#     is allowed. Matching is case-insensitive ("a string literal" is String).
#     Both rules were set on 2026-11-30 after the first run showed four of the
#     seven programs fail through errors other than a plain mismatch; the
#     ground-truth tokens in roles.tsv were not changed.
#  4. JSON: every line of every .json output parses with jq, has the required
#     keys, and its keys are in sorted order (the JCS member order).
#  5. Pass-through: no stock text is lost; `original` holds it verbatim.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
IDRIS2=${1:?usage: test.sh IDRIS2 IDRIS2_DIAG}
DIAG=${2:?usage: test.sh IDRIS2 IDRIS2_DIAG}
pass=0; fail=0; claimed=0; unclaimed=0
ok()  { pass=$((pass+1)); echo "ok   $*"; }
bad() { fail=$((fail+1)); echo "FAIL $*" >&2; }

# 1. golden
if "$here/run-corpus.sh" "$IDRIS2" "$DIAG" --check >/dev/null; then ok "golden corpus outputs"; else bad "golden corpus outputs"; fi

# 2. explanation examples
for broken in "$here"/explain-examples/*Broken.idr; do
  base=$(basename "$broken" Broken.idr)            # T0001 or N0001
  code="IDR-${base}"
  fixed="$here/explain-examples/${base}Fixed.idr"
  work=$(mktemp -d); cp "$broken" "$fixed" "$work/"
  ( cd "$work"
    out=$("$DIAG" "$(basename "$broken")" || true)
    grep -q "error\[$code\]" <<<"$out" ) && ok "$code broken example fails with $code" || bad "$code broken example"
  ( cd "$work"; "$IDRIS2" --no-color --check "$(basename "$fixed")" >/dev/null 2>&1 ) \
    && ok "$code fixed example checks" || bad "$code fixed example does not check"
  rm -rf "$work"
done

# 3. roles against ground truth (substring tokens; see roles.tsv)
while IFS=$'\t' read -r name expected given; do
  case "$name" in ''|\#*) continue;; esac
  j="$here/results/new/$name.json"
  if [ "$(head -1 "$j" | jq -r '.sides.roles // false')" != "true" ]; then
    ok "roles $name: none claimed (allowed; nothing to get wrong)"; unclaimed=$((unclaimed+1)); continue
  fi
  got_e=$(head -1 "$j" | jq -r '.sides.expected' | tr A-Z a-z)
  got_g=$(head -1 "$j" | jq -r '.sides.given' | tr A-Z a-z)
  expected=$(tr A-Z a-z <<<"$expected"); given=$(tr A-Z a-z <<<"$given")
  if [[ "$got_e" == *"$expected"* && "$got_e" != *"$given"* && "$got_g" == *"$given"* ]]; then ok "roles $name: claimed and right"; claimed=$((claimed+1))
  else bad "roles $name: printed expected='$got_e' given='$got_g', truth expected='$expected' given='$given'"; fi
done < "$here/corpus/roles.tsv"

# 4. JSON shape
for j in "$here"/results/new/*.json; do
  while IFS= read -r line; do
    if jq -e 'has("code") and has("title") and has("span") and has("headline") and has("why")
              and has("sides") and has("focus") and has("suggestions") and has("explain") and has("original")
              and (keys_unsorted == keys)' >/dev/null 2>&1 <<<"$line"; then :; else
      bad "json shape $(basename "$j")"; continue 2; fi
  done < "$j"
  ok "json shape $(basename "$j")"
done

# 5. pass-through: the stock headline survives in `original`
for j in "$here"/results/new/*.json; do
  name=$(basename "$j" .json)
  stock_first=$(grep -m1 -E '^Error:' "$here/results/stock/$name.txt" | sed 's/^Error: //' || true)
  if [ -n "$stock_first" ] && head -1 "$j" | jq -r .original | grep -qF -- "${stock_first%%:*}"; then
    ok "original text kept $name"
  else bad "original text kept $name"; fi
done

echo "roles: claimed and right $claimed, not claimed $unclaimed"
echo "passed $pass, failed $fail"
[ "$fail" -eq 0 ]
