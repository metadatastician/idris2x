#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""Build a fresh package with a locked capsule and compare the executable with all legal 4x4 grids."""
import itertools
import os
import random
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

DIGITS = "1234"
FIXTURE = Path(__file__).resolve().parent


def complete_grids():
    # Enumerate 2-row bands using the box rule, then pair bands using the column rule.
    rows = ["".join(row) for row in itertools.permutations(DIGITS)]
    bands = [a + b for a in rows for b in rows if set(a[:2]).isdisjoint(b[:2])]
    grids = [a + b for a in bands for b in bands if
             all(len(set((a[i], a[i+4], b[i], b[i+4]))) == 4 for i in range(4))]
    if len(set(grids)) != 288 or len(grids) != 288:
        raise ValueError("4x4 reference enumeration must contain 288 distinct solutions")
    return grids


def expected(board, grids):
    if len(board) != 16 or any(c not in DIGITS + "." for c in board):
        return "INVALID"
    matching = [g for g in grids if all(c == "." or c == d for c, d in zip(board, g))]
    if len(matching) == 1:
        return "UNIQUE " + matching[0]
    return "MULTIPLE" if matching else "NONE"


def corpus(grids):
    # Serialized cases exercise the public stdin protocol in the same process.
    cases = list(grids) + ["." * 16, "11" + "." * 14, "1234234134124123",
                           "12.4..3.........", "", "." * 15, "." * 17, "0" * 16,
                           " " + "." * 15, "." * 15 + "x", grids[0] + "\x00x"]
    rng = random.Random(84017)
    for n in range(1, 16):
        for _ in range(8):
            g = rng.choice(grids)
            clues = set(rng.sample(range(16), n))
            cases.append("".join(c if i in clues else "." for i, c in enumerate(g)))
    return list(dict.fromkeys(cases))


def main():
    if len(sys.argv) != 2:
        raise SystemExit("usage: python3 check.py PATH_TO_IDRIS2X (with an installed project lock)")
    launcher = Path(shutil.which(sys.argv[1]) or sys.argv[1]).resolve(strict=True)
    lock = Path(os.environ.get("IDRIS2X_LOCK", "idris2x.lock")).resolve(strict=True)
    env = dict(os.environ, IDRIS2X_LOCK=str(lock), IDRIS2X_OFFLINE="1")
    if env.get("IDRIS2X_CACHE"):
        env["IDRIS2X_CACHE"] = str(Path(env["IDRIS2X_CACHE"]).resolve())
    grids = complete_grids()
    cases = corpus(grids)
    answers = [expected(case, grids) for case in cases]
    # Require an unsatisfiable partial board without any directly conflicting clues.
    if expected("12.4..3.........", grids) != "NONE":
        raise ValueError("unsatisfiable control unexpectedly admits a completion")
    # Some producers use CRLF or omit the last newline when piping a batch.
    data = "".join(board + ("\r\n" if i % 2 else "\n")
                   for i, board in enumerate(cases[:-1])) + cases[-1]
    with tempfile.TemporaryDirectory(prefix="idris2x-sudoku-") as temp:
        work = Path(temp)
        shutil.copytree(FIXTURE / "src", work / "src")
        shutil.copy(FIXTURE / "sudoku.ipkg", work)
        subprocess.run([launcher, "exec", "--locked", "--", "idris2", "--build", "sudoku.ipkg"],
                       env=env, cwd=work, check=True, timeout=90)
        result = subprocess.run([work / "build/exec/sudoku"], input=data.encode(), capture_output=True,
                                env=env, cwd=work, check=True, timeout=90)
        if result.stderr:
            raise ValueError(f"solver wrote stderr: {result.stderr!r}")
        lines = result.stdout.decode().splitlines()
        if len(lines) != len(cases) or not result.stdout.endswith(b"\n"):
            raise ValueError(f"expected {len(cases)} complete answers, got {len(lines)}")
        for board, got, want in zip(cases, lines, answers):
            if got != want:
                raise ValueError(f"puzzle {board!r}: expected {want!r}, got {got!r}")
    print(f"Sudoku: {len(cases)} checked, including all {len(grids)} completed grids")
    for tag in ("UNIQUE", "MULTIPLE", "NONE", "INVALID"):
        print(tag, sum(a.split()[0] == tag for a in answers))


if __name__ == "__main__":
    main()
