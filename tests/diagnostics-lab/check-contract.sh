#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell
# check-contract.sh — apply the Nickel contract src/lab/diagnostics/diagnostic.ncl
# (k9 Yard tier: pure validation) to every recorded JSON diagnostic, and check
# that it REJECTS seven corrupted records. A contract that accepts everything is
# no contract, so the negatives are part of the pass.
#
# usage: check-contract.sh NICKEL
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
N=${1:?usage: check-contract.sh NICKEL}
C="$here/../../src/lab/diagnostics/diagnostic.ncl"
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
check() { (cd "$W" && "$N" export --format json <<< "let D = import \"$C\" in ((import \"line.json\") | D.Diagnostic | D.ExplainMatches)" >/dev/null 2>&1); }
pass=0; fail=0
for j in "$here"/results/new/*.json; do
  while IFS= read -r line; do
    printf '%s\n' "$line" > "$W/line.json"
    if check; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL valid record rejected: $(basename "$j")" >&2; fi
  done < "$j"
done
base="$here/results/new/C01NatInteger.json"
while IFS='|' read -r filter why; do
  jq -c "$filter" "$base" > "$W/line.json"
  if check; then fail=$((fail+1)); echo "FAIL corrupted record accepted: $why" >&2; else pass=$((pass+1)); fi
done <<'EOF'
.code="E0308"|unregistered code
.span.line=0|0-based line
.span.col=1.5|fractional column
.span.endLine=1|span runs backwards
.sides={roles:true,given:"Nat"}|roles claimed without the expected type
.explain="x/IDR-N0001.adoc"|explanation page of another code
.suggestions=[{confidence:"sure",text:"x"}]|unknown suggestion confidence
EOF
echo "contract: passed $pass, failed $fail"
[ "$fail" -eq 0 ]
