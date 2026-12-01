-- SPDX-License-Identifier: MPL-2.0
-- SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell
--
-- Design model: roles in Idris 2's unification errors (docs/upstream/unify-roles.adoc, a draft
-- not yet sent; owner ruling D2, 2026-11-30).
--
-- Question it answers: Idris 2 reports a failed unification as a pair of terms (CantConvert,
-- WhenUnifying), and its unifier swaps the pair on some recursive paths (convertErrorS in
-- Core/Unify.idr). Can a printer tell which term the program GAVE and which the context
-- EXPECTED?
--
--   T1-T2  With a role tag that every swap also flips, yes: the given and expected terms read
--          through the tag are the same before and after any number of swaps.
--   T3     Reading position instead of the tag ("the first term is the given one") is wrong
--          after a single swap.
--   T4     Without the tag, no reader can be right: two error histories end in the same untagged
--          pair with different given terms, so no function of the pair recovers the given term.
--
-- This models the DESIGN of the proposed change. It is not a proof about the Idris 2 compiler,
-- whose unifier is not modelled beyond "a path is a sequence of swap-or-not steps". All proofs
-- are constructive and total; no escape hatches.

module Diagnostics.UnifyRoles

%default total

||| Which position holds the term the program gave.
public export
data Roles = GivenFirst | ExpectedFirst

public export
flipRoles : Roles -> Roles
flipRoles GivenFirst = ExpectedFirst
flipRoles ExpectedFirst = GivenFirst

||| A unification error as the proposal would throw it: the two terms, in whatever order the
||| unifier holds them, and the tag saying which is which.
public export
record Tagged t where
  constructor MkTagged
  roles : Roles
  left  : t
  right : t

public export
given : Tagged t -> t
given (MkTagged GivenFirst l _) = l
given (MkTagged ExpectedFirst _ r) = r

public export
expected : Tagged t -> t
expected (MkTagged GivenFirst _ r) = r
expected (MkTagged ExpectedFirst l _) = l

||| What convertErrorS does to the pair when its swap flag is set, plus the one new obligation
||| the proposal adds: flip the tag in the same step.
public export
swapT : Tagged t -> Tagged t
swapT (MkTagged r l rt) = MkTagged (flipRoles r) rt l

||| An error's history on its way out of the unifier: at each step it is swapped or not.
public export
along : List Bool -> Tagged t -> Tagged t
along [] e = e
along (True :: ss) e = along ss (swapT e)
along (False :: ss) e = along ss e

------------------------------------------------------------------------------
-- T1. One swap changes neither role.

export
swapKeepsGiven : (e : Tagged t) -> given (swapT e) = given e
swapKeepsGiven (MkTagged GivenFirst _ _) = Refl
swapKeepsGiven (MkTagged ExpectedFirst _ _) = Refl

export
swapKeepsExpected : (e : Tagged t) -> expected (swapT e) = expected e
swapKeepsExpected (MkTagged GivenFirst _ _) = Refl
swapKeepsExpected (MkTagged ExpectedFirst _ _) = Refl

------------------------------------------------------------------------------
-- T2. Any history changes neither role.

export
alongKeepsGiven : (ss : List Bool) -> (e : Tagged t) -> given (along ss e) = given e
alongKeepsGiven [] e = Refl
alongKeepsGiven (True :: ss) e = trans (alongKeepsGiven ss (swapT e)) (swapKeepsGiven e)
alongKeepsGiven (False :: ss) e = alongKeepsGiven ss e

export
alongKeepsExpected : (ss : List Bool) -> (e : Tagged t) -> expected (along ss e) = expected e
alongKeepsExpected [] e = Refl
alongKeepsExpected (True :: ss) e = trans (alongKeepsExpected ss (swapT e)) (swapKeepsExpected e)
alongKeepsExpected (False :: ss) e = alongKeepsExpected ss e

------------------------------------------------------------------------------
-- T3. Reading by position is wrong after one swap, whenever the two terms differ.

||| What a printer without the tag does today in effect: call the first term "given".
public export
positional : Tagged t -> t
positional e = left e

export
positionalWrongAfterSwap : (a, b : t) -> Not (a = b) ->
                           Not (positional (swapT (MkTagged GivenFirst a b)) = a)
positionalWrongAfterSwap a b neq prf = neq (sym prf)

------------------------------------------------------------------------------
-- T4. Without the tag, nothing can recover the given term.

||| The pair Idris 2 throws today: the tag forgotten.
public export
untag : Tagged t -> (t, t)
untag e = (left e, right e)

||| No reader of the untagged pair returns the given term for every history. The witnesses:
||| history [swap] on (0, 1) and history [] on (1, 0) both end as the pair (1, 0), but their
||| given terms are 0 and 1.
zeroNotOne : the Nat 0 = 1 -> Void
zeroNotOne Refl impossible

export
noUntaggedReader : (f : (Nat, Nat) -> Nat) ->
                   Not ((ss : List Bool) -> (a, b : Nat) ->
                        f (untag (along ss (MkTagged GivenFirst a b))) = a)
noUntaggedReader f claim =
  let p0 : (f (1, 0) = 0) = claim [True] 0 1
      p1 : (f (1, 0) = 1) = claim [] 1 0
  in zeroNotOne (trans (sym p0) p1)
