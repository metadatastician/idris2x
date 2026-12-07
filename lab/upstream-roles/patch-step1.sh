#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell
# Step 1 of the scratch-patch experiment (docs/upstream/unify-roles.adoc):
# add a UnifyRoles tag to CantConvert and WhenUnifying, RolesUnknown at every
# construction site. Expected: no change to any test output.
# usage: patch-step1.sh IDRIS2_SRC_DIR
set -euo pipefail
cd "$1/src"
pe() { perl -0pi -e "$1" "$2"; grep -q "$3" "$2" || { echo "patch-step1: edit did not apply in $2 ($3)" >&2; exit 1; }; }

# Core/Core.idr: the type, the two fields, Show, getErrorLoc, killErrorLoc.
pe 's/-- All possible errors, carrying a location\n/||| Which of the two terms in a unification error the program supplied.\n||| GivenFirst: the first term is the type the program gave, the second the\n||| type the context expected. RolesUnknown: the site that threw the error did\n||| not know, and nothing may claim a role.\npublic export\ndata UnifyRoles = GivenFirst | ExpectedFirst | RolesUnknown\n\n-- All possible errors, carrying a location\n/' Core/Core.idr 'data UnifyRoles'
pe 's/(CantConvert : \{vars : _\} ->\n\s+FC -> Context -> Env Term vars -> Term vars -> Term vars) -> Error/$1 -> UnifyRoles -> Error/' Core/Core.idr 'Term vars -> UnifyRoles -> Error'
pe 's/(WhenUnifying : \{vars : _\} ->\n\s+FC -> Context -> Env Term vars -> Term vars -> Term vars -> Error) -> Error/$1 -> UnifyRoles -> Error/' Core/Core.idr 'Error -> UnifyRoles -> Error'
pe 's/show \(CantConvert fc _ env x y\)/show (CantConvert fc _ env x y _)/' Core/Core.idr 'CantConvert fc _ env x y _'
pe 's/show \(WhenUnifying fc _ _ x y err\)/show (WhenUnifying fc _ _ x y err _)/' Core/Core.idr 'WhenUnifying fc _ _ x y err _'
pe 's/getErrorLoc \(CantConvert loc _ _ _ _\)/getErrorLoc (CantConvert loc _ _ _ _ _)/' Core/Core.idr 'CantConvert loc _ _ _ _ _'
pe 's/getErrorLoc \(WhenUnifying loc _ _ _ _ _\)/getErrorLoc (WhenUnifying loc _ _ _ _ _ _)/' Core/Core.idr 'WhenUnifying loc _ _ _ _ _ _'
pe 's/killErrorLoc \(CantConvert fc x y z w\) = CantConvert emptyFC x y z w/killErrorLoc (CantConvert fc x y z w r) = CantConvert emptyFC x y z w r/' Core/Core.idr 'CantConvert emptyFC x y z w r'
pe 's/killErrorLoc \(WhenUnifying fc x y z w err\) = WhenUnifying emptyFC x y z w \(killErrorLoc err\)/killErrorLoc (WhenUnifying fc x y z w err r) = WhenUnifying emptyFC x y z w (killErrorLoc err) r/' Core/Core.idr 'killErrorLoc err) r'

# Core/Context.idr: HasNames Error (full and resolved).
for f in full resolved; do
  pe "s/  $f _ \(CantConvert fc gam rho s t\)\n    = CantConvert fc gam <\\\$> $f gam rho <\*> $f gam s <\*> $f gam t\n/  $f _ (CantConvert fc gam rho s t r)\n    = CantConvert fc gam <\\\$> $f gam rho <*> $f gam s <*> $f gam t <*> pure r\n/" Core/Context.idr "$f _ (CantConvert fc gam rho s t r)"
  pe "s/  $f _ \(WhenUnifying fc gam rho s t err\)\n    = WhenUnifying fc gam <\\\$> $f gam rho <\*> $f gam s <\*> $f gam t <\*> $f gam err\n/  $f _ (WhenUnifying fc gam rho s t err r)\n    = WhenUnifying fc gam <\\\$> $f gam rho <*> $f gam s <*> $f gam t <*> $f gam err <*> pure r\n/" Core/Context.idr "$f _ (WhenUnifying fc gam rho s t err r)"
