-- SPDX-License-Identifier: MPL-2.0
module Square

import Data.List
import Data.String

ink : Char
ink = '#'

draw : Nat -> IO ()
draw size = do
  let row = pack (replicate size ink)
  traverse_ putStrLn (replicate size row)

readSize : String -> Maybe Nat
readSize text = do
  n <- parsePositive {a = Integer} text
  guard (n >= 1 && n <= 9)
  pure (cast n)

resize : IO ()
resize = do
  input <- getLine
  if trim input == ""
     then pure ()
     else do
       case readSize input of
         Just n => draw n
         Nothing => putStrLn "A size is a whole number from 1 to 9. Type 4 and press Enter."
       resize

main : IO ()
main = do
  draw 3
  putStrLn "Type a size from 1 to 9 to redraw. Press Enter on an empty line to finish."
  resize
