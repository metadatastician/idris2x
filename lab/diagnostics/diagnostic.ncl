# SPDX-License-Identifier: MPL-2.0
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell
#
# The Diagnostic record (Diagnostic.idr) as a Nickel contract: pure validation,
# no side effects, so it fits the k9 Yard tier. A k9 component (or CI) can apply
# it to each line `idris2-diag --json` prints.
#
#   nickel export --format json <<< 'let D = import "diagnostic.ncl" in (import "line.json") | D.Diagnostic'
#
# It checks the facts the renderer must never get wrong, beyond shape:
#   * a code is one of the registered names;
#   * a span is 1-based and does not run backwards;
#   * roles=true sides have both `given` and `expected`; roles=false have `a` and `b`;
#   * the explanation link names the page for its own code.
let Code = std.contract.from_predicate (fun c => std.array.elem c ["IDR-T0001", "IDR-L0001", "IDR-N0001", "IDR-X0000"]) in
let pos = fun n => std.is_number n && std.number.is_integer n && n >= 1 in
# null (no location), or a 1-based span that does not run backwards.
let SpanOrdered = std.contract.from_predicate (fun s =>
  s == null
  || (std.is_record s && std.is_string s.file
      && pos s.line && pos s.col && pos s.endLine && pos s.endCol
      && (s.endLine > s.line || (s.endLine == s.line && s.endCol >= s.col)))) in
let Sides = std.contract.from_predicate (fun s =>
  s == null
  || (s.roles == true && std.record.has_field "given" s && std.record.has_field "expected" s)
  || (s.roles == false && std.record.has_field "a" s && std.record.has_field "b" s)) in
let Confidence = std.contract.from_predicate (fun c => c == "confident" || c == "possible") in
{
  Diagnostic = {
    code | Code,
    title | String,
    span | SpanOrdered,
    headline | String,
    why | String,
    sides | Sides,
    focus | Sides,
    suggestions | Array { confidence | Confidence, text | String },
    explain | String,
    original | String,
  },
  # The explanation link must be the page for this diagnostic's own code.
  ExplainMatches = std.contract.from_predicate (fun d =>
    std.string.is_match (d.code ++ "\\.adoc$") d.explain),
}
