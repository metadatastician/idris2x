#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0 AND CC-BY-SA-4.0
# MPL-2.0 (code) and CC-BY-SA-4.0 (prose)
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
#
# check-release-channel.sh — a release builds a channel into its launchers (docs/RELEASING.adoc).
#
# usage: scripts/check-release-channel.sh [FILE]   (default: src/definitions/release-channel)
#
# The launcher builds FILE in (src/pin.rs): one line, the release channel's manifest address, one space, the channel's
# signify Ed25519 public key. An empty FILE builds a launcher with no built-in channel, which is right for a development
# build and wrong for a release. The release workflow runs this before it builds anything, and sign-channel.sh runs it
# on the file at the tag before it signs. Exit: 0 the file is fit for a release; 1 refused.
set -euo pipefail
export LC_ALL=C
F=${1:-$(cd "$(dirname "$0")/.." && pwd)/src/definitions/release-channel}
URL='https://github.com/metadatastician/idris2x/releases/latest/download/v1.json'
die() { printf 'check-release-channel: REFUSED: %s\n' "$*" >&2; exit 1; }

[ -f "$F" ] || die "$F is not a file"
[ -s "$F" ] || die "$F is empty, so the launchers would have no built-in channel; put the channel address and the root public key in it"
[ "$(awk 'END { print NR }' "$F")" -eq 1 ] || die "$F must hold one line"
# A signify Ed25519 public key is 42 bytes in base64: "Ed", the 8-byte key number, the 32-byte key. That is 56
# characters, and the first two are always RW.
line=$(cat "$F")
url=${line%% *} key=${line#* }
{ [ "$url" = "$URL" ] && printf '%s\n' "$key" | grep -Eqx 'RW[A-Za-z0-9+/]{54}'; } \
  || die "$F must read '$URL', one space, then a signify public key (the second line of the .pub file)"
printf 'check-release-channel: %s names %s and a signify public key\n' "$F" "$URL"
