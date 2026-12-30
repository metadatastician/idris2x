#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0 AND CC-BY-SA-4.0
# MPL-2.0 (code) and CC-BY-SA-4.0 (prose)
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
#
# Offline test of the attested release (ADR 0019): check-release-trust.sh, make-lock.sh and check-attested-draft.sh.
# The lock is compared with the one the real launcher pins from the same manifest, signed here with a throwaway key and
# served on localhost. A stub `gh` serves fixture drafts and checks the arguments of `gh attestation verify`; the real
# attestations can only be tested on GitHub. Needs cargo, jq, git, curl and signify-openbsd.
# Run: bash tests/attested_release_test.sh
set -euo pipefail
repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
TAG=v0.1.0 R=metadatastician/idris2x PORT=${PORT:-8733}
BASE="https://github.com/$R/releases/download/$TAG"
for t in cargo jq git curl signify-openbsd; do command -v "$t" >/dev/null || { echo "FAIL: $t is required" >&2; exit 1; }; done
work=$(mktemp -d); srv=''
trap '[ -z "$srv" ] || kill "$srv" 2>/dev/null; rm -rf "$work"' EXIT
pass=0; failn=0; out=''; rc=0
ok() { pass=$((pass + 1)); echo "ok   - $1"; }
bad() { failn=$((failn + 1)); echo "FAIL - $1" >&2; printf '%s\n' "$out" | sed 's/^/       /' >&2; }
run() { rc=0; out=$("$@" 2>&1) || rc=$?; }
refuses() { if [ "$rc" -eq 1 ] && printf '%s' "$out" | grep -qF -- "$2"; then ok "$1"; else bad "$1: wanted exit 1 and '$2', got exit $rc"; fi; }
sha() { sha256sum "$1" | cut -d' ' -f1; }

# 1. The release trust is written down, never guessed.
signify-openbsd -G -n -p "$work/t.pub" -s "$work/t.sec" -c 'throwaway test key' >/dev/null
line="https://github.com/$R/releases/latest/download/v1.json $(sed -n 2p "$work/t.pub")"
defs() { rm -rf "$work/defs"; mkdir "$work/defs"; printf '%s' "$1" > "$work/defs/release-trust"; printf '%s' "$2" > "$work/defs/release-channel"; run bash "$repo/scripts/check-release-trust.sh" "$work/defs"; }
defs attested ''; if [ "$rc $out" = '0 attested' ]; then ok 'attested with an empty channel passes'; else bad 'attested'; fi
defs signed "$line"; if [ "$rc" -eq 0 ] && [ "$(printf '%s\n' "$out" | tail -n 1)" = signed ]; then ok 'signed with a good channel passes'; else bad 'signed'; fi
defs signed ''; refuses 'signed with an empty channel is refused, not turned into attested' 'not fit for a release'
defs attested "$line"; refuses 'attested with a channel is refused' 'names a channel'
defs '' ''; refuses 'no mode is refused' 'one word'
defs 'attested signed' ''; refuses 'two modes are refused' 'one word'
run bash "$repo/scripts/check-release-trust.sh"; if [ "$rc" -eq 0 ]; then ok "this repository's own definitions pass ($(printf '%s\n' "$out" | tail -n 1))"; else bad 'this repository'; fi

# 2. The lock is the one `pin` writes, apart from its channel.
tier1=$("$repo/scripts/lib/toml2json.sh" "$repo/src/definitions/targets.toml" | jq -r '.target[] | select(.tier == 1) | .triple')
mkdir "$work/bundles" "$work/files" "$work/serve"
for t in $tier1; do
  c="idris2-0.8.0-$t-chez10.4.1.tar.gz"
  echo "capsule for $t" > "$work/files/$c"; echo "launcher for $t" > "$work/files/idris2x-$TAG-$t.tar.gz"
  g=null; case "$t" in *linux*) g='"2.28"' ;; esac
  printf '{"target":"%s","file":"%s","sha256":"%s","size":%s,"min_glibc":%s,"chez":"10.4.1"}\n' \
    "$t" "$c" "$(sha "$work/files/$c")" "$(wc -c < "$work/files/$c")" "$g" > "$work/bundles/$t.bundle.json"
done
bash "$repo/scripts/factory/make-channel.sh" --bundles "$work/bundles" --base-url "$BASE" --channel-version 7 \
  --expires 2099-01-01T00:00:00Z --out "$work/serve/v1.json" >/dev/null
