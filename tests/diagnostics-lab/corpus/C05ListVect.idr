-- SPDX-License-Identifier: MPL-2.0
-- SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell
module C05ListVect

import Data.Vect

-- A List returned where a Vect is promised.
total
toV : (xs : List a) -> Vect (length xs) a
toV xs = xs
