-- SPDX-License-Identifier: MPL-2.0
-- SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell
module C11UndefinedTypo

-- A misspelt name.
total
double : Nat -> Nat
double x = x * 2

total
four : Nat
four = doubel 2