bash "$repo/scripts/factory/make-lock.sh" --manifest "$work/serve/v1.json" --lock-url "$BASE/idris2x.lock" --out "$work/files/idris2x.lock" >/dev/null
signify-openbsd -S -s "$work/t.sec" -m "$work/serve/v1.json" -x "$work/serve/v1.json.sig"
(cd "$repo" && cargo build --locked --quiet --bin idris2x --example fixture_server)
target=$(cd "$repo" && cargo metadata --locked --no-deps --format-version 1 | jq -r .target_directory)
"$target/debug/examples/fixture_server" "$work/serve" "$PORT" > "$work/http.log" 2>&1 & srv=$!
export no_proxy=127.0.0.1 NO_PROXY=127.0.0.1 IDRIS2X_CACHE="$work/cache"
for _ in $(seq 50); do curl -sf "http://127.0.0.1:$PORT/v1.json" >/dev/null && break; sleep 0.1; done
project() { mkdir "$work/$1"; printf '[toolchain]\nidris2 = "0.8.0"\n[channel]\nurl = "http://127.0.0.1:%s/v1.json"\nkey = "%s"\n' "$PORT" "$(sed -n 2p "$work/t.pub")" > "$work/$1/idris2x.toml"; }
pin() { rc=0; out=$(cd "$work/$1" && "$target/debug/idris2x" pin 0.8.0 2>&1) || rc=$?; }
project fresh; pin fresh
if [ "$rc" -eq 0 ] && jq -cS --argjson c "$(jq .channel "$work/files/idris2x.lock")" '.channel = $c' "$work/fresh/idris2x.lock" | cmp - "$work/files/idris2x.lock"; then
  ok 'make-lock writes what the launcher pins from the same manifest, byte for byte apart from the channel'; else bad 'the lock differs from the pinned one'; fi
# A project on an attested lock can move to a signed channel, even one whose version is lower.
project move; jq -cS '.channel.version = 99' "$work/files/idris2x.lock" > "$work/move/idris2x.lock"; pin move
if [ "$rc" -eq 0 ] && cmp "$work/move/idris2x.lock" "$work/fresh/idris2x.lock"; then ok 'a later pin from a signed channel replaces an attested lock'; else bad 'moving to a signed channel'; fi
run bash "$repo/scripts/factory/make-lock.sh" --manifest "$work/serve/v1.json" --lock-url http://x/idris2x.lock --out "$work/x"; refuses 'a lock address without https is refused' 'not an https address'
jq '.bundles["idris2@0.9.0"] = .bundles["idris2@0.8.0"]' "$work/serve/v1.json" > "$work/two.json"
run bash "$repo/scripts/factory/make-lock.sh" --manifest "$work/two.json" --lock-url "$BASE/idris2x.lock" --out "$work/x"; refuses 'a manifest with two Idris 2 versions is refused' 'exactly one'

