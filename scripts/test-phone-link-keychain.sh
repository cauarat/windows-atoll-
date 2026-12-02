#!/usr/bin/env bash
#
# The phone link's secrets in the Keychain, across builds of Notchy, for real: the app's own
# PhoneLinkKeychain.swift, in bundles signed the way Notchy is (scripts/signing.sh), against a throwaway
# keychain. tests/PhoneLinkKeychainTests.swift is the build; this runs one after the other and reads
# what each prints.
#
# What it holds: no build is ever locked out of the link by the Keychain. Not by an update (every build
# of a self-signed app is a stranger to the items of the one before it), not by an item it cannot
# delete, not by what an older Notchy kept, and not by a locked keychain, which costs nothing but the
# start it happened at.
#
# HOME is a throwaway one, because that is where the Security framework reads the keychain list and the
# default keychain from: the real list, the login keychain and everything in it stay out of it, and the
# test binary refuses to run when the default keychain is not the one made here. Nothing asks: it runs
# with user interaction off, so a step macOS would ask about is refused, which is the user saying no.
# "The user said yes" is security(1)'s set-generic-password-partition-list.
set -euo pipefail
cd "$(dirname "$0")/.."

WORK=$(cd "$(mktemp -d "${TMPDIR:-/tmp}/notchy-phone-link-keychain.XXXXXX")" && pwd -P)
KEYCHAIN="$WORK/home/Library/Keychains/test.keychain-db"
cleanup() {
  HOME="$WORK/home" security delete-keychain "$KEYCHAIN" 2>/dev/null || true
  rm -rf "$WORK"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

mkdir -p "$WORK/home/Library/Keychains" "$WORK/home/Library/Preferences"
PASSWORD=$(/usr/bin/openssl rand -hex 16)
SERVICE=com.cauarati.Notchy
export HOME="$WORK/home"
export NOTCHY_TEST_KEYCHAIN="$KEYCHAIN"
fresh_keychain() {
  security delete-keychain "$KEYCHAIN" 2>/dev/null || true
  security create-keychain -p "$PASSWORD" "$KEYCHAIN"
  security set-keychain-settings "$KEYCHAIN"
  security unlock-keychain -p "$PASSWORD" "$KEYCHAIN"
  security list-keychains -d user -s "$KEYCHAIN"
  security default-keychain -d user -s "$KEYCHAIN"
}
fresh_keychain

failures=0
ok() { printf '  ok    %s\n' "$*"; }
fail() { printf '  FAIL  %s\n' "$*"; failures=$((failures + 1)); }
is() { if [ "$2" = "$3" ]; then ok "$1"; else fail "$1 — wanted \"$3\", got \"$2\""; fi; }
has() { if grep -q -- "$3" <<<"$2"; then ok "$1"; else fail "$1 — no \"$3\" in:"; sed 's/^/          /' <<<"$2"; fi; }
lacks() { if grep -q -- "$3" <<<"$2"; then fail "$1 — \"$3\" is in:"; sed 's/^/          /' <<<"$2"; else ok "$1"; fi; }

# ── The builds ────────────────────────────────────────────────────────────────
LINK=NotchBuddy/Sources/App/PhoneLink
swiftc -swift-version 6 -strict-concurrency=complete \
  "$LINK/PhoneLinkProtocol.swift" "$LINK/PhoneLinkIdentity.swift" "$LINK/PhoneLinkKeychain.swift" \
  tests/PhoneLinkKeychainTests.swift -o "$WORK/notchy"

# The signing identity is a throwaway one too, made by the script that makes the real one, in the
# throwaway keychain of the throwaway HOME.
export NOTCHY_SIGNING_KEYCHAIN="$KEYCHAIN"
export NOTCHY_SIGNING_KEYCHAIN_PASSWORD="$PASSWORD"
export NOTCHY_SIGNING_SHA1_FILE="$WORK/pinned.sha1"
bash scripts/create-signing-identity.sh >"$WORK/creator.log" 2>&1 || { cat "$WORK/creator.log"; echo "no signing identity"; exit 1; }
# shellcheck source=scripts/signing.sh
source scripts/signing.sh

# Not called Notchy: a crash report is named after its process, and scripts/check-crashes.sh counts every
# Notchy one as the app's. The item's list of applications has the bundle's name, so this changes nothing there.
EXECUTABLE=notchy-link-test

# A bundle of its own version: the Info.plist is sealed in the signature, so every version is a cdhash
# of its own, as every release is. $1 the bundle, $2 the version, $3 "adhoc" for the old signature.
build() {
  local app=$1 version=$2 how=${3:-}
  mkdir -p "$app/Contents/MacOS"
  cp "$WORK/notchy" "$app/Contents/MacOS/$EXECUTABLE"
  cat >"$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>$SERVICE</string>
  <key>CFBundleExecutable</key><string>$EXECUTABLE</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleVersion</key><string>$version</string>
</dict></plist>
PLIST
  if [ "$how" = adhoc ]; then
    codesign --force --sign - "$app" >/dev/null 2>&1
  else
    notchy_sign "$app" >"$WORK/sign.log" 2>&1 || { cat "$WORK/sign.log"; exit 1; }
  fi
}
run() { "$1/Contents/MacOS/$EXECUTABLE" "$2" 2>&1; }
cdhash() { codesign -dvvv "$1" 2>&1 | sed -n 's/^CDHash=//p'; }
fingerprint() { sed -n 's/^OK \([0-9a-f]*\) .*/\1/p' <<<"$1"; }
token() { sed -n 's/^OK [0-9a-f]* \([0-9a-f]*\) .*/\1/p' <<<"$1"; }
newest() { run "$1" items | tr ' ' '\n' | sed -n 's/^phone-link\.//p' | sort -n | tail -1; }

# The login keychain, as a person has it, with Notchy.app in /Applications: one name for every version.
V1="$WORK/v1/Notchy.app"; V2="$WORK/v2/Notchy.app"; V3="$WORK/v3/Notchy.app"; ADHOC="$WORK/adhoc/Notchy.app"; OTHER="$WORK/other/Other.app"
build "$V1" 1
build "$V2" 2
build "$V3" 3
build "$ADHOC" 1 adhoc
build "$OTHER" 1 adhoc

echo "phone link keychain tests"

# ── One build ─────────────────────────────────────────────────────────────────
out=$(run "$V1" open)
has "the first start makes the pairing" "$out" "^OK .* replaced=false"
has "…and says every Keychain call with its status" "$out" "Keychain: add phone-link.1: 0"
FIRST=$(fingerprint "$out"); FIRST_TOKEN=$(token "$out")
again=$(run "$V1" open)
is "the next start has the same certificate" "$(fingerprint "$again")" "$FIRST"
is "…and the same token" "$(token "$again")" "$FIRST_TOKEN"
has "…and nothing to scan again" "$again" "replaced=false"
is "TLS is served from that identity" "$(run "$V1" tls)" "TLS ok"
is "one item holds it all" "$(run "$V1" items)" "phone-link.$(newest "$V1")"
lacks "the log never holds the token, the key or the certificate" "$out$again" "LEAK"

# ── An update the user allows ────────────────────────────────────────────────
N=$(newest "$V1")
security set-generic-password-partition-list -S "cdhash:$(cdhash "$V1"),cdhash:$(cdhash "$V2")" -s "$SERVICE" -a "phone-link.$N" \
  -k "$PASSWORD" "$KEYCHAIN" >/dev/null
out=$(run "$V2" open)
is "the next version, allowed: same certificate" "$(fingerprint "$out")" "$FIRST"
is "…same token" "$(token "$out")" "$FIRST_TOKEN"
has "…nothing to scan again" "$out" "replaced=false"

# ── An update the user refuses ───────────────────────────────────────────────
out=$(run "$V3" open)
has "the version after that, refused: the link still opens" "$out" "^OK "
has "…the refusal is in the log, with its status" "$out" "Keychain: read phone-link.$N: -25293"
lacks "…with a new certificate" "$(fingerprint "$out")" "$FIRST"
has "…and phones have to scan again" "$out" "replaced=true"
THIRD=$(fingerprint "$out")
is "…kept: the next start of it has the same one" "$(fingerprint "$(run "$V3" open)")" "$THIRD"
is "…and the old item is gone" "$(run "$V3" items)" "phone-link.$(newest "$V3")"

# ── Pairing again ────────────────────────────────────────────────────────────
before=$(newest "$V3")
out=$(run "$V3" pair-again)
has "pair again: a new token" "$out" "^token"
is "…in a new item, and the old one is gone" "$(run "$V3" items)" "phone-link.$((before + 1))"
is "…the certificate stays" "$(fingerprint "$(run "$V3" open)")" "$THIRD"

# ── An item it cannot delete ─────────────────────────────────────────────────
# macOS lets only an app of the same name delete a password (errSecInvalidOwnerEdit otherwise).
STUCK=$(newest "$V3")
out=$(run "$OTHER" open)
has "an app of another name cannot read or delete the item, and opens all the same" "$out" "^OK .* replaced=true"
has "…the refusal to delete is in the log" "$out" "Keychain: remove phone-link.$STUCK: -25244"
MINE=$(newest "$OTHER")
is "…the undeletable one stays beside its own, and only it" "$(run "$OTHER" items | tr ' ' '\n' | sort -t. -k2 -n | tr '\n' ' ')" "phone-link.$STUCK phone-link.$MINE "
is "…and it keeps finding its own" "$(fingerprint "$(run "$OTHER" open)")" "$(fingerprint "$out")"

# ── What an older Notchy kept ────────────────────────────────────────────────
fresh_keychain
run "$ADHOC" old >/dev/null
is "an older Notchy kept two passwords and two key items" "$(run "$ADHOC" items)" "phone-link-cert phone-link-token key key"
out=$(run "$V1" open)
has "the new one opens, with a new certificate" "$out" "^OK .* replaced=true"
is "…and nothing of what the older one kept is left" "$(run "$V1" items)" "phone-link.$(newest "$V1")"

# ── A damaged item ───────────────────────────────────────────────────────────
THEN=$(fingerprint "$(run "$V1" open)")
run "$V1" damage >/dev/null
out=$(run "$V1" open)
has "a key that is not the certificate's: the link opens with new ones" "$out" "^OK .* replaced=true"
has "…and the log says so" "$out" "the stored certificate and key make no identity"
lacks "…the certificate is another" "$(fingerprint "$out")" "$THEN"

# ── Names another program put there ──────────────────────────────────────────
# Any program of this user can add an item under our service. The largest number an Int holds used to
# overflow the count, and that crashed the link at every start.
fresh_keychain
security add-generic-password -A -s "$SERVICE" -a "phone-link.9223372036854775807" -w junk "$KEYCHAIN"
security add-generic-password -A -s "$SERVICE" -a "phone-link.+7" -w junk "$KEYCHAIN"
security add-generic-password -A -s "$SERVICE" -a "phone-link.x" -w junk "$KEYCHAIN"
out=$(run "$V1" open)
has "items with names we never make: the link opens" "$out" "^OK .* replaced=false"
is "…and keeps finding its own" "$(fingerprint "$(run "$V1" open)")" "$(fingerprint "$out")"

# ── A locked keychain ────────────────────────────────────────────────────────
out=$(run "$V1" open); THEN=$(fingerprint "$out")
security lock-keychain "$KEYCHAIN"
out=$(run "$V1" open)
has "locked: the link does not start" "$out" "^FAILED locked"
lacks "…and nothing is written or removed" "$out" "Keychain: \(add\|remove\)"
security unlock-keychain -p "$PASSWORD" "$KEYCHAIN"
is "unlocked again: the same certificate" "$(fingerprint "$(run "$V1" open)")" "$THEN"

if [ "$failures" -gt 0 ]; then echo "$failures FAILED"; exit 1; fi
echo "phone link keychain tests: all passed"
