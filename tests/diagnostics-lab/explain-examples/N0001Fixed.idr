-- SPDX-License-Identifier: MPL-2.0
-- SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell
module N0001Fixed

total
double : Nat -> Nat
double x = x * 2

total
four : Nat
four = double 2