# 3. The owner's check of the draft, in a checkout of its own whose tag holds the definitions.
co="$work/checkout"; mkdir -p "$co/scripts/lib" "$co/src/definitions" "$work/bin"
cp "$repo"/scripts/check-{attested-draft,release-trust,release-channel}.sh "$co/scripts/"; cp "$repo/scripts/lib/toml2json.sh" "$co/scripts/lib/"
cp "$repo/src/definitions/targets.toml" "$co/src/definitions/"
g() { git -C "$co" -c user.name=test -c user.email=test@example.invalid -c commit.gpgsign=false -c tag.gpgsign=false "$@" >/dev/null; }
tagged() { printf '%s\n' "$1" > "$co/src/definitions/release-trust"; printf '%s' "$2" > "$co/src/definitions/release-channel"; g add -A; g commit -q --allow-empty -m x; g tag -f "$TAG"; }
g init -q; tagged attested ''
cat > "$work/bin/gh" <<'GH'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >> "$FIXTURE/gh.log"
R=metadatastician/idris2x
case "$1 $2" in
  'release view') cat "$FIXTURE/isDraft" ;;
  'release download') while [ "$1" != --dir ]; do shift; done; cp "$FIXTURE"/assets/* "$2"/ ;;
  'attestation verify')
    case "$3" in idris2-*) w=factory.yml ;; *) w=release.yml ;; esac
    [ "${*:4}" = "--repo $R --signer-workflow $R/.github/workflows/$w --source-ref refs/tags/v0.1.0 --deny-self-hosted-runners" ] \
      || { echo "stub gh: wrong arguments: $*" >&2; exit 97; }
    [ "$3" != "$(cat "$FIXTURE/unattested")" ] || { echo "stub gh: no attestation for $3" >&2; exit 1; } ;;
  *) echo "stub gh: unexpected call: $*" >&2; exit 99 ;;
esac
GH
chmod +x "$work/bin/gh"
fixture() { export FIXTURE="$work/fx.$1"; mkdir -p "$FIXTURE"; cp -R "$work/files" "$FIXTURE/assets"; echo true > "$FIXTURE/isDraft"; : > "$FIXTURE/unattested"; resum; }
resum() { (cd "$FIXTURE/assets" && rm -f SHA256SUMS && sha256sum -- * > "$work/sums" && mv "$work/sums" SHA256SUMS); }
draft() { run env PATH="$work/bin:$PATH" bash "$co/scripts/check-attested-draft.sh" --out "$work/dl.${FIXTURE##*.}" "$TAG"; }
edit_lock() { jq -cS "$1" "$FIXTURE/assets/idris2x.lock" > "$work/l" && mv "$work/l" "$FIXTURE/assets/idris2x.lock"; resum; }
first=$(printf '%s\n' "$tier1" | head -n 1); cap="idris2-0.8.0-$first-chez10.4.1.tar.gz"

fixture good; draft
if [ "$rc" -eq 0 ] && printf '%s' "$out" | grep -qF "gh release edit $TAG --draft=false --repo $R"; then ok 'a good draft passes and the publish command is printed'; else bad "a good draft (exit $rc)"; fi
n=$(grep -c '^attestation verify' "$FIXTURE/gh.log")
if [ "$n" -eq 9 ] && ! grep -Eq '^release (edit|upload|create|delete)' "$FIXTURE/gh.log"; then ok 'it verifies 9 attestations (4 capsules, 4 launchers, the lock) and changes nothing'; else out=$(cat "$FIXTURE/gh.log"); bad 'gh calls'; fi
fixture published; echo false > "$FIXTURE/isDraft"; draft; refuses 'a published release is refused' 'is not a draft'
for f in "$cap" "idris2x-$TAG-$first.tar.gz" idris2x.lock; do
  fixture "un-${f%%-*}"; echo "$f" > "$FIXTURE/unattested"; draft; refuses "no attestation for $f is refused" "no valid build attestation for $f"
done
fixture tampered; echo evil >> "$FIXTURE/assets/$cap"; resum; draft; refuses 'a capsule the lock does not describe is refused' "does not describe $cap"
fixture launcher; echo evil >> "$FIXTURE/assets/idris2x-$TAG-$first.tar.gz"; draft; refuses 'a file SHA256SUMS does not match is refused' 'SHA256SUMS does not match'
fixture mirror; edit_lock ".capsules[\"$first\"].urls = [\"https://example.invalid/$cap\"]"; draft; refuses 'an address outside the release is refused' "does not describe $cap"
fixture target; edit_lock "del(.capsules[\"$first\"])"; draft; refuses 'a lock without a tier 1 target is refused' 'exactly the tier 1 targets'
fixture field; edit_lock '.note = "x"'; draft; refuses 'a lock with another field is refused' 'does not have the form'
fixture pretty; jq . "$work/files/idris2x.lock" > "$FIXTURE/assets/idris2x.lock"; resum; draft; refuses 'a lock that is not canonical is refused' 'not in canonical form'
fixture extra; echo '{}' > "$FIXTURE/assets/v1.json"; resum; draft; refuses 'an unsigned v1.json in the draft is refused' 'a file it should not'
fixture missing; rm "$FIXTURE/assets/idris2x-$TAG-$first.tar.gz"; resum; draft; refuses 'a missing launcher is refused' "the draft has no idris2x-$TAG-$first.tar.gz"
fixture signed; tagged signed "$line"; draft; refuses 'a signed release is sent to sign-channel.sh' 'use scripts/sign-channel.sh'
fixture notag; g tag -d "$TAG"; draft; refuses 'a tag that is not in the checkout is refused' "at tag $TAG"

echo "attested_release_test: $pass passed, $failn failed"
[ "$failn" -eq 0 ]
