-- SPDX-License-Identifier: MPL-2.0
-- SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell
||| From the compiler's own `Error` values to a `Diagnostic`.
|||
||| Built against the unmodified Idris 2 0.8.0 API package (`-p idris2`). It
||| patches nothing: it reads the same `Error` the stock printer reads. Classes
||| it does not yet structure fall back to the stock text, labelled as such.
module FromError

import Core.Context
import Core.Core
import Core.Env
import Core.FC
import Core.Normalise
import Core.TT
import Idris.Error
import Idris.Pretty
import Idris.REPL.Opts
import Idris.Resugar
import Idris.Syntax
import Libraries.Text.PrettyPrint.Prettyprinter
import Libraries.Text.PrettyPrint.Prettyprinter.Render.String as RS

import Data.List
import Data.List1
import Data.String

import Diagnostic

%default covering

explainBase : String
explainBase = "https://github.com/metadatastician/idris2x/blob/main/docs/dx/compiler-errors/explain/"

||| Render a term the way the stock printer does (normalise holes, resugar),
||| but as one line of plain text.
showTerm : {vars : _} -> {auto c : Ref Ctxt Defs} -> {auto s : Ref Syn SyntaxInfo} ->
           Env Term vars -> Term vars -> Core String
showTerm env tm
    = do defs <- get Ctxt
         ntm <- normaliseHoles defs env tm
         itm <- resugar env ntm
         pure (RS.renderString (layoutPretty (MkLayoutOptions Unbounded) (prettyBy Syntax itm)))

toSpan : String -> FC -> Maybe Span
toSpan file fc
    = do (_, (sl, sc), (el, ec)) <- isNonEmptyFC fc
         pure (MkSpan file (sl + 1) (sc + 1) (el + 1) (ec + 1))

stockText : {auto c : Ref Ctxt Defs} -> {auto s : Ref Syn SyntaxInfo} ->
            {auto o : Ref ROpts REPLOpts} -> Error -> Core String
stockText err
    = do doc <- perror err
         pure (RS.renderString (layoutPretty (MkLayoutOptions Unbounded) doc))

------------------------------------------------------------------------------
-- Reading the shape of a printed type

||| The head word of a printed type: `Vect` for `Vect n a`, `->` for a function,
||| `=` for an equality, `,` for a pair.
headOf : String -> String
headOf t
    = let t' = trim t in
      if isInfixOf " -> " t' then "->"
      else if isInfixOf " = " t' then "="
      else if isPrefixOf "(" t' && isInfixOf ", " t' then ","
      else case Data.String.words t' of
                (w :: _) => w
                [] => ""

||| The type after the last top-level arrow, roughly: enough for "is this a
||| function still waiting for arguments whose result is the expected type".
resultOf : String -> String
resultOf t = case reverse (split (== '>') t) of
                  (r ::: _) => trim r

