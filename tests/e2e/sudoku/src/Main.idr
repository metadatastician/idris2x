-- SPDX-License-Identifier: MPL-2.0
module Main

import Data.List
import Data.Maybe
import System
import System.File

-- A cell index counts across each row, from 0 to 15.
Board : Type
Board = List (Int, Char)

digits : List Char
digits = ['1', '2', '3', '4']

box : Int -> Int
box i = 2 * (i `div` 8) + (i `mod` 4) `div` 2

peers : Int -> Int -> Bool
peers i j = i `div` 4 == j `div` 4 ||
            i `mod` 4 == j `mod` 4 ||
            box i == box j

fits : Board -> Int -> Char -> Bool
fits board i d = not (any (\(j, other) => d == other && peers i j) board)

-- Validate clues before filling any blanks. Even a full grid can conflict.
consistent : Board -> Bool
consistent [] = True
consistent ((i, d) :: rest) = fits rest i d && consistent rest

data Solutions = None | Unique Board | Multiple

-- Once two different branches succeed, the puzzle is ambiguous. The lazy
-- argument lets the search skip unexplored branches after that point.
combine : Solutions -> Lazy Solutions -> Solutions
combine None more = more
combine Multiple _ = Multiple
combine (Unique board) more =
  case force more of
    None => Unique board
    _ => Multiple

solve : Board -> List Int -> Solutions
solve board [] = Unique board
solve board (i :: blanks) = tryDigits digits
  where
    tryDigits : List Char -> Solutions
    tryDigits [] = None
    tryDigits (d :: ds) =
      if fits board i d
         then combine (solve ((i, d) :: board) blanks) (tryDigits ds)
         else tryDigits ds

blankIndex : (Int, Char) -> Maybe Int
blankIndex (i, d) = if d == '.' then Just i else Nothing

classify : List Char -> String
classify cells =
  if length cells /= 16 || any (\c => c /= '.' && not (elem c digits)) cells
     then "INVALID"
     else
       let indexed : Board = zip [0..15] cells
           clues = filter (\(_, d) => d /= '.') indexed
           blanks : List Int = mapMaybe blankIndex indexed
        in if not (consistent clues)
              then "NONE"
              else case solve clues blanks of
                     None => "NONE"
                     Multiple => "MULTIPLE"
                     Unique board =>
                       "UNIQUE " ++ pack (map (\i => fromMaybe '.' (lookup i board)) [0..15])

-- Read characters so a NUL byte is invalid input rather than an apparent EOF.
-- The accumulator is reversed, making a CRLF terminator easy to recognise.
readPuzzles : List Char -> IO ()
readPuzzles rev = do
  Right c <- fGetChar stdin
    | Left err => die ("stdin: " ++ show err)
  if !(fEOF stdin)
     then unless (null rev) (putStrLn (classify (reverse rev)))
     else if c == '\n'
             then do let cells = case rev of
                                   '\r' :: rest => rest
                                   _ => rev
                     putStrLn (classify (reverse cells))
                     readPuzzles []
             else readPuzzles (c :: rev)

main : IO ()
main = readPuzzles []
