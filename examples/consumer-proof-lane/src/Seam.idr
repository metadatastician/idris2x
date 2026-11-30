-- SPDX-License-Identifier: MPL-2.0
-- SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
-- A stand-in for a consumer's ABI seam: a field layout with a proof that its offsets are aligned and increasing.
-- The proof lane only needs it to type-check; a broken copy (see the rehearsal) must not.
module Seam

import Data.Nat

%default total

public export
record Field where
  constructor MkField
  name   : String
  offset : Nat
  size   : Nat

||| Each field starts where the one before it ends, or later.
public export
data Ordered : List Field -> Type where
  Nil1  : Ordered []
  One   : Ordered [f]
  Cons2 : {a, b : Field} -> LTE (offset a + size a) (offset b) -> Ordered (b :: rest) -> Ordered (a :: b :: rest)

||| A C struct { int32_t id; int64_t when; } laid out with 8-byte alignment.
public export
header : List Field
header = [MkField "id" 0 4, MkField "when" 8 8]

export
headerOrdered : Ordered Seam.header
headerOrdered = Cons2 (lteAddRight 4) One
