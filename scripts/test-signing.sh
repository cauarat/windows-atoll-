#!/usr/bin/env bash
#
# Holds scripts/signing.sh and scripts/create-signing-identity.sh to what they
# promise, with a throwaway certificate in a throwaway keychain — never the
# login keychain, never the real Notchy certificate — that is gone again, from
# the disk and from the keychain search list, however the test ends.
#
# The promise that matters is the second one: two different builds signed
# with the certificate share one designated requirement, which is what lets
# macOS keep a permission across an update. The rest is what keeps that true:
# the requirement names the pinned certificate and no other, nothing pinned
# means ad-hoc unless a release says it may not, and the creator never makes
# a second certificate.
#
# The keychain is set up the way the release workflow sets up its own, because
# a test that passes in a keychain set up any other way says nothing about the
# release. Leaving it off the search list was the first try: it passed on
# macOS 27, and on the runner's macOS 26 codesign found no identity in it at
# all, while find-identity listed it.
set -euo pipefail
cd "$(dirname "$0")/.."

# The user's keychain search list, one path a line.
search_list() { security list-keychains -d user | sed -e 's/^[[:space:]]*"//' -e 's/"[[:space:]]*$//'; }
# Captured, then searched: grep -q closing the pipe early fails it under
# pipefail, and a keychain on the list would read as one that is not.
on_search_list() { local list; list=$(search_list) || true; grep -q -x -F "$KEYCHAIN" <<<"$list"; }
# The list as it is now, minus the throwaway keychain, plus whatever is given
# first. Rewritten from what is there rather than restored from a copy, so a
# change somebody else makes meanwhile is kept.
set_search_list() {
  local list=() line
  list=("$@")
  while IFS= read -r line; do
    if [ -n "$line" ] && [ "$line" != "$KEYCHAIN" ]; then list+=("$line"); fi
  done < <(search_list)
  security list-keychains -d user -s ${list[@]+"${list[@]}"}
}
leave_search_list() { if on_search_list; then set_search_list; fi; }

KEYCHAIN=""
WORK=""
cleanup() {
  if [ -n "$KEYCHAIN" ]; then
    leave_search_list 2>/dev/null || true
    security delete-keychain "$KEYCHAIN" 2>/dev/null || true
  fi
  if [ -n "$WORK" ]; then rm -rf "$WORK"; fi
}
# Interrupted too, or the keychain would stay on the search list: bash runs
# the EXIT trap on a signal only when that signal has a trap of its own.
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

# Canonical — /private/var, no doubled slash — so that the path on the search
# list is the very string compared against it.
WORK=$(cd "$(mktemp -d "${TMPDIR:-/tmp}/notchy-signing-test.XXXXXX")" && pwd -P)
KEYCHAIN="$WORK/test.keychain-db"
KEYCHAIN_PASSWORD=$(/usr/bin/openssl rand -hex 16)

security create-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
security set-keychain-settings "$KEYCHAIN" # no lock halfway through
security unlock-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
# First on the search list, never the default keychain.
set_search_list "$KEYCHAIN"
export NOTCHY_SIGNING_KEYCHAIN="$KEYCHAIN"
# The creator lets codesign use the key with it, as the release workflow's
# set-key-partition-list does: a runner has nobody to click Always Allow.
export NOTCHY_SIGNING_KEYCHAIN_PASSWORD="$KEYCHAIN_PASSWORD"
export NOTCHY_SIGNING_SHA1_FILE="$WORK/pinned.sha1"
unset NOTCHY_REQUIRE_IDENTITY

# shellcheck source=scripts/signing.sh
source scripts/signing.sh

failures=0
ok() { printf '  ok    %s\n' "$*"; }
fail() { printf '  FAIL  %s\n' "$*"; failures=$((failures + 1)); }
expect() { if "$@"; then ok "$WHAT"; else fail "$WHAT"; fi; }

# A bundle with an Info.plist and an executable — /usr/bin/true or false, so
# that two of them are two different builds with two different cdhashes.
bundle() {
  mkdir -p "$1/Contents/MacOS"
  cp "$2" "$1/Contents/MacOS/Test"
  cat >"$1/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>com.cauarati.Notchy.signing-test</string>
  <key>CFBundleExecutable</key><string>Test</string>
  <key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
}
requirement() { codesign -d -r- "$1" 2>&1 | sed -n 's/^designated => //p' || true; }
cdhash() { codesign -dvvv "$1" 2>&1 | sed -n 's/^CDHash=//p' || true; }
signature_is() { [ "$(notchy_signature_of "$1")" = "$2" ]; }
same() { [ -n "$1" ] && [ "$1" = "$2" ]; }
differ() { [ -n "$1" ] && [ -n "$2" ] && [ "$1" != "$2" ]; }
contains() { [[ "$2" == *"$1"* ]]; }
lacks() { [[ "$2" != *"$1"* ]]; }
refused() { ! "$@" >/dev/null 2>&1; }

# With the first failure to sign, what codesign had to work with: a CI run
# that fails here should say why on its own, not after another one.
diagnosed=""
diagnose() {
  [ -z "$diagnosed" ] || return 0
  diagnosed=1
  echo "        macOS $(sw_vers -productVersion 2>/dev/null || echo "?"); the keychain search list:"
  security list-keychains -d user 2>&1 | sed 's/^/          /' || true
  echo "        identities in the throwaway keychain:"
  security find-identity -p codesigning "$KEYCHAIN" 2>&1 | sed 's/^/          /' || true
}

