-- SPDX-License-Identifier: MPL-2.0
-- SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell
module C06ArgOrder

-- Arguments given in the wrong order.
total
greet : String -> Nat -> String
greet name n = name ++ show n

total
hello : String
hello = greet 3 "Ada"
