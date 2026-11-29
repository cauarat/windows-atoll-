# shellcheck shell=bash
#
# Signs Notchy with the one certificate every Mac build shares, so that macOS
# remembers what the user allowed it to do.
#
# Sourced, not run: by scripts/install-mac.sh after every Debug build, by
# scripts/package-mac-dmg.sh for the .dmg, and through that one by the release
# workflow.
#
# Why one certificate. macOS ties every permission — Accessibility,
# Automation, the microphone — to the app's designated requirement. An ad-hoc
# signature's requirement is its cdhash, a hash of that exact build, so each
# rebuild and each update arrived as a stranger: the grant stayed in System
# Settings, switched on, and stopped applying. The radial menu's event tap was
# refused 315 times in a row that way, from 2026-11-02 on
# (~/Library/Logs/Notchy/radial.log). A certificate's requirement names the
# certificate instead,
#
#   identifier "com.cauarati.Notchy" and certificate leaf = H"<its SHA-1>"
#
# and every build signed with it satisfies that.
#
# It is self-signed, not a Developer ID, so Gatekeeper still asks on the first
# open, exactly as before. codesign does not need the certificate to be
# trusted, and it is not: trust would add nothing here.
#
# It is pinned by SHA-1 in scripts/notchy-signing.sha1, so another "Notchy Code
# Signing" turning up in a keychain is never used. scripts/
# create-signing-identity.sh made it; the private key lives in the login
# keychain of the Mac that made it and in the NOTCHY_SIGNING_P12 secret of
# this repository, never in git.
#
# NOTCHY_SIGNING_KEYCHAIN, when set, is the only keychain looked in, the one
# handed to codesign and the one create-signing-identity.sh makes the
# certificate in: the release workflow's own temporary keychain, and the
# throwaway one scripts/test-signing.sh makes. Both also put it on the
# keychain search list, and that is not optional: on macOS 26, the runner's,
# codesign finds no identity in a keychain that is not on it, --keychain or
# not, while find-identity lists it all the same. NOTCHY_SIGNING_SHA1_FILE
# replaces the pinned file, and NOTCHY_SIGNING_KEYCHAIN_PASSWORD lets the
# creator open the key to codesign, for that test alone.

NOTCHY_SIGNING_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
NOTCHY_SIGNING_SHA1_FILE=${NOTCHY_SIGNING_SHA1_FILE:-$NOTCHY_SIGNING_DIR/notchy-signing.sha1}
NOTCHY_ENTITLEMENTS="$NOTCHY_SIGNING_DIR/../NotchBuddy/Resources/Notchy.entitlements"

# The pinned SHA-1, in capitals as security(1) prints it (the file has it in
# lower case, as codesign prints it). Fails when nothing is pinned.
notchy_pinned_sha1() {
  local sha=""
  [ -f "$NOTCHY_SIGNING_SHA1_FILE" ] && sha=$(tr -d '[:space:]' <"$NOTCHY_SIGNING_SHA1_FILE" | tr '[:lower:]' '[:upper:]')
  [[ "$sha" =~ ^[0-9A-F]{40}$ ]] || return 1
  printf '%s\n' "$sha"
}

# The pinned identity's SHA-1, if a keychain here holds both the certificate
# and its private key. Listed without -v on purpose: to find-identity a
# self-signed certificate is never "valid" (CSSMERR_TP_NOT_TRUSTED), and
# codesign signs with it all the same.
notchy_identity() {
  local sha list
  sha=$(notchy_pinned_sha1) || return 1
  # Captured, then searched: `security … | grep -q` under pipefail fails
  # whenever grep stops reading first, and then a present identity reads as
  # an absent one.
  list=$(security find-identity -p codesigning ${NOTCHY_SIGNING_KEYCHAIN:+"$NOTCHY_SIGNING_KEYCHAIN"} 2>/dev/null) || true
  grep -q -E "^[[:space:]]*[0-9]+\) $sha " <<<"$list" || return 1
  printf '%s\n' "$sha"
}

