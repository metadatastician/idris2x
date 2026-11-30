-- SPDX-License-Identifier: MPL-2.0
-- SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell
module T0001Fixed

import Data.Vect

total
joinV : Vect n a -> Vect m a -> Vect (n + m) a
joinV xs ys = xs ++ ys
