#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
# chaos-manifest-check.sh — compare the check IDs one chaos.sh run recorded with the committed manifest.
# usage: chaos-manifest-check.sh MANIFEST IDS_TSV
#   MANIFEST  scripts/proto/chaos-manifest.txt: one ID per line, or "ID XFAIL" for an expected failure; "#" comments.
#   IDS_TSV   what the run recorded ($CHAOS_IDS of chaos.sh): "ID<TAB>PASS|FAIL" per check, in run order.
# Prints one line per problem on stdout and exits 1 if there is any; exits 0 and prints nothing but a summary line when
# the run matches. Problems:
#   MISSING     the manifest lists the ID and the run did not record it (a drill was deleted, renamed or skipped)
#   UNEXPECTED  the run recorded an ID the manifest does not list (a drill was added without announcing it)
#   DUPLICATE   the run recorded the same ID twice (two checks share a name, so one could hide the other)
#   XPASS       the manifest says XFAIL and the check passed (the documented bug is gone: a person moves it to the
#               passing set)
#   FAILED      a check that is not XFAIL failed
#   BADLINE     a line in either file is not of the expected shape
# An XFAIL check that fails is fine and is counted in the summary.
set -uo pipefail
[ "$#" = 2 ] || { echo "usage: chaos-manifest-check.sh MANIFEST IDS_TSV" >&2; exit 2; }
man=$1; ids=$2
[ -s "$man" ] || { echo "BADLINE manifest is missing or empty: $man"; exit 1; }
[ -s "$ids" ] || { echo "BADLINE the run recorded no check IDs: $ids"; exit 1; }
awk -F'\t' -v OFS='\t' '
  FNR == NR {                                  # the manifest
    sub(/#.*/, ""); gsub(/^[ \t]+|[ \t]+$/, ""); if ($0 == "") next
    n = split($0, w, /[ \t]+/)
    if (n > 2 || (n == 2 && w[2] != "XFAIL") || w[1] !~ /^T[0-9a-z]+\/[a-z0-9-]+$/) { print "BADLINE manifest: " $0; bad = 1; next }
    if (w[1] in want) { print "DUPLICATE manifest lists " w[1] " twice"; bad = 1; next }
    want[w[1]] = (n == 2) ? "XFAIL" : "PASS"; order[++m] = w[1]; next
  }
  {                                            # what the run recorded
    if (NF != 2 || ($2 != "PASS" && $2 != "FAIL") || $1 !~ /^T[0-9a-z]+\/[a-z0-9-]+$/) { print "BADLINE run: " $0; bad = 1; next }
    if ($1 in got) { print "DUPLICATE " $1; bad = 1; next }
    got[$1] = $2
    if (!($1 in want)) { print "UNEXPECTED " $1 " (" $2 ")"; bad = 1; next }
    if (want[$1] == "PASS" && $2 == "FAIL") { print "FAILED " $1; bad = 1 }
    else if (want[$1] == "XFAIL" && $2 == "PASS") { print "XPASS " $1 " (expected to fail, passed)"; bad = 1 }
    else if (want[$1] == "XFAIL") xf++
  }
  END {
    for (i = 1; i <= m; i++) if (!(order[i] in got)) { print "MISSING " order[i]; bad = 1 }
    if (!bad) printf "ok: %d checks match the manifest (%d expected failures)\n", m, xf
    exit bad
  }' "$man" "$ids"
