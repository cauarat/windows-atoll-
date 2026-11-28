#!/usr/bin/env bash
#
# Builds Notchy for macOS and puts it in a .dmg you can hand to someone.
#
# Not a replacement for scripts/release.sh. That one signs with a Developer ID,
# notarizes, staples and writes the Sparkle appcast, and it refuses to run
# without those credentials. This produces the same app without them: useful for
# handing a build to a tester, and the only thing possible on a machine that has
# no Developer ID.
#
# The result is NOT signed by an identified developer and NOT notarized. Say so
# wherever it is offered — docs/download.html does.
#
# Why it signs at all: Xcode leaves the bundle `linker-signed`, which has no
# _CodeSignature directory. Copied to another Mac that bundle is reported as
# *damaged* and there is no way past it. A real ad-hoc signature turns that dead
# end into the ordinary "unidentified developer" prompt, which the user can get
# through. That is the whole reason for the codesign step below.
set -euo pipefail
cd "$(dirname "$0")/.."

OUT_DIR="${1:-dist}"
SCHEME=NotchBuddy
APP_NAME=Notchy

say() { printf '\n  %s\n' "$*"; }
die() { printf '\n  error: %s\n\n' "$*" >&2; exit 1; }

# ── 1. Build ──────────────────────────────────────────────────────────────────
#
# No SYMROOT: a custom one is a legacy build location and Swift packages —
# Sparkle, for the updater — are refused in that mode. Release, so the debug
# dylib and the preview stub stay out of what ships.
# Signing is turned off for the build itself and done by hand in step 2.
# Release otherwise refuses to start without a development team, and the point
# here is precisely to produce a build for a machine that has no Developer ID.
NOSIGN=(CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO)

# Both architectures, said outright. Left to the defaults, the Release build
# came out arm64-only on CI on 2026-11-28 — xcodegen 2.46 → 2.48 and a new
# runner image arrived the same week — and mac-v0.1.32 shipped an app no Intel
# Mac could open, while the same defaults said universal on every Mac it was
# tried on by hand.
UNIVERSAL=(ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO)

say "Building $SCHEME (Release)…"
# The output goes to a file because a clean build prints thousands of lines
# nobody reads. It used to go to /dev/null, which threw away the only thing
# anyone ever wants from it: when this failed on CI and nowhere else, the log
# held the script's own "run it by hand" and not one compiler diagnostic, and
# "run it by hand" is no use on a runner that is already gone.
BUILD_LOG=$(mktemp "${TMPDIR:-/tmp}/notchy-build.XXXXXX")
if ! ( cd NotchBuddy && xcodegen >/dev/null \
       && xcodebuild -scheme "$SCHEME" -configuration Release "${NOSIGN[@]}" "${UNIVERSAL[@]}" build ) \
     >"$BUILD_LOG" 2>&1
then
  printf '\n  --- what the compiler said ---\n' >&2
  grep -E "error:|\*\* BUILD FAILED \*\*" "$BUILD_LOG" | head -40 >&2 || true
  die "the build failed — see above; full log kept at $BUILD_LOG"
fi
rm -f "$BUILD_LOG"

BUILT=$(
  xcodebuild -scheme "$SCHEME" -configuration Release "${NOSIGN[@]}" "${UNIVERSAL[@]}" -showBuildSettings \
    -project NotchBuddy/NotchBuddy.xcodeproj 2>/dev/null \
  | awk -F' = ' '/ BUILT_PRODUCTS_DIR = /{print $2; exit}'
)
APP="$BUILT/$APP_NAME.app"
[ -d "$APP" ] || die "no $APP_NAME.app in $BUILT"

# Refused here, before there is an image to publish: a one-architecture app
# looks exactly like a good one until someone on the other kind of Mac opens it.
GOT=$(lipo -archs "$APP/Contents/MacOS/$APP_NAME" 2>/dev/null || echo "none")
for arch in arm64 x86_64; do
  [[ " $GOT " == *" $arch "* ]] || die "the app was built for $GOT only — no $arch, so some Macs could not open it"
done

# ── 2. Stage and sign ─────────────────────────────────────────────────────────
STAGE=$(mktemp -d "${TMPDIR:-/tmp}/notchy-dmg.XXXXXX")
trap 'rm -rf "$STAGE"' EXIT
VOL="$STAGE/vol"
mkdir -p "$VOL"
ditto "$APP" "$VOL/$APP_NAME.app"

# The Info.plist has to be final before signing: changing it afterwards breaks
# the seal. Release builds get no stamp from install-mac.sh, so it goes on here.
PLIST="$VOL/$APP_NAME.app/Contents/Info.plist"
BRANCH=$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo "?")
COMMIT=$(git describe --always --dirty 2>/dev/null || echo "?")
for k in "NotchyBuildBranch:$BRANCH" "NotchyBuildCommit:$COMMIT"; do
  /usr/libexec/PlistBuddy -c "Add :${k%%:*} string ${k#*:}" "$PLIST" 2>/dev/null \
    || /usr/libexec/PlistBuddy -c "Set :${k%%:*} ${k#*:}" "$PLIST"
done

