#!/usr/bin/env bash
#
# Holds scripts/signing.sh and scripts/create-signing-identity.sh to what they
# promise, with a throwaway certificate in a throwaway keychain — never the
# login keychain, never the real Notchy certificate, and nothing on the
# keychain search list.
#
# The promise that matters is the second one: two different builds signed
# with the certificate share one designated requirement, which is what lets
# macOS keep a permission across an update. The rest is what keeps that true:
# the requirement names the pinned certificate and no other, nothing pinned
# means ad-hoc unless a release says it may not, and the creator never makes
# a second certificate.
set -euo pipefail
cd "$(dirname "$0")/.."

WORK=$(mktemp -d "${TMPDIR:-/tmp}/notchy-signing-test.XXXXXX")
KEYCHAIN="$WORK/test.keychain-db"
cleanup() { security delete-keychain "$KEYCHAIN" 2>/dev/null || true; rm -rf "$WORK"; }
trap cleanup EXIT

security create-keychain -p "$(/usr/bin/openssl rand -hex 16)" "$KEYCHAIN"
security set-keychain-settings "$KEYCHAIN" # no lock halfway through
export NOTCHY_SIGNING_KEYCHAIN="$KEYCHAIN"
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

signs() { notchy_sign "$1" >"$WORK/sign.log" 2>&1 || { sed 's/^/        /' "$WORK/sign.log"; return 1; }; }
signs_required() { NOTCHY_REQUIRE_IDENTITY=1 notchy_sign "$1"; }
signs_pinned_elsewhere() { NOTCHY_SIGNING_SHA1_FILE="$WORK/elsewhere.sha1" notchy_sign "$1" >/dev/null 2>&1; }
signs_pinned_elsewhere_required() { NOTCHY_REQUIRE_IDENTITY=1 NOTCHY_SIGNING_SHA1_FILE="$WORK/elsewhere.sha1" notchy_sign "$1"; }

# The creator, with the pin file it should read; its output kept for creator_said.
creator() {
  local pin=$1; shift
  NOTCHY_SIGNING_SHA1_FILE="$pin" bash scripts/create-signing-identity.sh "$@" >"$WORK/creator.log" 2>&1
}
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
expect creator "$NOTCHY_SIGNING_SHA1_FILE"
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
expect creator "$NOTCHY_SIGNING_SHA1_FILE" --check

# ── And none of it reached the real keychains ────────────────────────────────
WHAT="the throwaway keychain never joined the search list"
expect lacks "$KEYCHAIN" "$(security list-keychains -d user)"
WHAT="the throwaway certificate is in no keychain on it"
expect lacks "$SHA" "$(security find-certificate -a -Z -c "Notchy Code Signing" 2>/dev/null || true)"

if [ "$failures" -gt 0 ]; then
  echo "$failures signing test(s) failed"
  exit 1
fi
echo "all signing tests passed"
