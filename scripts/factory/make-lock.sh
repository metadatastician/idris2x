#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0 AND CC-BY-SA-4.0
# MPL-2.0 (code) and CC-BY-SA-4.0 (prose)
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
# make-lock.sh — turn an unsigned channel manifest from make-channel.sh into the idris2x.lock of an attested release (ADR 0019).
# usage: make-lock.sh --manifest v1.json --lock-url URL --out FILE
# The lock is what `idris2x pin` would write from the same manifest, byte for byte, except for its `channel` object. There
# `url` is the lock's own address and `key` is the word github-attestation, because no key signed it. A later `pin` from a
# signed channel sees another address and starts from that channel's versions. tests/attested_release_test.sh compares the
# two. This script trusts its input: make-channel.sh has checked it. Exit: 0 written; 1 refused; 2 usage. Needs jq.
set -euo pipefail
export LC_ALL=C
die() { echo "make-lock: REFUSED: $*" >&2; exit 1; }
usage() { echo "make-lock: usage: make-lock.sh --manifest v1.json --lock-url URL --out FILE" >&2; exit 2; }
M='' U='' OUT=''
while [ $# -gt 0 ]; do
  [ $# -ge 2 ] || usage
  case "$1" in --manifest) M=$2;; --lock-url) U=$2;; --out) OUT=$2;; *) usage;; esac; shift 2
done
if [ -z "$M" ] || [ -z "$U" ] || [ -z "$OUT" ]; then usage; fi
[ -f "$M" ] || die "not a file: $M"
case "$U" in https://*/idris2x.lock) ;; *) die "lock URL '$U' is not an https address ending in /idris2x.lock" ;; esac
jq -e '.schema == 1 and (.bundles | length) == 1' "$M" >/dev/null || die "$M is not a schema 1 manifest with exactly one Idris 2 version"
# -S and -c give JCS here: every key is ASCII, and every number is a whole number.
jq -cS --arg url "$U" '(.bundles | keys[0]) as $k | {
    schema: 1,
    toolchain: { idris2: ($k | ltrimstr("idris2@")), chez: .compat[$k].chez },
    channel: { version: .channel_version, url: $url, key: "github-attestation" },
    capsules: (.bundles[$k] | map_values({ sha256, size, urls, min_glibc })) }' "$M" > "$OUT.tmp" || { rm -f "$OUT.tmp"; die "cannot read $M"; }
mv "$OUT.tmp" "$OUT"
echo "make-lock: wrote $OUT for: $(jq -r '.capsules | keys | join(", ")' "$OUT")"
