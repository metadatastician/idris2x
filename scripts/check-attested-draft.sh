#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0 AND CC-BY-SA-4.0
# MPL-2.0 (code) and CC-BY-SA-4.0 (prose)
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
# check-attested-draft.sh — the owner's check of an attested draft release before publishing it (ADR 0019, docs/RELEASING.adoc).
# usage: scripts/check-attested-draft.sh [--out DIR] TAG
#   --out DIR    keep the downloads here (must be absent or empty). Default: a new temp dir.
# It downloads the draft and refuses unless: the tag's source says release-trust attested; the release is still a draft; it
# holds exactly the capsules its lock names, one launcher per tier 1 target, idris2x.lock and SHA256SUMS; SHA256SUMS matches;
# the lock covers every tier 1 target with the size, digest and address of a file in the draft; and every file has a build
# attestation from this repository's own workflow, for this tag, on a GitHub-hosted runner. It never uploads, edits or
# publishes, and needs no key: it prints the one command for the owner to run.
# Needs: git, gh, jq, sha256sum or shasum. Runs on Linux and macOS (bash 3.2). Exit: 0 fit; 1 refused; 2 usage or missing tool.
set -euo pipefail
export LC_ALL=C
REPO=metadatastician/idris2x
HERE=$(cd "$(dirname "$0")" && pwd)
die() { printf 'check-attested-draft: REFUSED: %s\n' "$*" >&2; exit 1; }
usage() { printf 'check-attested-draft: %s\nusage: scripts/check-attested-draft.sh [--out DIR] TAG\n' "$*" >&2; exit 2; }
OUT='' TAG=''
while [ $# -gt 0 ]; do
  case "$1" in
    --out) [ $# -ge 2 ] || usage '--out needs a path'; OUT=$2; shift 2 ;;
    -*) usage "unknown option $1" ;;
    *) [ -z "$TAG" ] || usage 'one tag only'; TAG=$1; shift ;;
  esac
done
printf '%s\n' "$TAG" | grep -Eqx 'v[0-9]+\.[0-9]+\.[0-9]+' || usage "a release tag vN.N.N is required, got '$TAG'"
for t in git gh jq; do command -v "$t" >/dev/null 2>&1 || usage "$t is not on PATH"; done
if command -v sha256sum >/dev/null 2>&1; then sha() { sha256sum "$1" | cut -d' ' -f1; }
elif command -v shasum >/dev/null 2>&1; then sha() { shasum -a 256 "$1" | cut -d' ' -f1; }
else usage 'neither sha256sum nor shasum is on PATH'; fi

SCR=$(mktemp -d "${TMPDIR:-/tmp}/idris2x-draft.XXXXXX"); trap 'rm -rf "$SCR"' EXIT
mkdir "$SCR/defs"
for f in release-trust release-channel targets.toml; do
  git -C "$HERE/.." show "refs/tags/$TAG:src/definitions/$f" > "$SCR/defs/$f" 2>/dev/null \
    || die "cannot read src/definitions/$f at tag $TAG in this checkout (git fetch origin tag $TAG)"
done
mode=$(bash "$HERE/check-release-trust.sh" "$SCR/defs") || die "the release definitions at tag $TAG are not fit for a release"
[ "$mode" = attested ] || die "release-trust at tag $TAG is $mode; use scripts/sign-channel.sh"
tier1=$("$HERE/lib/toml2json.sh" "$SCR/defs/targets.toml" | jq -r '.target[] | select(.tier == 1) | .triple' | sort)
[ -n "$tier1" ] || die "targets.toml at tag $TAG lists no tier 1 target"

if [ -z "$OUT" ]; then OUT=$(mktemp -d "${TMPDIR:-/tmp}/idris2x-release.XXXXXX")
elif [ -e "$OUT" ] && { [ ! -d "$OUT" ] || [ -n "$(ls -A "$OUT")" ]; }; then usage "--out '$OUT' exists and is not an empty directory"
else mkdir -p "$OUT"; fi
draft=$(gh release view "$TAG" --repo "$REPO" --json isDraft --jq .isDraft) || die "cannot read release $TAG of $REPO"
[ "$draft" = true ] || die "release $TAG is not a draft (isDraft=$draft)"
gh release download "$TAG" --repo "$REPO" --dir "$OUT" --pattern '*' || die "download of the assets of $TAG failed"
cd "$OUT"
for f in idris2x.lock SHA256SUMS; do [ -f "$f" ] || die "the draft has no $f"; done