say "Signing the bundle ad-hoc…"
# --entitlements is not optional, though it reads that way. Re-signing drops
# whatever the build put there, and this bundle has exactly one entitlement —
# com.apple.security.automation.apple-events, which is what jumping to the
# terminal, sending mail and controlling playback all run on. Without this
# line every downloaded copy arrives with those quietly dead, and it looks
# like a broken feature rather than a packaging mistake.
#
# No --options runtime, and it must stay that way until there is a Developer
# ID. The hardened runtime turns on library validation, which requires every
# loaded library to carry the same Team ID as the app. An ad-hoc signature has
# no Team ID at all, so Sparkle.framework is refused and the app is killed by
# dyld before main() — "Library not loaded: @rpath/Sparkle.framework". It was
# added here on the reasoning that notarization would need it later, and it
# shipped in mac-v0.1.7, which crashed on launch for everyone who downloaded
# it. Notarization needs a Developer ID first; with one, the app and the
# framework share a Team ID and validation passes. Without one, this flag buys
# nothing and costs the whole app.
ENTITLEMENTS=NotchBuddy/Resources/Notchy.entitlements
[ -f "$ENTITLEMENTS" ] || die "no entitlements at $ENTITLEMENTS"
codesign --force --deep --sign - \
  --entitlements "$ENTITLEMENTS" \
  "$VOL/$APP_NAME.app" \
  || die "codesign failed"
codesign --verify --deep --strict "$VOL/$APP_NAME.app" \
  || die "the signature does not verify — the .dmg would arrive 'damaged'"
# Proves the entitlement survived rather than trusting that it did: a silent
# strip is invisible until someone else's Mac cannot play music.
codesign -d --entitlements - --xml "$VOL/$APP_NAME.app" 2>/dev/null \
  | grep -q "apple-events" \
  || die "the signed bundle has no apple-events entitlement"
# The pairing that killed mac-v0.1.7, asserted rather than remembered: the
# hardened runtime validates every loaded library against the app's Team ID,
# an ad-hoc signature has none, and Sparkle.framework is then refused by dyld
# before main() runs. A signature that verifies tells you nothing about this —
# the app is well-formed and still cannot start.
codesign -dvv "$VOL/$APP_NAME.app" 2>&1 | grep -q "flags=.*runtime" \
  && die "hardened runtime on an ad-hoc signature: Sparkle will not load"

# ── 3. The drag-to-Applications window ────────────────────────────────────────
ln -s /Applications "$VOL/Applications"

# The first open is refused on any Mac but the one that built this, because
# there is no Developer ID behind it. Saying so in the window is the whole
# difference between "one click in System Settings" and "it does not work":
# the dialog macOS shows names no way forward, and nobody goes looking for a
# download page they have already left.
cat > "$VOL/Open me first.txt" <<'README'
Notchy — first open on a new Mac

1. Drag Notchy into Applications.

2. Open it. macOS will refuse, once. This build carries no Apple
   Developer ID, so Apple has not checked it and macOS says so.

3. Open System Settings > Privacy & Security, scroll down to the
   message naming Notchy, and click "Open Anyway".

That is once per Mac. Every later launch is ordinary.

Nothing here asks you to weaken Gatekeeper, and you should not: the
step above makes an exception for this one app and nothing else.
README
ICON="$VOL/$APP_NAME.app/Contents/Resources/AppIcon.icns"

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$PLIST" 2>/dev/null || echo "0")
mkdir -p "$OUT_DIR"
DMG="$OUT_DIR/$APP_NAME-macOS-$VERSION.dmg"
rm -f "$DMG"

say "Building ${DMG}…"
# UDZO keeps it compressed and read-only, which is what a download should be.
hdiutil create -quiet -srcfolder "$VOL" -volname "$APP_NAME" -format UDZO -fs HFS+ "$DMG" \
  || die "hdiutil failed"

[ -f "$ICON" ] && cp "$ICON" "$OUT_DIR/.VolumeIcon.icns" 2>/dev/null || true

# ── 4. Say what came out ──────────────────────────────────────────────────────
ARCHS=$(lipo -archs "$VOL/$APP_NAME.app/Contents/MacOS/$APP_NAME" 2>/dev/null || echo "?")
MIN=$(/usr/libexec/PlistBuddy -c "Print :LSMinimumSystemVersion" "$PLIST" 2>/dev/null || echo "?")
# Printed rather than assumed. The signing step already refuses without it;
# this is so the person reading the output can see it, which is how the last
# silent strip would have been caught.
ENTS=$(codesign -d --entitlements - --xml "$VOL/$APP_NAME.app" 2>/dev/null \
  | grep -o "com\.apple\.security\.[a-z.-]*" | paste -sd, - )
[ -n "$ENTS" ] || ENTS="none"

cat <<EOF

  $APP_NAME $VERSION
    file          $DMG  ($(du -h "$DMG" | cut -f1))
    architectures $ARCHS
    minimum macOS $MIN
    built from    $BRANCH @ $COMMIT
    signing       ad-hoc — not notarized, not a Developer ID
    entitlements  $ENTS

  The first open on any other Mac is refused, and the way through is a click,
  not a command: System Settings > Privacy & Security > Open Anyway. The image
  says so itself, in "Open me first.txt".

  The Terminal equivalent, if someone prefers it. Per app, never globally:
    xattr -dr com.apple.quarantine /Applications/$APP_NAME.app

EOF
