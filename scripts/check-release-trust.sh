#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0 AND CC-BY-SA-4.0
# MPL-2.0 (code) and CC-BY-SA-4.0 (prose)
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
# check-release-trust.sh — how a release is trusted (ADR 0019), checked before anything is built. Prints the mode.
# usage: check-release-trust.sh [DIR]   (default: src/definitions)
#   attested   DIR/release-trust says so, and DIR/release-channel is empty: the release holds a ready-made idris2x.lock,
#              trusted through GitHub's build attestations, and its launchers have no built-in channel.
#   signed     DIR/release-channel must pass check-release-channel.sh: the owner signs v1.json offline (ADR 0008).
# The mode is written down, never guessed from an empty channel file: a key that went missing must stop a signed release,
# not turn it into an attested one. Exit: 0 and the mode on stdout; 1 refused.
set -euo pipefail
export LC_ALL=C
here=$(cd "$(dirname "$0")" && pwd)
D=${1:-$here/../src/definitions}
die() { printf 'check-release-trust: REFUSED: %s\n' "$*" >&2; exit 1; }
[ -f "$D/release-trust" ] || die "$D/release-trust is not a file"
[ -f "$D/release-channel" ] || die "$D/release-channel is not a file"
case "$(cat "$D/release-trust")" in
  attested) [ ! -s "$D/release-channel" ] || die "release-trust says attested, but release-channel names a channel; the release would not publish it" ;;
  signed) bash "$here/check-release-channel.sh" "$D/release-channel" >&2 || die "release-trust says signed, and the built-in channel is not fit for a release" ;;
  *) die "$D/release-trust must hold one word, attested or signed" ;;
esac
cat "$D/release-trust"