# The lock: canonical bytes, the exact fields, the tier 1 targets and no others, one address each, in this release.
base="https://github.com/$REPO/releases/download/$TAG"
jq -e . idris2x.lock >/dev/null 2>&1 || die 'idris2x.lock is not JSON'
jq -cS . idris2x.lock | cmp -s - idris2x.lock || die 'idris2x.lock is not in canonical form'
jq -e --arg b "$base" '(keys == ["capsules","channel","schema","toolchain"]) and .schema == 1
  and (.channel | keys == ["key","url","version"]) and .channel.key == "github-attestation" and .channel.url == $b + "/idris2x.lock"
  and (.channel.version | type == "number" and . == floor and . >= 1)
  and (.toolchain | keys == ["chez","idris2"] and all(.[]; type == "string" and test("^[0-9]+\\.[0-9]+\\.[0-9]+$")))
  and (.capsules | type == "object" and all(.[]; keys == ["min_glibc","sha256","size","urls"]))' idris2x.lock >/dev/null 2>&1 \
  || die 'idris2x.lock does not have the form make-lock.sh writes for this release'
[ "$(jq -r '.capsules | keys[]' idris2x.lock | sort)" = "$tier1" ] || die 'idris2x.lock does not cover exactly the tier 1 targets'
printf '%s\n' idris2x.lock SHA256SUMS > "$SCR/want"
iv=$(jq -r .toolchain.idris2 idris2x.lock); cv=$(jq -r .toolchain.chez idris2x.lock)
for t in $tier1; do
  c="idris2-$iv-$t-chez$cv.tar.gz"; l="idris2x-$TAG-$t.tar.gz"
  for f in "$c" "$l"; do [ -f "$f" ] || die "the draft has no $f"; printf '%s\n' "$f" >> "$SCR/want"; done
  jq -e --arg t "$t" --arg u "$base/$c" --arg s "$(sha "$c")" --argjson n "$(wc -c < "$c" | tr -d ' ')" \
    '.capsules[$t] | .urls == [$u] and .sha256 == $s and .size == $n' idris2x.lock >/dev/null \
    || die "idris2x.lock does not describe $c: its address, digest or size differs"
done

# The files: no more and no fewer, each listed once in SHA256SUMS with its digest.
sort "$SCR/want" > "$SCR/want.s"; find . -mindepth 1 -maxdepth 1 | sed 's|^\./||' | sort > "$SCR/have.s"
diff "$SCR/want.s" "$SCR/have.s" >&2 || die 'the draft holds a file it should not (> above)'
grep -vx SHA256SUMS "$SCR/want.s" | while IFS= read -r f; do printf '%s  %s\n' "$(sha "$f")" "$f"; done > "$SCR/sums"
sort -k2 SHA256SUMS | diff "$SCR/sums" - >&2 || die 'SHA256SUMS does not match the files'

# The attestations. A capsule is attested by factory.yml, called from release.yml; everything else by release.yml itself.
while IFS= read -r f; do
  [ "$f" != SHA256SUMS ] || continue
  case "$f" in idris2-*) w=factory.yml ;; *) w=release.yml ;; esac
  gh attestation verify "$f" --repo "$REPO" --signer-workflow "$REPO/.github/workflows/$w" --source-ref "refs/tags/$TAG" \
    --deny-self-hosted-runners > /dev/null 2> "$SCR/err" || { cat "$SCR/err" >&2; die "no valid build attestation for $f"; }
done < "$SCR/want.s"

printf 'check-attested-draft: %s is fit to publish: Idris 2 %s, Chez %s, %s files, downloads in %s\n' "$TAG" "$iv" "$cv" "$(wc -l < "$SCR/want.s" | tr -d ' ')" "$OUT"
printf 'Nothing has been published. To publish it, run:\n\n  gh release edit %s --draft=false --repo %s\n' "$TAG" "$REPO"
