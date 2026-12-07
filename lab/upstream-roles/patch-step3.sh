#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell
# Step 3 of the scratch-patch experiment (applied on top of step 2): tag the
# INNER errors too.
#
# Why a relative tag works: inside the unifier, every path that reverses the
# pair sets the `swap` flag, and convertErrorS and postponeS reverse it back
# before throwing or postponing. So every CantConvert the unifier throws
# already holds its two terms in the order of the OUTERMOST unify call. Only
# that call's owner knows the roles, so the unifier tags its errors
# `CallOrder` ("first term on the side of the call's first argument"), and
# checkExp, which calls with (got, expected), resolves CallOrder to GivenFirst.
#
# Hazard handled: inside checkExp's call, solveConstraints retries OTHER
# postponed constraints. Their errors belong to different calls and arrive
# wrapped in the retry's own WhenUnifying, which stays RolesUnknown.
# Resolution stops there, so a foreign error never inherits these roles.
#
# The printer treats CallOrder like RolesUnknown: stock text, no labels.
# usage: patch-step3.sh IDRIS2_SRC_DIR
set -euo pipefail
cd "$1/src"
pe() { perl -0pi -e "$1" "$2"; grep -q "$3" "$2" || { echo "patch-step3: edit did not apply in $2 ($3)" >&2; exit 1; }; }

pe 's/(\|\|\| not know, and nothing may claim a role\.\n)public export\ndata UnifyRoles = GivenFirst \| ExpectedFirst \| RolesUnknown\n/$1||| CallOrder: the first term is on the side of the first argument of the\n||| outermost unify call. The unifier cannot know that call\x27s roles; the\n||| call\x27s owner resolves this to GivenFirst or ExpectedFirst, or leaves it.\npublic export\ndata UnifyRoles = GivenFirst | ExpectedFirst | RolesUnknown | CallOrder\n/' Core/Core.idr 'RolesUnknown | CallOrder'

# The unifier: convertError is the one place CantConvert is thrown, and every
# caller passes the pair in call order (convertErrorS reverses it back first).
pe 's/(env !\(quote empty env x\)\n\s+!\(quote empty env y\)) RolesUnknown\)/$1 CallOrder)/' Core/Unify.idr 'quote empty env y) CallOrder)'

# checkExp: resolve CallOrder to GivenFirst, through CantConvert and through any
# WhenUnifying that is itself CallOrder; stop at anything else (the retry
# wrapper is RolesUnknown).
pe 's/givenFirst \(WhenUnifying fc gam env x y err _\) = WhenUnifying fc gam env x y err GivenFirst\n/givenFirst (WhenUnifying fc gam env x y err _) = WhenUnifying fc gam env x y (resolveCall err) GivenFirst\n  where\n    resolveCall : Error -> Error\n    resolveCall (Fatal e) = Fatal (resolveCall e)\n    resolveCall (CantConvert fc gam env l r CallOrder) = CantConvert fc gam env l r GivenFirst\n    resolveCall (WhenUnifying fc gam env l r e CallOrder) = WhenUnifying fc gam env l r (resolveCall e) GivenFirst\n    resolveCall e = e\n/' TTImp/Elab/Check.idr 'resolveCall (CantConvert'

# The printer: label an inner mismatch whose roles are known. One unbreakable
# line, so long types do not reflow differently from the stock text.
pe 's/perrorRaw \(CantConvert fc gam env l r _\)\n/perrorRaw (CantConvert fc gam env l r GivenFirst)\n    = do defs <- get Ctxt\n         setCtxt gam\n         let res = errorDesc (hsep [ pretty0 "Mismatch: expected"\n                  , code !(pshow env r) <+> pretty0 ","\n                  , pretty0 "given"\n                  , code !(pshow env l) <+> dot\n                  ]) <+> line <+> !(ploc fc)\n         put Ctxt defs\n         pure res\nperrorRaw (CantConvert fc gam env l r ExpectedFirst)\n    = do defs <- get Ctxt\n         setCtxt gam\n         let res = errorDesc (hsep [ pretty0 "Mismatch: expected"\n                  , code !(pshow env l) <+> pretty0 ","\n                  , pretty0 "given"\n                  , code !(pshow env r) <+> dot\n                  ]) <+> line <+> !(ploc fc)\n         put Ctxt defs\n         pure res\nperrorRaw (CantConvert fc gam env l r _)\n/' Idris/Error.idr 'CantConvert fc gam env l r ExpectedFirst'
# The step 2 WhenUnifying fallback named RolesUnknown; CallOrder must print stock too.
pe 's/perrorRaw \(WhenUnifying _ gam env x y err RolesUnknown\)/perrorRaw (WhenUnifying _ gam env x y err _)/' Idris/Error.idr 'WhenUnifying _ gam env x y err _)'
echo "patch-step3: applied"