signs() { notchy_sign "$1" >"$WORK/sign.log" 2>&1 || { sed 's/^/        /' "$WORK/sign.log"; diagnose; return 1; }; }
signs_required() { NOTCHY_REQUIRE_IDENTITY=1 notchy_sign "$1"; }
signs_pinned_elsewhere() { NOTCHY_SIGNING_SHA1_FILE="$WORK/elsewhere.sha1" notchy_sign "$1" >/dev/null 2>&1; }
signs_pinned_elsewhere_required() { NOTCHY_REQUIRE_IDENTITY=1 NOTCHY_SIGNING_SHA1_FILE="$WORK/elsewhere.sha1" notchy_sign "$1"; }

# The creator, with the pin file it should read; its output kept for creator_said.
creator() {
  local pin=$1; shift
  NOTCHY_SIGNING_SHA1_FILE="$pin" bash scripts/create-signing-identity.sh "$@" >"$WORK/creator.log" 2>&1
}
# The creator where it should succeed, and what it said when it did not.
creates() { creator "$@" || { sed 's/^/        /' "$WORK/creator.log"; diagnose; return 1; }; }
creator_said() { grep -q "$1" "$WORK/creator.log" || { sed 's/^/        /' "$WORK/creator.log"; return 1; }; }

echo "signing tests"

# ── Nothing pinned ────────────────────────────────────────────────────────────
bundle "$WORK/Unpinned.app" /usr/bin/true
WHAT="nothing pinned: signs ad-hoc"
expect signs "$WORK/Unpinned.app"
WHAT="…and says so"
expect signature_is "$WORK/Unpinned.app" "ad-hoc"
WHAT="nothing pinned, NOTCHY_REQUIRE_IDENTITY=1: refused"
expect refused signs_required "$WORK/Unpinned.app"

# ── The creator ───────────────────────────────────────────────────────────────
WHAT="create-signing-identity.sh makes a certificate"
expect creates "$NOTCHY_SIGNING_SHA1_FILE"
SHA=$(notchy_pinned_sha1 || true)
WHAT="…and pins it (${SHA:-nothing})"
expect test -n "$SHA"
sha=$(tr '[:upper:]' '[:lower:]' <<<"$SHA")

# ── Two builds, one requirement ───────────────────────────────────────────────
bundle "$WORK/One.app" /usr/bin/true
bundle "$WORK/Two.app" /usr/bin/false
WHAT="build one signs with it"
expect signs "$WORK/One.app"
WHAT="build two signs with it"
expect signs "$WORK/Two.app"
ONE=$(requirement "$WORK/One.app")
TWO=$(requirement "$WORK/Two.app")
WHAT="the requirement names the certificate by its leaf: $ONE"
expect same "$ONE" "identifier \"com.cauarati.Notchy.signing-test\" and certificate leaf = H\"$sha\""
WHAT="the two builds really are different builds (cdhash)"
expect differ "$(cdhash "$WORK/One.app")" "$(cdhash "$WORK/Two.app")"
WHAT="…and share one designated requirement"
expect same "$ONE" "$TWO"
WHAT="it verifies --deep --strict"
expect codesign --verify --deep --strict "$WORK/One.app"
WHAT="it says which certificate"
expect signature_is "$WORK/One.app" "Notchy Code Signing ($sha)"
WHAT="the entitlements came along"
expect contains "automation.apple-events" "$(codesign -d --entitlements - --xml "$WORK/One.app" 2>/dev/null || true)"
FLAGS=$(codesign -dvv "$WORK/One.app" 2>&1 | sed -n 's/^CodeDirectory .*flags=\([^ ]*\).*/\1/p' || true)
WHAT="no hardened runtime (flags=$FLAGS), which would refuse Sparkle"
expect lacks "runtime" "$FLAGS"

# ── What is not pinned is not used ────────────────────────────────────────────
echo 0123456789ABCDEF0123456789ABCDEF01234567 >"$WORK/elsewhere.sha1"
bundle "$WORK/Elsewhere.app" /usr/bin/true
WHAT="a pin no keychain here has: signs ad-hoc, not with the certificate that is here"
expect signs_pinned_elsewhere "$WORK/Elsewhere.app"
WHAT="…ad-hoc indeed"
expect signature_is "$WORK/Elsewhere.app" "ad-hoc"
WHAT="…and refused when NOTCHY_REQUIRE_IDENTITY=1"
expect refused signs_pinned_elsewhere_required "$WORK/Elsewhere.app"

# ── The creator never makes a second one ──────────────────────────────────────
WHAT="a second run is refused"
expect refused creator "$NOTCHY_SIGNING_SHA1_FILE"
WHAT="…saying this Mac already has it"
expect creator_said "already has the Notchy certificate"
WHAT="a pin whose certificate is not here: refused"
expect refused creator "$WORK/elsewhere.sha1"
WHAT="…pointing at the backup"
expect creator_said "security import"
WHAT="an unpinned \"Notchy Code Signing\" already here: refused"
expect refused creator "$WORK/none.sha1"
WHAT="…saying nothing pins it"
expect creator_said "nothing pins it"
WHAT="…and pinning nothing"
expect test ! -e "$WORK/none.sha1"
WHAT="--check signs with the pinned one"
expect creates "$NOTCHY_SIGNING_SHA1_FILE" --check

# ── And none of it stays ──────────────────────────────────────────────────────
WHAT="the throwaway keychain was on the search list, as the release workflow's is"
expect on_search_list
leave_search_list
WHAT="…and is off it again"
expect lacks "$KEYCHAIN" "$(security list-keychains -d user)"
WHAT="the throwaway certificate is in no keychain on it"
expect lacks "$SHA" "$(security find-certificate -a -Z -c "Notchy Code Signing" 2>/dev/null || true)"

if [ "$failures" -gt 0 ]; then
  echo "$failures signing test(s) failed"
  exit 1
fi
echo "all signing tests passed"
