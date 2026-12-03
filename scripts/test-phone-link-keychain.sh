#!/usr/bin/env bash
#
# The phone link's secrets in the Keychain, across builds of Notchy, for real: the app's own
# PhoneLinkKeychain.swift, in bundles signed the way Notchy is (scripts/signing.sh), against a throwaway
# keychain. tests/PhoneLinkKeychainTests.swift is the build; this runs one after the other and reads
# what each prints.
#
# What it holds: no build is ever locked out of the link by the Keychain. Not by an update (every build
# of a self-signed app is a stranger to the items of the one before it), not by an item it cannot
# delete, not by what an older Notchy kept, not by what another program put there, and not by a locked
# keychain, which costs nothing but the start it happened at.
#
# HOME is a throwaway one, because that is where the Security framework reads the keychain list and the
# default keychain from: the real list, the login keychain and everything in it stay out of it, and the
# test binary refuses to run when the default keychain is not the one made here. Nothing asks: it runs
# with user interaction off, so a step macOS would ask about is refused, which is the user saying no.
# "The user said yes" is security(1)'s set-generic-password-partition-list. Which item is in use is a
# file here, where the app has it in UserDefaults: nothing of this ends up in anybody's settings.
set -euo pipefail
cd "$(dirname "$0")/.."

# On lines of their own: a `mktemp` that fails inside another $(…) leaves an empty word, `cd ""` stays in
# the repository, and the trap below then removes that.
WORK=$(mktemp -d "${TMPDIR:-/tmp}/notchy-phone-link-keychain.XXXXXX")
WORK=$(cd "$WORK" && pwd -P)
case "$WORK" in
  */notchy-phone-link-keychain.*) ;;
  *) echo "not a folder this test made: $WORK" >&2; exit 1 ;;
