-- SPDX-License-Identifier: MPL-2.0
-- SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell
module C03MissingArg

-- A function applied to too few arguments.
total
add : Nat -> Nat -> Nat
add x y = x + y

total
three : Nat
three = add 1
