-- SPDX-License-Identifier: MPL-2.0
-- SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell
||| The seam: a structured diagnostic and its renderers.
|||
||| This module depends on nothing in the compiler. It is the part proposed for
||| upstream Idris 2: the elaborator fills a `Diagnostic`, and the REPL, the IDE
||| mode and idris2-lsp each choose a renderer instead of re-parsing prose.
module Diagnostic

import Data.List
import Data.Maybe
import Data.String

%default total

||| Where a diagnostic points. Lines and columns are 1-based, as editors show them.
public export
record Span where
  constructor MkSpan
  file      : String
  line      : Int
  col       : Int
  endLine   : Int
  endCol    : Int

||| Whether the two types carry roles we know to be right.
||| `Roles` is only used when the error came from a site whose argument order is
||| known; otherwise the renderer says "the two types" and claims no roles.
public export
data Sides
  = Roles String String          -- given, expected
  | Unordered String String      -- two types, roles unknown

||| A suggested next step. `Confident` suggestions are printed as "try";
||| `Possible` ones as "maybe". Neither is applied automatically.
public export
data Confidence = Confident | Possible

public export
record Suggestion where
  constructor MkSuggestion
  confidence : Confidence
  text       : String

public export
record Diagnostic where
  constructor MkDiagnostic
  code        : String              -- stable ID, e.g. "IDR-T0001"
  title       : String              -- short class name, e.g. "type mismatch"
  span        : Maybe Span
  headline    : String              -- one line: what went wrong, here
  why         : String              -- one sentence, plain words
  sides       : Maybe Sides         -- the two whole types, if any
  focus       : Maybe Sides         -- the innermost parts that differ, if narrower
  suggestions : List Suggestion
  explain     : String              -- where the long explanation lives
  original    : String              -- the stock compiler text, kept verbatim

------------------------------------------------------------------------------
-- Text renderer

padTo : Nat -> String -> String
padTo n s = s ++ replicate (minus n (length s)) ' '

renderSides : String -> Sides -> List String
renderSides indent (Roles g e)
    = [ indent ++ "expected: " ++ e
      , indent ++ "   given: " ++ g ]
renderSides indent (Unordered a b)
    = [ indent ++ "one side:   " ++ a
      , indent ++ "other side: " ++ b ]

renderSpan : Span -> String
renderSpan s = s.file ++ ":" ++ show s.line ++ ":" ++ show s.col

renderSuggestion : Suggestion -> String
renderSuggestion (MkSuggestion Confident t) = "  try:   " ++ t
renderSuggestion (MkSuggestion Possible t)  = "  maybe: " ++ t

||| The source line a span starts on, with a caret line under the span (or to
||| the end of the line when the span runs on). Empty if the line is not there.
snippet : List String -> Span -> List String
snippet src s
    = case drop (cast (s.line - 1)) src of
           (l :: _) =>
             let num = show s.line
                 gutter = replicate (length num) ' '
                 width = if s.endLine == s.line then max 1 (s.endCol - s.col) else max 1 (cast (length l) - s.col + 1)
             in [ "   " ++ gutter ++ " |"
                , "   " ++ num ++ " | " ++ l
                , "   " ++ gutter ++ " | " ++ replicate (cast (s.col - 1)) ' ' ++ replicate (cast width) '^' ]
           [] => []

||| The human renderer. Layout, in order: code and title; location; the source
||| line with the span underlined; what went wrong; the two types aligned; the
||| part that differs; why; suggestions; link. `src` is the file's lines, if read.
export
renderText : (src : List String) -> Diagnostic -> String
renderText src d
    = unlines $
        [ "error[" ++ d.code ++ "]: " ++ d.title ]
     ++ maybe [] (\s => ("  --> " ++ renderSpan s) :: snippet src s) d.span
     ++ [ "", "  " ++ d.headline ]
     ++ maybe [] (\s => "" :: renderSides "    " s) d.sides
     ++ maybe [] (\s => "" :: "  They first differ here:" :: renderSides "    " s) d.focus
     ++ [ "", "  why: " ++ d.why ]
     ++ (case d.suggestions of
              [] => []
              ss => "" :: map renderSuggestion ss)
     ++ [ "", "  explain: " ++ d.explain ]

------------------------------------------------------------------------------
-- JSON renderer (I-JSON, keys in sorted order, no insignificant whitespace)

hexDigit : Int -> Char
hexDigit n = if n < 10 then chr (n + ord '0') else chr (n - 10 + ord 'a')

escapeChar : Char -> String
escapeChar '"'  = "\\\""
escapeChar '\\' = "\\\\"
escapeChar '\n' = "\\n"
escapeChar '\r' = "\\r"
escapeChar '\t' = "\\t"
escapeChar c
    = if ord c < 0x20
         then "\\u00" ++ pack [hexDigit (ord c `div` 16), hexDigit (ord c `mod` 16)]
         else singleton c

export
jstr : String -> String
jstr s = "\"" ++ concatMap escapeChar (unpack s) ++ "\""

jobj : List (String, String) -> String
jobj kvs = "{" ++ joinBy "," (map (\(k, v) => jstr k ++ ":" ++ v) (sortBy (\a, b => compare (fst a) (fst b)) kvs)) ++ "}"

jarr : List String -> String
jarr xs = "[" ++ joinBy "," xs ++ "]"

jnull : Maybe String -> String
jnull = fromMaybe "null"

jspan : Span -> String
jspan s = jobj [ ("file", jstr s.file), ("line", show s.line), ("col", show s.col)
               , ("endLine", show s.endLine), ("endCol", show s.endCol) ]

jsides : Sides -> String
jsides (Roles g e) = jobj [("roles", "true"), ("given", jstr g), ("expected", jstr e)]
jsides (Unordered a b) = jobj [("roles", "false"), ("a", jstr a), ("b", jstr b)]

jsugg : Suggestion -> String
jsugg (MkSuggestion c t)
    = jobj [ ("confidence", jstr (case c of Confident => "confident"; Possible => "possible"))
           , ("text", jstr t) ]

||| The machine renderer: one JSON object per diagnostic, one per line.
export
renderJSON : Diagnostic -> String
renderJSON d
    = jobj [ ("code", jstr d.code), ("title", jstr d.title)
           , ("span", jnull (map jspan d.span))
           , ("headline", jstr d.headline), ("why", jstr d.why)
           , ("sides", jnull (map jsides d.sides))
           , ("focus", jnull (map jsides d.focus))
           , ("suggestions", jarr (map jsugg d.suggestions))
           , ("explain", jstr d.explain)
           , ("original", jstr d.original) ]
