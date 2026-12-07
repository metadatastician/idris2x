# SPDX-License-Identifier: MPL-2.0
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell
# unlabel.awk: rewrite step 2's labelled block back into stock's form, so a
# diff against the stock expected output shows anything else that changed.
#   Expected type:            When unifying:
#       E               ->        G
#   Given type:               and:
#       G                         E
# Lines are buffered: "Expected type:" opens a block of four lines.
# Step 3 also labels the inner mismatch, on one line:
#   Mismatch: expected E, given G.   ->   Mismatch between: G and E.
function unlabel_inner(s,    i, j, pre, rest, e, g) {
  i = index(s, "Mismatch: expected ")
  if (i == 0) return s
  pre = substr(s, 1, i - 1)
  rest = substr(s, i + length("Mismatch: expected "))
  j = index(rest, ", given ")
  if (j == 0 || substr(rest, length(rest)) != ".") return s
  e = substr(rest, 1, j - 1)
  g = substr(rest, j + length(", given "), length(rest) - j - length(", given "))
  return pre "Mismatch between: " g " and " e "."
}
# Step 3b keeps the stock line and appends the roles:
#   Mismatch between: G and E. Expected E, given G.   ->   Mismatch between: G and E.
function unlabel_suffix(s,    i, j) {
  i = index(s, "Mismatch between: ")
  if (i == 0) return s
  j = index(substr(s, i), ". Expected ")
  if (j == 0 || substr(s, length(s)) != ".") return s
  return substr(s, 1, i + j - 1)
}
{ $0 = unlabel_suffix(unlabel_inner($0)) }
{
  if ($0 ~ /Expected type:$/) { pre = substr($0, 1, length($0) - length("Expected type:")); state = 1; next }
  if (state == 1) { e = $0; state = 2; next }
  if (state == 2) {
    if ($0 ~ /^Given type:$/) { state = 3; next }
    print pre "Expected type:"; print e; state = 0
  }
  if (state == 3) { print pre "When unifying:"; print $0; print "and:"; print e; state = 0; next }
  print
}
