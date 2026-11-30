-- SPDX-License-Identifier: MPL-2.0
-- SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell
module C01NatInteger

-- A length (Nat) used where an Integer is wanted.
total
count : List a -> Integer
count xs = length xs