# Signs APP with the pinned identity when a keychain here has it, otherwise
# ad-hoc — unless NOTCHY_REQUIRE_IDENTITY is set, which turns that fallback
# into an error. A release sets it: an ad-hoc release is a stranger to every
# permission its users ever gave Notchy.
#
# Returns non-zero, having said why on stderr, if any step does not hold.
notchy_sign() {
  local app=$1 sha req
  local keychain=()
  if sha=$(notchy_identity); then
    if [ -n "${NOTCHY_SIGNING_KEYCHAIN:-}" ]; then keychain=(--keychain "$NOTCHY_SIGNING_KEYCHAIN"); fi
  elif [ -n "${NOTCHY_REQUIRE_IDENTITY:-}" ]; then
    echo "error: NOTCHY_REQUIRE_IDENTITY is set, and no keychain here has the certificate $NOTCHY_SIGNING_SHA1_FILE pins ($(notchy_pinned_sha1 || echo "nothing is pinned"))" >&2
    return 1
  else
    sha=-
  fi
  [ -f "$NOTCHY_ENTITLEMENTS" ] || { echo "error: no entitlements at $NOTCHY_ENTITLEMENTS" >&2; return 1; }

  # --entitlements is not optional, though it reads that way. Re-signing drops
  # whatever the build put there, and the entitlements are what jumping to the
  # terminal, sending mail, controlling playback and recording a voice note
  # run on. Without them every copy arrives with those quietly dead, and it
  # looks like a broken feature rather than a packaging mistake.
  #
  # No --options runtime, and it must stay that way until there is a
  # Developer ID. The hardened runtime turns on library validation, which
  # requires every loaded library to carry the same Team ID as the app.
  # Neither an ad-hoc nor a self-signed signature has a Team ID, so
  # Sparkle.framework is refused and the app is killed by dyld before main() —
  # "Library not loaded: @rpath/Sparkle.framework". It was added once, on the
  # reasoning that notarization would need it later, and it shipped in
  # mac-v0.1.7, which crashed on launch for everyone who downloaded it.
  # Notarization needs a Developer ID first; with one, the app and the
  # framework share a Team ID and validation passes. Without one, this flag
  # buys nothing and costs the whole app.
  #
  # --timestamp=none: a secure timestamp is for notarization, which needs a
  # Developer ID first, and asking for one would make every build depend on
  # Apple's timestamp server answering. codesign asks for none with this
  # certificate anyway; this says so rather than relying on it.
  #
  # ${keychain[@]+…} because an empty array is "unbound" to the bash 3.2 that
  # Xcode runs build scripts with, under set -u.
  /usr/bin/codesign --force --deep --timestamp=none --sign "$sha" ${keychain[@]+"${keychain[@]}"} \
    --entitlements "$NOTCHY_ENTITLEMENTS" "$app" || {
    echo "error: codesign failed on $app" >&2
    # "no identity found" for an identity find-identity has just listed.
    if [ ${#keychain[@]} -gt 0 ]; then
      echo "error: if $NOTCHY_SIGNING_KEYCHAIN is not on the keychain search list (security list-keychains -d user), that is why: codesign on macOS 26 looks for the identity there alone" >&2
    fi
    return 1
  }
  /usr/bin/codesign --verify --deep --strict "$app" \
    || { echo "error: the signature on $app does not verify" >&2; return 1; }

  # Signed, and signed by the pinned certificate rather than one that merely
  # shares its name — read back from the bundle, not assumed. codesign prints
  # the hash in lower case.
  if [ "$sha" != "-" ]; then
    req=$(/usr/bin/codesign -d -r- "$app" 2>&1) || true
    if ! grep -q -i "certificate leaf = H\"$sha\"" <<<"$req"; then
      echo "error: $app is not pinned to the Notchy certificate ($sha):" >&2
      echo "$req" >&2
      return 1
    fi
  fi
}

# What APP is signed with, in words: "ad-hoc", or the certificate's name and
# SHA-1. Read from the bundle, so what gets printed is what got shipped.
notchy_signature_of() {
  local info req leaf name
  info=$(/usr/bin/codesign -dvv "$1" 2>&1) || { echo "unsigned"; return 0; }
  if grep -q "^Signature=adhoc" <<<"$info"; then echo "ad-hoc"; return 0; fi
  req=$(/usr/bin/codesign -d -r- "$1" 2>&1) || true
  leaf=$(grep -o -E 'certificate leaf = H"[0-9a-fA-F]{40}"' <<<"$req" | grep -o -E '[0-9a-fA-F]{40}') || true
  name=$(sed -n 's/^Authority=//p' <<<"$info" | sed -n 1p)
  echo "${name:-a certificate}${leaf:+ ($leaf)}"
}