||| Two pair types whose components are the same two types the other way round.
swappedPair : String -> String -> Bool
swappedPair g e
    = case (parts g, parts e) of
           (Just (a, b), Just (c, d)) => a == d && b == c && a /= b
           _ => False
  where
    parts : String -> Maybe (String, String)
    parts s = let s' = trim s in
              if isPrefixOf "(" s' && isSuffixOf ")" s'
                 then case split (== ',') (substr 1 (minus (length s') 2) s') of
                           (a ::: [b]) => Just (trim a, trim b)
                           _ => Nothing
                 else Nothing

------------------------------------------------------------------------------
-- Rules: plain-language why, and suggestions, keyed on the two types

||| One sentence of why, from the part where the types first differ.
whyFor : (given, expected : String) -> String
whyFor g e
    = case (headOf g, headOf e) of
        ("Vect", "Vect") =>
           "A Vect's length is part of its type, so two Vects whose lengths Idris cannot show equal are different types."
        ("=", "=") =>
           "Idris proves an equality by computing both sides; these sides do not compute to the same value, so Refl does not fit."
        _ => if headOf g == "->" && trim (resultOf g) == trim e
                then "This is a function that still needs more arguments; only after them would it give the expected type."
                else "The value here has one type, but the place it is used needs another, and Idris found no way to make them the same."

||| Suggestions from the two whole types and the part that differs.
suggestFor : (given, expected : String) -> (fg, fe : String) -> List Suggestion
suggestFor g e fg fe
    = nub' $ concatMap rule (the (List (String, String)) [(g, e), (fg, fe)])
  where
    nub' : List Suggestion -> List Suggestion
    nub' [] = []
    nub' (x :: xs) = x :: nub' (filter (\y => y.text /= x.text) xs)

    rule : (String, String) -> List Suggestion
    rule (a, b)
      = case (headOf a, headOf b) of
          ("Nat", "Integer") => [MkSuggestion Confident "convert the Nat with `cast`, e.g. `cast (length xs)`"]
          ("Integer", "Nat") => [MkSuggestion Confident "convert the Integer with `integerToNat` (negative values become 0)"]
          ("String", "Char") => [MkSuggestion Confident "a Char is written in single quotes: `'J'`, not `\"J\"`"]
          ("Char", "String") => [MkSuggestion Confident "a String is written in double quotes, or make one from a Char with `singleton`"]
          ("List", "Vect") => [MkSuggestion Confident "convert the List with `fromList` (from Data.Vect)"]
          ("Vect", "List") => [MkSuggestion Confident "convert the Vect with `toList`"]
          ("Maybe", _) =>
             if trim (substr 6 (length a) a) == trim b || isSuffixOf (trim b) a
                then [MkSuggestion Confident "this is a `Maybe`: handle `Nothing` with `case`, `maybe` or `fromMaybe` before using the value"]
                else []
          ("Vect", "Vect") => [MkSuggestion Possible "if the lengths really differ, change the stated length in the type (for `++` it is `n + m`)"]
          ("=", "=") => [MkSuggestion Possible "`+` on Nat computes on its first argument only: `0 + n` reduces but `n + 0` does not; use a library lemma (e.g. `plusZeroRightNeutral`) or prove it by induction"]
          (",", ",") => if swappedPair a b then [MkSuggestion Confident "the two components are in the wrong order; swap them"] else []
          ("->", _) => if trim (resultOf a) == trim b
                          then [MkSuggestion Confident "supply the missing argument(s); the function still expects a value before it returns the needed type"]
                          else []
          (_, "IO") => if headOf a /= "IO"
                          then [MkSuggestion Confident "an IO action is needed here: call one (e.g. `putStrLn`), or wrap a plain value with `pure`"]
                          else []
          _ => []

||| Nat arithmetic in an equality: `plus n m` is how `n + m` prints here.
arithHint : (a, b : String) -> List Suggestion
arithHint a b
    = if isInfixOf "plus " a || isInfixOf "plus " b
         then [ MkSuggestion Possible
                  "`plus x y` is `x + y`. If the two really differ, the stated type is wrong (for `xs ++ ys` the length is `n + m`)"
              , MkSuggestion Possible
                  "if they are equal but Idris cannot see it (`n + 0` does not compute, because `+` recurses on its first argument), use a lemma such as `plusZeroRightNeutral`, or prove it by induction" ]
         else []

||| `FromString T`, `Num T`, `FromChar T`, `FromDouble T`: a literal at type T.
||| Drop one pair of outer parentheses: `(IO ())` reads as `IO ()`.
unparen : String -> String
unparen s = if isPrefixOf "(" s && isSuffixOf ")" s then substr 1 (minus (length s) 2) s else s

literalGoal : String -> Maybe (String, String, String)
literalGoal g
    = case Data.String.words g of
           ("FromString" :: rest) => Just ("string", "FromString", unparen (unwords rest))
           ("Num" :: rest) => Just ("number", "Num", unparen (unwords rest))
           ("FromChar" :: rest) => Just ("character", "FromChar", unparen (unwords rest))
           ("FromDouble" :: rest) => Just ("decimal", "FromDouble", unparen (unwords rest))
           _ => Nothing

literalHint : (kind, ty : String) -> List Suggestion
literalHint "string" "Char" = [MkSuggestion Confident "a Char is written in single quotes: `'J'`, not `\"J\"`"]
literalHint "string" ty
    = if isPrefixOf "IO" ty || isPrefixOf "(IO" ty
         then [MkSuggestion Confident "an IO action is needed: print the text with `putStrLn \"...\"`, or return a value with `pure`"]
         else []
literalHint "number" "String"
    = [ MkSuggestion Possible "if arguments or the parts of a pair are in the wrong order, swap them"
      , MkSuggestion Possible "if you meant the digits as text, write them as a string, or convert with `show`" ]
literalHint _ _ = []

||| Strip the implicit binders off a goal so `FromString Char` reads as such
||| (as upstream `dropEnv` in Idris.Error does).
dropEnv : {vars : _} -> Env Term vars -> Term vars -> (ns ** (Env Term ns, Term ns))
dropEnv env (Bind _ n b@(Pi {}) sc) = dropEnv (b :: env) sc
dropEnv env (Bind _ n b@(Let {}) sc) = dropEnv (b :: env) sc
dropEnv env tm = (_ ** (env, tm))

||| The alternative whose error covers the widest span, if exactly one does.
widest : List (Maybe Name, Error) -> Maybe (Maybe Name, Error)
widest alts
    = let scored = map (\a@(_, e) => (width (getErrorLoc e), a)) alts
          best = foldr max 0 (map fst scored)
      in case filter (\s => fst s == best) scored of
              [(_, a)] => Just a
              _ => Nothing
  where
    width : Maybe FC -> Int
    width (Just fc) = case isNonEmptyFC fc of
                           Just (_, (sl, sc), (el, ec)) => (el - sl) * 10000 + (ec - sc)
                           Nothing => 0
    width Nothing = 0

------------------------------------------------------------------------------
-- Error to Diagnostic

||| Strip the wrappers that only say where in a definition the error arose.
unwrap : Error -> Error
unwrap (Fatal e) = unwrap e
unwrap (InType _ _ e) = unwrap e
unwrap (InCon _ e) = unwrap e
unwrap (InLHS _ _ e) = unwrap e
unwrap (InRHS _ _ e) = unwrap e
unwrap e = e

||| The innermost pair of types in a chain of unification errors.
innermost : {auto c : Ref Ctxt Defs} -> {auto s : Ref Syn SyntaxInfo} ->
            Error -> Core (Maybe (String, String))
innermost (WhenUnifying _ gam env x y inner)
    = case !(innermost inner) of
           Just p => pure (Just p)
           Nothing => do setCtxt gam
                         pure (Just (!(showTerm env x), !(showTerm env y)))
innermost (CantConvert _ gam env x y)
    = do setCtxt gam; pure (Just (!(showTerm env x), !(showTerm env y)))
innermost (CantSolveEq _ gam env x y)
    = do setCtxt gam; pure (Just (!(showTerm env x), !(showTerm env y)))
innermost _ = pure Nothing

||| Orient the innermost pair against the outer (given, expected) pair. The
||| unifier may swap the inner pair, so roles are claimed only when each inner
||| type occurs in the matching outer type and not the other way round.
orient : (given, expected : String) -> (a, b : String) -> Sides
orient g e a b
    = if isInfixOf a g && isInfixOf b e && not (isInfixOf a e && isInfixOf b g) then Roles a b
      else if isInfixOf b g && isInfixOf a e && not (isInfixOf b e && isInfixOf a g) then Roles b a
      else Unordered a b

export
toDiagnostic : {auto c : Ref Ctxt Defs} -> {auto s : Ref Syn SyntaxInfo} ->
               {auto o : Ref ROpts REPLOpts} ->
               (file : String) -> Error -> Core Diagnostic
toDiagnostic file err
    = do orig <- stockText err
         defs <- get Ctxt
         err' <- toFullNames err
         d <- build orig (unwrap err')
         put Ctxt defs
         pure d
  where
    fallback : String -> Error -> Core Diagnostic
    fallback orig e
        = pure $ MkDiagnostic "IDR-X0000" "error (not yet structured by this prototype)"
                   (toSpan file (fromMaybe EmptyFC (getErrorLoc e)))
                   (fromMaybe orig (head' (lines orig)))
                   "This class of error is passed through unchanged; see the original text."
                   Nothing Nothing [] (explainBase ++ "IDR-X0000.adoc") orig

    build : String -> Error -> Core Diagnostic
    -- ASSUMPTION A1 (checked on the corpus, not proven): the outermost
    -- WhenUnifying raised by `checkExp` carries (given, expected), in that order
    -- (TTImp/Elab/Check.idr, convertWithLazy called with `got exp`).
    build orig e@(WhenUnifying fc gam env x y _)
        = do setCtxt gam
             g <- showTerm env x
             ex <- showTerm env y
             inner <- innermost e
             let focus : Maybe Sides
                 focus = case inner of
                              Just (a, b) => if (a == g && b == ex) || (a == ex && b == g)
                                                then Nothing
                                                else Just (orient g ex a b)
                              Nothing => Nothing
             let fgfe : (String, String)
                 fgfe = case focus of
                             Just (Roles a b) => (a, b)
                             _ => (g, ex)
             pure $ MkDiagnostic "IDR-T0001" "type mismatch" (toSpan file fc)
                      "This expression does not have the type this place needs."
                      (whyFor (fst fgfe) (snd fgfe)) (Just (Roles g ex)) focus
                      (suggestFor g ex (fst fgfe) (snd fgfe)) (explainBase ++ "IDR-T0001.adoc") orig
    build orig (CantConvert fc gam env x y)
        = do setCtxt gam
             a <- showTerm env x
             b <- showTerm env y
             pure $ MkDiagnostic "IDR-T0001" "type mismatch" (toSpan file fc)
                      "Two types that must be the same are not."
                      (whyFor a b) (Just (Unordered a b)) Nothing
                      [] (explainBase ++ "IDR-T0001.adoc") orig
    build orig (MaybeMisspelling inner cands)
        = do d <- build orig inner
             let ss = map (\n => MkSuggestion (if length (forget cands) == 1 then Confident else Possible)
                                              ("did you mean `" ++ n ++ "`?")) (forget cands)
             pure ({ suggestions $= (++ ss) } d)
    build orig (UndefinedName fc n)
        = pure $ MkDiagnostic "IDR-N0001" "undefined name" (toSpan file fc)
                   ("Nothing called `" ++ show n ++ "` is defined here.")
                   "Idris looked in this module and everything it imports, and found no definition with this exact name (names are case-sensitive)."
                   Nothing Nothing [] (explainBase ++ "IDR-N0001.adoc") orig
    -- Equality constraints carry no roles at all, so none are claimed.
    build orig (CantSolveEq fc gam env x y)
        = do setCtxt gam
             a <- showTerm env x
             b <- showTerm env y
             pure $ MkDiagnostic "IDR-T0001" "type mismatch" (toSpan file fc)
                      ("Idris needed `" ++ a ++ "` and `" ++ b ++ "` to be the same value, and could not show it.")
                      "Types here contain values; Idris compares them by computing, and these two do not compute to the same thing."
                      (Just (Unordered a b)) Nothing
                      (arithHint a b) (explainBase ++ "IDR-T0001.adoc") orig
    -- A literal at a type with no literal implementation. The roles are sound
    -- by construction: the goal `FromString T` names the expected type T.
    build orig e@(CantSolveGoal fc gam env g _)
        = do setCtxt gam
             let (_ ** (env', g')) = dropEnv env g
             goal <- showTerm env' g'
             case literalGoal goal of
                  Just (kind, iface, ty) =>
                    pure $ MkDiagnostic "IDR-L0001" "literal at the wrong type" (toSpan file fc)
                             ("A " ++ kind ++ " literal is used where a value of type `" ++ ty ++ "` is needed.")
                             ("A " ++ kind ++ " literal can stand for any type that has a `" ++ iface
                                ++ "` implementation; `" ++ ty ++ "` has none, so the literal cannot be a `" ++ ty ++ "`.")
                             (Just (Roles ("a " ++ kind ++ " literal") ty)) Nothing
                             (literalHint kind ty) (explainBase ++ "IDR-L0001.adoc") orig
                  Nothing => fallback orig e
    -- An overloaded name where every meaning failed. Show the meaning whose
    -- failure covers the widest span: the others failed on an argument, so they
    -- did not even accept the input. A heuristic; it says so.
    build orig e@(AllFailed alts)
        = case widest alts of
               Just (n, inner) =>
                 do d <- build orig (unwrap inner)
                    let others = length alts `minus` 1
                    pure ({ headline := "This name has " ++ show (length alts) ++ " meanings here, and none fits. The closest, `"
                                        ++ maybe "?" show n ++ "`, fails: " ++ d.headline
                          , suggestions $= (++ [MkSuggestion Possible
                                ("the other " ++ show others ++ " meaning(s) failed on an argument, so they are not shown; the original text lists them")]) } d)
               Nothing => fallback orig e
    build orig e = fallback orig e