done

# Construction sites: RolesUnknown everywhere in step 1.
pe 's/(throw \(CantConvert loc \(gamma defs\)\n\s+env !\(quote empty env x\)\n\s+!\(quote empty env y\))\)/$1 RolesUnknown)/' Core/Unify.idr 'quote empty env y) RolesUnknown)'
pe 's/(throw \(WhenUnifying loc \(gamma defs\) env !\(quote empty env x\) !\(quote empty env y\) err)\)/$1 RolesUnknown)/' Core/Unify.idr 'err RolesUnknown))'
pe 's/(throw \(WhenUnifying fc \(gamma defs\) env xtm ytm err)\)/$1 RolesUnknown)/' TTImp/Elab/Check.idr 'xtm ytm err RolesUnknown'
pe 's/(throw \(CantConvert fc \(gamma defs\) Env\.empty \(type ndef\) fullty)\)/$1 RolesUnknown)/' TTImp/ProcessData.idr 'fullty RolesUnknown'
pe 's/(throw \(CantConvert \(getFC impTy\) \(gamma defs\) Env\.empty fullty \(type gdef\))\)/$1 RolesUnknown)/' Idris/Elab/Implementation.idr 'type gdef) RolesUnknown'
pe 's/(throw \(CantConvert fc \(gamma defs\) env ty\x27 aty\x27)\)/$1 RolesUnknown)/' Core/LinearCheck.idr "aty' RolesUnknown"
pe 's/(\(Bind fc bn \(Pi fc\x27 c info\x27 pty\) psc\))\)/$1 RolesUnknown)/' TTImp/Elab/Binders.idr 'psc) RolesUnknown'

# Pattern sites: one more wildcard.
for f in Core/Unify.idr TTImp/Elab/Rewrite.idr TTImp/Elab/Delayed.idr TTImp/Elab/Record.idr TTImp/ProcessDef.idr; do
  pe 's/\(WhenUnifying _ _ _ _ _ err\)/(WhenUnifying _ _ _ _ _ err _)/g' "$f" 'WhenUnifying _ _ _ _ _ err _'
done
pe 's/(\n\s+)WhenUnifying _ gam env l r err\n/$1WhenUnifying _ gam env l r err _\n/' TTImp/Interactive/CaseSplit.idr 'WhenUnifying _ gam env l r err _'
pe 's/\(CantConvert _ gam env l r\)/(CantConvert _ gam env l r _)/' TTImp/Elab/Delayed.idr 'CantConvert _ gam env l r _'
pe 's/\(CantConvert fc gam env l r\)/(CantConvert fc gam env l r _)/g' TTImp/ProcessDef.idr 'CantConvert fc gam env l r _'

# Idris/Error.idr: Eq and the printer (unchanged output in step 1).
pe 's/CantConvert fc1 gam1 rho1 s1 t1 == CantConvert fc2 gam2 rho2 s2 t2/CantConvert fc1 gam1 rho1 s1 t1 _ == CantConvert fc2 gam2 rho2 s2 t2 _/' Idris/Error.idr 's1 t1 _ =='
pe 's/WhenUnifying fc1 gam1 rho1 s1 t1 err1 == WhenUnifying fc2 gam2 rho2 s2 t2 err2/WhenUnifying fc1 gam1 rho1 s1 t1 err1 _ == WhenUnifying fc2 gam2 rho2 s2 t2 err2 _/' Idris/Error.idr 'err1 _ =='
pe 's/perrorRaw \(CantConvert fc gam env l r\)/perrorRaw (CantConvert fc gam env l r _)/' Idris/Error.idr 'perrorRaw (CantConvert fc gam env l r _)'
pe 's/perrorRaw \(WhenUnifying _ gam env x y err\)/perrorRaw (WhenUnifying _ gam env x y err _)/' Idris/Error.idr 'perrorRaw (WhenUnifying _ gam env x y err _)'
echo "patch-step1: applied"
