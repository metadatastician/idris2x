-- SPDX-License-Identifier: MPL-2.0
-- SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell
module C12UndefinedCase

-- A Prelude name with the wrong capitalisation.
total
size : List a -> Nat
size xs = Length xs
