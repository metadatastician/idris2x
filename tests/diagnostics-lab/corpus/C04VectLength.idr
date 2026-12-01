-- SPDX-License-Identifier: MPL-2.0
-- SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell
module C04VectLength

import Data.Vect

-- Appending vectors: the result length is n + m, not n.
total
joinV : Vect n a -> Vect m a -> Vect n a
joinV xs ys = xs ++ ys