esac
KEYCHAIN="$WORK/home/Library/Keychains/test.keychain-db"
OTHER_KEYCHAIN="$WORK/home/Library/Keychains/other.keychain-db"
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
cleanup() {
  # macOS registers some of the bundles when they run, in the database of whoever runs this: HOME does not
  # redirect that one. Taken out while they are still there.
  for app in "$WORK"/*/*.app; do "$LSREGISTER" -u "$app" >/dev/null 2>&1 || true; done
  HOME="$WORK/home" security delete-keychain "$KEYCHAIN" 2>/dev/null || true
  HOME="$WORK/home" security delete-keychain "$OTHER_KEYCHAIN" 2>/dev/null || true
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
export NOTCHY_TEST_POINTER="$WORK/pointer"
search_list() { security list-keychains -d user -s "$@"; }
make_keychain() {
  security delete-keychain "$1" 2>/dev/null || true
  security create-keychain -p "$PASSWORD" "$1"
  security set-keychain-settings "$1"
  security unlock-keychain -p "$PASSWORD" "$1"
}
# A keychain, and the name of the item in use, as on a Mac where the link never ran.
fresh_keychain() {
  make_keychain "$KEYCHAIN"
  search_list "$KEYCHAIN"
  security default-keychain -d user -s "$KEYCHAIN"
  rm -f "$NOTCHY_TEST_POINTER"
}
fresh_keychain

failures=0
ok() { printf '  ok    %s\n' "$*"; }
fail() { printf '  FAIL  %s\n' "$*"; failures=$((failures + 1)); }
is() { if [ "$2" = "$3" ]; then ok "$1"; else fail "$1 — wanted \"$3\", got \"$2\""; fi; }
isnt() { if [ "$2" != "$3" ]; then ok "$1"; else fail "$1 — still \"$3\""; fi; }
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

# Not the app's identifier either, as in scripts/test-signing.sh: whatever macOS remembers of these bundles
# is then nobody's Notchy, even if this is killed before it cleans up. One for all of them, as the app has.
IDENTIFIER=com.cauarati.Notchy.phone-link-test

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
  <key>CFBundleIdentifier</key><string>$IDENTIFIER</string>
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
# What a build prints is what is checked: a step that fails is a FAIL line below, not the end of this script.
run() { "$1/Contents/MacOS/$EXECUTABLE" "$2" 2>&1 || true; }
cdhash() { codesign -dvvv "$1" 2>&1 | sed -n 's/^CDHash=//p'; }
fingerprint() { sed -n 's/^OK \([0-9a-f]*\) .*/\1/p' <<<"$1"; }
token() { sed -n 's/^OK [0-9a-f]* \([0-9a-f]*\) .*/\1/p' <<<"$1"; }
current() { cat "$NOTCHY_TEST_POINTER"; }
allow() {
  security set-generic-password-partition-list -S "cdhash:$(cdhash "$2"),cdhash:$(cdhash "$3")" -s "$SERVICE" -a "$1" \
    -k "$PASSWORD" "$KEYCHAIN" >/dev/null
}

# One name for every version, as a person has it in /Applications, and one that is somebody's copy of it.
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
has "…and says every Keychain call with its status" "$out" "Keychain: add phone-link.[0-9a-f]*: 0"
FIRST=$(fingerprint "$out"); FIRST_TOKEN=$(token "$out"); ITEM=$(current)
again=$(run "$V1" open)
is "the next start has the same certificate" "$(fingerprint "$again")" "$FIRST"
is "…and the same token" "$(token "$again")" "$FIRST_TOKEN"
has "…and nothing to scan again" "$again" "replaced=false"
is "TLS is served from that identity" "$(run "$V1" tls)" "TLS ok"
is "one item holds it all, the one it remembers" "$(run "$V1" items)" "$ITEM"
lacks "the log never holds the token, the key or the certificate" "$out$again" "LEAK"
is "a certificate and a key that do not go together are told apart" "$(run "$V1" certified)" "true false true"

# ── An update the user allows ────────────────────────────────────────────────
allow "$ITEM" "$V1" "$V2"
out=$(run "$V2" open)
is "the next version, allowed: same certificate" "$(fingerprint "$out")" "$FIRST"
is "…same token" "$(token "$out")" "$FIRST_TOKEN"
has "…nothing to scan again" "$out" "replaced=false"

# ── An update the user refuses ───────────────────────────────────────────────
out=$(run "$V3" open)
has "the version after that, refused: the link still opens" "$out" "^OK "
has "…the refusal is in the log, with its status" "$out" "Keychain: read $ITEM: -25293"
lacks "…with a new certificate" "$(fingerprint "$out")" "$FIRST"
has "…and phones have to scan again" "$out" "replaced=true"
THIRD=$(fingerprint "$out"); ITEM=$(current)
is "…kept: the next start of it has the same one" "$(fingerprint "$(run "$V3" open)")" "$THIRD"
is "…and the old item is gone" "$(run "$V3" items)" "$ITEM"

# ── Pairing again ────────────────────────────────────────────────────────────
before=$ITEM
out=$(run "$V3" pair-again)
has "pair again: a new token" "$out" "^token"
ITEM=$(current)
isnt "…in a new item" "$ITEM" "$before"
is "…and the old one is gone" "$(run "$V3" items)" "$ITEM"
is "…the certificate stays" "$(fingerprint "$(run "$V3" open)")" "$THIRD"

# ── A write that cannot be made ──────────────────────────────────────────────
# The order is the point: add, read back, remember, and only then remove. With the removal first, a
# token written while the keychain is locked would cost the pairing.
WAS=$(token "$(run "$V3" open)")
is "a new token with the keychain locked is refused" "$(run "$V3" pair-again-locked)" "refused"
security unlock-keychain -p "$PASSWORD" "$KEYCHAIN"
out=$(run "$V3" open)
is "…and costs nothing: the same certificate" "$(fingerprint "$out")" "$THIRD"
is "…and the same token" "$(token "$out")" "$WAS"

# ── An item it cannot delete ─────────────────────────────────────────────────
# macOS lets only an app of the same name delete a password (errSecInvalidOwnerEdit otherwise).
STUCK=$(current)
out=$(run "$OTHER" open)
has "an app of another name cannot read or delete the item, and opens all the same" "$out" "^OK .* replaced=true"
has "…the refusal to delete is in the log" "$out" "Keychain: remove $STUCK: -25244"
MINE=$(current)
is "…the undeletable one stays beside its own, and only it" "$(run "$OTHER" items)" "$(printf '%s\n' "$STUCK" "$MINE" | sort | tr '\n' ' ' | sed 's/ $//')"
is "…and it keeps finding its own" "$(fingerprint "$(run "$OTHER" open)")" "$(fingerprint "$out")"

# ── What an older Notchy kept ────────────────────────────────────────────────
fresh_keychain
run "$ADHOC" old >/dev/null
is "an older Notchy kept two passwords and two key items" "$(run "$ADHOC" items)" "phone-link-cert phone-link-token key key"
out=$(run "$V1" open)
has "the new one opens, with a new certificate" "$out" "^OK .* replaced=true"
is "…and nothing of what the older one kept is left" "$(run "$V1" items)" "$(current)"

# ── A damaged item ───────────────────────────────────────────────────────────
THEN=$(fingerprint "$(run "$V1" open)")
run "$V1" damage >/dev/null
out=$(run "$V1" open)
has "a key that is not the certificate's: the link opens with new ones" "$out" "^OK .* replaced=true"
has "…and the log says so" "$out" "the stored certificate and key make no identity"
lacks "…the certificate is another" "$(fingerprint "$out")" "$THEN"

# ── An item somebody removed ─────────────────────────────────────────────────
THEN=$(fingerprint "$(run "$V1" open)")
security delete-generic-password -s "$SERVICE" -a "$(current)" "$KEYCHAIN" >/dev/null 2>&1
out=$(run "$V1" open)
has "the item in use is gone: the link opens, and phones have to scan again" "$out" "^OK .* replaced=true"
lacks "…with a new certificate" "$(fingerprint "$out")" "$THEN"

# ── Settings without the item, an item without the settings ───────────────────
fresh_keychain
out=$(run "$V1" open); THEN=$(fingerprint "$out")
rm -f "$NOTCHY_TEST_POINTER"
out=$(run "$V1" open)
has "the settings were reset: a new pairing, and the old item is removed" "$out" "^OK .* replaced=false"
lacks "…with a new certificate" "$(fingerprint "$out")" "$THEN"
is "…one item" "$(run "$V1" items)" "$(current)"

# ── Names another program put there ──────────────────────────────────────────
# Any program of this user can add an item under Notchy's service. The first version read "the newest",
# so such an item decided what Notchy read, and a huge number in its name crashed the link at every start.
fresh_keychain
out=$(run "$V1" open); THEN=$(fingerprint "$out"); ITEM=$(current)
for name in 9223372036854775807 1000000000 zzz "+7"; do
  security add-generic-password -A -s "$SERVICE" -a "phone-link.$name" -w junk "$KEYCHAIN"
  security add-generic-password -s "$SERVICE" -a "phone-link.ffff$name" -w junk "$KEYCHAIN"
done
out=$(run "$V1" open)
is "items with other names decide nothing: the same certificate" "$(fingerprint "$out")" "$THEN"
has "…and nothing to scan again" "$out" "replaced=false"
has "…a new token can still be made with them there" "$(run "$V1" pair-again)" "^token"
has "…and works" "$(run "$V1" open)" "^OK .* replaced=false"

# ── A search list that does not have the keychain ────────────────────────────
# `security list-keychains -s build.keychain` is a common CI snippet: adds went to the default keychain
# while the lookups followed the search list, so the link made a new pairing at every start.
fresh_keychain
make_keychain "$OTHER_KEYCHAIN"
out=$(run "$V1" open); THEN=$(fingerprint "$out"); ITEM=$(current)
search_list "$OTHER_KEYCHAIN"
for _ in 1 2 3; do out=$(run "$V1" open); done
is "the default keychain off the search list: the same certificate" "$(fingerprint "$out")" "$THEN"
is "…and not one item more" "$(run "$V1" items)" "$ITEM"
security delete-keychain "$OTHER_KEYCHAIN"; search_list "$KEYCHAIN"

# ── Another default keychain for a while ─────────────────────────────────────
# `security default-keychain -s build.keychain` is another one, and fastlane runs it. The link looked in the default
# keychain alone, found nothing, and made a pairing there: the phones had to scan again, and once more when the default
# changed back. NOTCHY_TEST_KEYCHAIN is the default the test binary insists on, also a throwaway one here.
elsewhere() { NOTCHY_TEST_KEYCHAIN="$OTHER_KEYCHAIN" run "$@"; }
fresh_keychain
make_keychain "$OTHER_KEYCHAIN"
out=$(run "$V1" open); THEN=$(fingerprint "$out"); ITEM=$(current)
search_list "$KEYCHAIN" "$OTHER_KEYCHAIN"; security default-keychain -d user -s "$OTHER_KEYCHAIN"
out=$(elsewhere "$V1" open)
is "another default keychain for a while: the same certificate" "$(fingerprint "$out")" "$THEN"
has "…nothing to scan again" "$out" "replaced=false"
has "…and the log says where the item is" "$out" "Keychain: $ITEM is in another keychain than the default one"
is "…nothing is put in that keychain" "$(elsewhere "$V1" items)" ""
has "a new token can be made meanwhile" "$(elsewhere "$V1" pair-again)" "^token"
TOKEN=$(token "$(elsewhere "$V1" open)")
is "…and goes where the pairing is, not in that keychain" "$(elsewhere "$V1" items)" ""
security default-keychain -d user -s "$KEYCHAIN"
out=$(run "$V1" open)
is "the default is what it was again: the same certificate" "$(fingerprint "$out")" "$THEN"
is "…with the new token" "$(token "$out")" "$TOKEN"
has "…nothing to scan again" "$out" "replaced=false"
is "…one item" "$(run "$V1" items)" "$(current)"
security delete-keychain "$OTHER_KEYCHAIN"; search_list "$KEYCHAIN"

# ── Another keychain does not stop the link ──────────────────────────────────
# The other way round: the pairing was made while the default was another, whose password nobody has. With that
# one locked and still on the search list, every start used to end in "your login keychain is locked".
pairing_elsewhere() { # a fresh one, made while the default is OTHER_KEYCHAIN, which then stays on the search list
  fresh_keychain
  make_keychain "$OTHER_KEYCHAIN"
  search_list "$KEYCHAIN" "$OTHER_KEYCHAIN"; security default-keychain -d user -s "$OTHER_KEYCHAIN"
  THEN=$(fingerprint "$(elsewhere "$V1" open)")
  security default-keychain -d user -s "$KEYCHAIN"
}
pairing_elsewhere
is "made while the default was another keychain: kept when it changes back" "$(fingerprint "$(run "$V1" open)")" "$THEN"
security lock-keychain "$OTHER_KEYCHAIN"
out=$(run "$V1" open)
has "…and with that one locked the link starts all the same, with a new pairing" "$out" "^OK .* replaced=true"
NOW=$(fingerprint "$out"); ITEM=$(current)
isnt "…with another certificate" "$NOW" "$THEN"
is "…in the default keychain" "$(run "$V1" items)" "$ITEM"
is "…for good: the next start has the same one" "$(fingerprint "$(run "$V1" open)")" "$NOW"
security delete-keychain "$OTHER_KEYCHAIN"; search_list "$KEYCHAIN"

pairing_elsewhere
out=$(run "$V3" open)
has "a later version refused by that keychain, unlocked this time: the link starts, with a new pairing" "$out" "^OK .* replaced=true"
is "…which is made in the default keychain, not in the one that refused" "$(run "$V3" items)" "$(current)"
security delete-keychain "$OTHER_KEYCHAIN"; search_list "$KEYCHAIN"

pairing_elsewhere
export NOTCHY_TEST_DELETE="$OTHER_KEYCHAIN"
is "that keychain deleted while the link runs: a new token is kept all the same" "$(run "$V1" pair-again-gone)" "kept"
unset NOTCHY_TEST_DELETE
out=$(run "$V1" open)
is "…with the same certificate, so the phones only need the code" "$(fingerprint "$out")" "$THEN"
has "…and nothing is replaced at the next start" "$out" "replaced=false"
is "…in the default keychain" "$(run "$V1" items)" "$(current)"
search_list "$KEYCHAIN"

# ── A locked keychain ────────────────────────────────────────────────────────
out=$(run "$V1" open); THEN=$(fingerprint "$out")
security lock-keychain "$KEYCHAIN"
out=$(run "$V1" open)
has "locked: the link does not start" "$out" "^FAILED locked"
lacks "…and nothing is written or removed" "$out" "Keychain: \(add\|remove\)"
security unlock-keychain -p "$PASSWORD" "$KEYCHAIN"
is "unlocked again: the same certificate" "$(fingerprint "$(run "$V1" open)")" "$THEN"

fresh_keychain
security lock-keychain "$KEYCHAIN"
has "locked with nothing in it yet: the link says so" "$(run "$V1" open)" "^FAILED locked"

if [ "$failures" -gt 0 ]; then echo "$failures FAILED"; exit 1; fi
echo "phone link keychain tests: all passed"
