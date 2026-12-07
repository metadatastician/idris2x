#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell
# Step 3b (applied on top of step 3): keep the stock inner line word for word
# and APPEND the roles, instead of rewriting the line.
#
# Why: step 3 rewrote "Mismatch between: A and B." as "Mismatch: expected B,
# given A.", and 3 of upstream's tests broke because `failing "..."` blocks
# match error text by substring (Idris.Error.checkError). Users' failing
# blocks would break the same way. Appending keeps every existing substring:
#   Mismatch between: A and B. Expected B, given A.
# usage: patch-step3b.sh IDRIS2_SRC_DIR
set -euo pipefail
cd "$1/src"
pe() { perl -0pi -e "$1" "$2"; grep -q "$3" "$2" || { echo "patch-step3b: edit did not apply in $2 ($3)" >&2; exit 1; }; }

# GivenFirst: l is given, r is expected.
pe 's/(perrorRaw \(CantConvert fc gam env l r GivenFirst\)\n    = do defs <- get Ctxt\n         setCtxt gam\n         let res = errorDesc \(hsep \[ )pretty0 "Mismatch: expected"\n                  , code !\(pshow env r\) <\+> pretty0 ","\n                  , pretty0 "given"\n                  , code !\(pshow env l\) <\+> dot\n/$1reflow "Mismatch between" <+> colon\n                  , code !(pshow env l)\n                  , "and"\n                  , code !(pshow env r) <+> dot\n                  , pretty0 "Expected"\n                  , code !(pshow env r) <+> pretty0 ","\n                  , pretty0 "given"\n                  , code !(pshow env l) <+> dot\n/' Idris/Error.idr 'pretty0 "Expected"'
# ExpectedFirst: l is expected, r is given.
pe 's/(perrorRaw \(CantConvert fc gam env l r ExpectedFirst\)\n    = do defs <- get Ctxt\n         setCtxt gam\n         let res = errorDesc \(hsep \[ )pretty0 "Mismatch: expected"\n                  , code !\(pshow env l\) <\+> pretty0 ","\n                  , pretty0 "given"\n                  , code !\(pshow env r\) <\+> dot\n/$1reflow "Mismatch between" <+> colon\n                  , code !(pshow env l)\n                  , "and"\n                  , code !(pshow env r) <+> dot\n                  , pretty0 "Expected"\n                  , code !(pshow env l) <+> pretty0 ","\n                  , pretty0 "given"\n                  , code !(pshow env r) <+> dot\n/' Idris/Error.idr 'pretty0 "Expected"'
grep -q 'pretty0 "Mismatch: expected"' Idris/Error.idr && { echo "patch-step3b: a rewritten line is left" >&2; exit 1; }
echo "patch-step3b: applied"
