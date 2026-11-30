#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
# rehearse.sh — run this kit's proof lane end to end before any real release exists, as a consumer will after one.
# usage: rehearse.sh CHEZ_PREFIX IDRIS2_PREFIX WORK_DIR [PORT]
# Runs from the idris2x checkout; never copied into a consumer. It packs a capsule from the given prefixes
# (scripts/proto/make-capsule.sh), signs a channel with a THROWAWAY signify key made now inside WORK_DIR, serves it on
# 127.0.0.1 with examples/fixture_server, then plays a consumer: copies this kit into WORK_DIR/consumer, pins against the
# throwaway channel, and runs proof-lane.sh. It then checks three refusals: a broken proof, a lock whose digest names
# other bytes, and a lock that pins no capsule for this machine. No real key is read or needed.
# Needs: target/release/idris2x and target/release/examples/fixture_server (cargo build --locked --release --bin idris2x
# --example fixture_server), signify-openbsd, jq, curl.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); root=$(cd "$here/../.." && pwd)
die() { printf 'rehearse: FAIL: %s\n' "$*" >&2; exit 1; }
[ "$#" -ge 3 ] || die "usage: rehearse.sh CHEZ_PREFIX IDRIS2_PREFIX WORK_DIR [PORT]"
chez=$1 idris2=$2 work=$3 port=${4:-8599}
X=$root/target/release/idris2x; fixture=$root/target/release/examples/fixture_server
for f in "$X" "$fixture"; do [ -x "$f" ] || die "missing $f (cargo build --locked --release --bin idris2x --example fixture_server)"; done
[ -d "$chez" ] && [ -d "$idris2" ] || die "CHEZ_PREFIX and IDRIS2_PREFIX must be directories"
while read -r v; do unset "$v"; done < <(compgen -e | grep -E '^(IDRIS2_|DYLD_)|^(LD_LIBRARY_PATH|CHEZ|SCHEMEHEAPDIRS)$')
rm -rf "$work"; mkdir -p "$work/serve"; work=$(cd "$work" && pwd)
export no_proxy="127.0.0.1,localhost" NO_PROXY="127.0.0.1,localhost" IDRIS2X_CACHE="$work/cache"

echo "== capsule and throwaway channel"
signify-openbsd -G -n -p "$work/throwaway.pub" -s "$work/throwaway.sec" -c "idris2x rehearsal throwaway key" >/dev/null
"$root/scripts/proto/make-capsule.sh" --chez "$chez" --idris2 "$idris2" --chez-version 10.4.1 --idris2-version 0.8.0 \
  --target x86_64-unknown-linux-gnu --machine ta6le --out "$work/serve" --key "$work/throwaway.sec" \
  --pub "$work/throwaway.pub" --base-url "http://127.0.0.1:$port" | grep -E '^(capsule|channel):'
"$fixture" "$work/serve" "$port" > "$work/http.log" 2>&1 & srv=$!
trap 'kill "$srv" 2>/dev/null || true' EXIT
for _ in $(seq 20); do curl -sf -o /dev/null "http://127.0.0.1:$port/v1.json" && break; sleep 1; done
curl -sf -o /dev/null "http://127.0.0.1:$port/v1.json" || die "the fixture server did not answer (see $work/http.log)"

echo "== the consumer: kit files, then idris2x pin"
c=$work/consumer; mkdir -p "$c"; cp -r "$here/src" "$here/seam.ipkg" "$here/proof-lane.sh" "$c/"
# The kit's idris2x.toml with the throwaway channel in place of the release channel (README.adoc, "Switching").
sed -e "s|^# url = .*|url = \"http://127.0.0.1:$port/v1.json\"|" -e "s|^# key = .*|key = \"$(sed -n 2p "$work/throwaway.pub")\"|" \
  -e 's|^# \[channel\]|[channel]|' "$here/idris2x.toml" > "$c/idris2x.toml"
cd "$c"; "$X" pin 0.8.0; [ -f idris2x.lock ] || die "pin wrote no lock"

echo "== the proof lane, as the consumer's CI runs it"
IDRIS2X=$X ./proof-lane.sh --ipkg seam.ipkg

refused() { # refused <name> <command...>: the command must fail
  local name=$1; shift
  if "$@" > "$work/refusal.log" 2>&1; then die "$name: it passed, and it must not"; fi
  printf '[ok] refused: %s (%s)\n' "$name" "$(grep -oE 'E-[A-Z-]+|Error: [^.]*' "$work/refusal.log" | head -n 1)"
}
cp src/Seam.idr "$work/Seam.good"
sed 's/MkField "when" 8 8/MkField "when" 2 8/' "$work/Seam.good" > src/Seam.idr
refused "a broken proof (field 'when' overlaps 'id')" env IDRIS2X="$X" ./proof-lane.sh --ipkg seam.ipkg
cp "$work/Seam.good" src/Seam.idr
cp idris2x.lock "$work/lock.good"
jq '.capsules[].sha256 = ("0" * 64)' "$work/lock.good" > idris2x.lock
refused "a lock whose digest names other bytes" env IDRIS2X="$X" IDRIS2X_CACHE="$work/cache2" ./proof-lane.sh --ipkg seam.ipkg
jq '.capsules = {}' "$work/lock.good" > idris2x.lock
refused "a lock with no capsule for this machine" env IDRIS2X="$X" ./proof-lane.sh --ipkg seam.ipkg
cp "$work/lock.good" idris2x.lock
echo "rehearse: OK: pinned from a throwaway-signed channel, the proof lane passed, and three refusals held"
