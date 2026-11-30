-- SPDX-License-Identifier: MPL-2.0
-- SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell
module C08MaybeUnwrap

-- A Maybe used as if it were the value inside.
total
safeHead : List a -> Maybe a
safeHead [] = Nothing
safeHead (x :: _) = Just x

total
firstPlusOne : List Nat -> Nat
firstPlusOne xs = safeHead xs + 1
