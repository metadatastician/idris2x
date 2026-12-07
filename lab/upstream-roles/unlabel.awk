# SPDX-License-Identifier: MPL-2.0
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell
# unlabel.awk: rewrite step 2's labelled block back into stock's form, so a
# diff against the stock expected output shows anything else that changed.
#   Expected type:            When unifying:
#       E               ->        G
#   Given type:               and:
#       G                         E
# Lines are buffered: "Expected type:" opens a block of four lines.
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
