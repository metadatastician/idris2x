-- SPDX-License-Identifier: MPL-2.0
-- SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell
module C09ProofPlus

-- A proof whose sides do not reduce to the same thing.
total
plusZeroR : (n : Nat) -> n + 0 = n
plusZeroR n = Refl
