#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell
# Step 2 of the scratch-patch experiment (applied on top of step 1):
#  * checkExp calls the unifier with (got, expected), so the WhenUnifying it
#    throws is tagged GivenFirst. No other site is tagged: their roles are not
#    known, and they stay RolesUnknown.
#  * the printer labels the two types only when the tag is known; with
#    RolesUnknown it prints exactly as before.
# Inner CantConvert errors stay RolesUnknown in this step, so convertErrorS
# has no tag to flip yet; the outer pair is the one the printer labels.
# usage: patch-step2.sh IDRIS2_SRC_DIR
set -euo pipefail
cd "$1/src"
pe() { perl -0pi -e "$1" "$2"; grep -q "$3" "$2" || { echo "patch-step2: edit did not apply in $2 ($3)" >&2; exit 1; }; }

pe 's/(checkExp rig elabinfo env fc tm got \(Just exp\)\n    = do vs <- )convertWithLazy True fc elabinfo env got exp\n/$1catch (convertWithLazy True fc elabinfo env got exp)\n                     (\\err => throw (givenFirst err))\n/' TTImp/Elab/Check.idr 'throw (givenFirst err)'
pe 's/(-- Check whether the type we got for the given type matches the expected\n)/||| checkExp passes (got, expected) to the unifier, so the outer pair of the\n||| WhenUnifying that convertWithLazy throws is (given, expected).\ngivenFirst : Error -> Error\ngivenFirst (WhenUnifying fc gam env x y err _) = WhenUnifying fc gam env x y err GivenFirst\ngivenFirst err = err\n\n$1/' TTImp/Elab/Check.idr 'givenFirst : Error -> Error'

pe 's/perrorRaw \(WhenUnifying _ gam env x y err _\)\n    = do defs <- get Ctxt\n         setCtxt gam\n/perrorRaw (WhenUnifying _ gam env x y err GivenFirst)\n    = do defs <- get Ctxt\n         setCtxt gam\n         let res = errorDesc (reflow "Expected type:" <+> line\n                   <+> "    " <+> code !(pshow env y) <+> line <+> reflow "Given type:" <+> line\n                   <+> "    " <+> code !(pshow env x)) <+> line <+> !(perrorRaw err)\n         put Ctxt defs\n         pure res\nperrorRaw (WhenUnifying _ gam env x y err ExpectedFirst)\n    = do defs <- get Ctxt\n         setCtxt gam\n         let res = errorDesc (reflow "Expected type:" <+> line\n                   <+> "    " <+> code !(pshow env x) <+> line <+> reflow "Given type:" <+> line\n                   <+> "    " <+> code !(pshow env y)) <+> line <+> !(perrorRaw err)\n         put Ctxt defs\n         pure res\nperrorRaw (WhenUnifying _ gam env x y err RolesUnknown)\n    = do defs <- get Ctxt\n         setCtxt gam\n/' Idris/Error.idr 'err GivenFirst)'
echo "patch-step2: applied"
