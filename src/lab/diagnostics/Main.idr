-- SPDX-License-Identifier: MPL-2.0
-- SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell
||| idris2-diag: type-check one source file with the unmodified Idris 2
||| compiler (as a library) and print its errors as structured diagnostics.
|||
||| usage: idris2-diag [--json] FILE.idr
||| Exit status: 0 the file checks; 1 it has errors; 2 usage error.
module Main

import Core.Context
import Core.Core
import Core.Directory
import Core.Metadata
import Core.Options
import Core.UnifyState
import Idris.Env
import Idris.Pretty
import Idris.ProcessIdr
import Idris.REPL.Opts
import Idris.SetOptions
import Idris.Syntax
import Idris.Version

import Data.String
import System

import Diagnostic
import FromError

%default covering

data Mode = Text | JSON

setup : {auto c : Ref Ctxt Defs} -> Core ()
setup
    = do pfx <- coreLift $ getEnv "IDRIS2_PREFIX"
         setPrefix (fromMaybe yprefix pfx)
         addPackageSearchPath !pkgGlobalDirectory
         addPkgDir "prelude" anyBounds
         addPkgDir "base" anyBounds

check : Mode -> String -> Core Bool
check mode file
    = do c <- newRef Ctxt !initDefs
         s <- newRef Syn initSyntax
         setCG Chez
         addPrimitives
         setWorkingDir "."
         setup
         o <- newRef ROpts (defaultOpts (Just file) (REPL ErrorLvl) [])
         -- Build the file in a scratch build directory, not beside the source.
         update Ctxt { options->dirs->build_dir := "build/idris2-diag" }
         ident <- ctxtPathToNS file
         u <- newRef UST initUState
         m <- newRef MD (initMetadata (PhysicalIdrSrc ident))
         errs <- process "" "" file ident
         ds <- traverse (toDiagnostic file) errs
         coreLift $ traverse_ (putStr . render mode) ds
         pure (null errs)
  where
    render : Mode -> Diagnostic -> String
    render Text d = renderText d
    render JSON d = renderJSON d ++ "\n"

main : IO ()
main = do
  args <- getArgs
  case drop 1 args of
       ["--json", f] => go JSON f
       [f] => go Text f
       _ => do putStrLn "usage: idris2-diag [--json] FILE.idr"
               exitWith (ExitFailure 2)
  where
    go : Mode -> String -> IO ()
    go m f = coreRun (check m f)
               (\err => do putStrLn ("idris2-diag: internal failure: " ++ show err)
                           exitWith (ExitFailure 3))
               (\ok => if ok then exitSuccess else exitWith (ExitFailure 1))
