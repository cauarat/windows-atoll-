#!/usr/bin/env bash
#
# Puts the app you just built in /Applications, where you can actually find it.
#
# Xcode leaves it in that worktree's DerivedData, which Spotlight and Launchpad
# do not offer — so the app you build is the app you cannot open. This copies it
# somewhere macOS will show you, and because every worktree copies to the same
# place, there is one Notchy.app rather than one per branch.
#
# One bundle means the last build wins, so it is stamped with where it came
# from: Settings shows the branch and commit, and an app that is missing work
# you remember doing says, in words, which branch it was built from. Two
# indistinguishable Notchy.apps is how four days of work went missing once.
#
# It is also signed, with the certificate every Mac build shares when this Mac
# has it (scripts/signing.sh). An ad-hoc signature is a new identity on every
# build, and macOS drops every permission the app was given — Accessibility,
# Automation, the microphone — each time one replaces the other, while System
# Settings goes on showing them switched on.
#
# Runs after every Debug build. Silent and harmless when it has no business
# running: no /Applications to write to, on CI, or a Release build, which
# belongs to scripts/release.sh and must not touch the installed copy.
set -euo pipefail

SRC="${BUILT_PRODUCTS_DIR:-}/${WRAPPER_NAME:-Notchy.app}"
DEST="/Applications/${WRAPPER_NAME:-Notchy.app}"

[ "${CONFIGURATION:-Debug}" = "Debug" ] || exit 0
[ -z "${CI:-}" ]                       || exit 0
[ -d "$SRC" ]                          || exit 0
[ -w "$(dirname "$DEST")" ]            || { echo "note: $(dirname "$DEST") is not writable, leaving the installed copy alone"; exit 0; }

# shellcheck source=scripts/signing.sh
source "$(dirname "${BASH_SOURCE[0]}")/signing.sh"

# Stamped on the installed copy rather than at compile time: the build itself is
# shared between worktrees and must not be invalidated by a branch name, and a
# stamp is only ever asked about for the app somebody opened.
#
# Best-effort throughout. A missing git, a detached HEAD or a read-only plist
# must not fail a build that has already succeeded — `|| true` on the dirty
# check too, where head closing the pipe early would otherwise end the script.
BRANCH=$(git -C "$PROJECT_DIR/.." rev-parse --abbrev-ref HEAD 2>/dev/null || echo "?")
COMMIT=$(git -C "$PROJECT_DIR/.." rev-parse --short HEAD 2>/dev/null || echo "?")
DIRTY=$(git -C "$PROJECT_DIR/.." status --porcelain 2>/dev/null | head -1 || true)
[ -n "$DIRTY" ] && COMMIT="$COMMIT+"
BUILT_AT=$(date +"%d/%m %H:%M")

# Built beside the target and swapped in, rather than copied over the top: a
# half-written bundle is an app that launches to nothing, and the one being
# replaced may well be running right now.
stage() {
  rm -rf "$DEST.new" "$DEST.old"
  ditto "$SRC" "$DEST.new"

  # Xcode embeds a Swift package's framework — Sparkle — after every script
  # phase, this one included. So the first build in a fresh DerivedData, which
  # is every new worktree, copied a bundle without it, and that app died in
  # dyld before it drew anything ("Library not loaded:
  # @rpath/Sparkle.framework"), leaving the island gone and the previous build
  # nowhere. Later builds hid it: by then the product had kept Sparkle from the
  # build before. Take it from where Xcode takes it; if it cannot be found, keep
  # the installed copy rather than replace a working app with one that cannot
  # launch.
  if otool -L "$DEST.new/Contents/MacOS/"* 2>/dev/null | grep -q "@rpath/Sparkle.framework" \
     && [ ! -d "$DEST.new/Contents/Frameworks/Sparkle.framework" ]; then
    FW=$(ls -d "${BUILD_DIR%/Build/Products}"/SourcePackages/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-*/Sparkle.framework 2>/dev/null | head -1)
    if [ -n "$FW" ]; then
      mkdir -p "$DEST.new/Contents/Frameworks"
      ditto "$FW" "$DEST.new/Contents/Frameworks/Sparkle.framework"
    else
      rm -rf "$DEST.new"
      echo "warning: this build has no Sparkle.framework yet, so $DEST was left as it was — build once more to install it"
      return 1
    fi
  fi

  # Before signing, not after: the Info.plist is part of what a signature
  # seals, and a stamp added afterwards would break it.
  local plist="$DEST.new/Contents/Info.plist"
  /usr/libexec/PlistBuddy -c "Add :NotchyBuildBranch string $BRANCH" "$plist" 2>/dev/null \
    || /usr/libexec/PlistBuddy -c "Set :NotchyBuildBranch $BRANCH" "$plist" 2>/dev/null || true
  /usr/libexec/PlistBuddy -c "Add :NotchyBuildCommit string $COMMIT" "$plist" 2>/dev/null \
    || /usr/libexec/PlistBuddy -c "Set :NotchyBuildCommit $COMMIT" "$plist" 2>/dev/null || true

  # A test build wears it on its icon too: a "TESTE" band with when it was
  # built, in a colour that changes from one build to the next, so the Notchy
  # in the Dock, Launchpad or Spotlight says which build it is without opening
  # Settings. Before signing, like the stamp. The asset catalog's icon name
  # wins over the .icns, so it goes, and macOS draws the badged file instead.
  # Best-effort: a badge that cannot be drawn leaves the plain icon.
  local icns="$DEST.new/Contents/Resources/AppIcon.icns" badged
  if [ -f "$icns" ]; then
    badged=$(mktemp -d "${TMPDIR:-/tmp}/notchy-icon.XXXXXX")
    if xcrun swift "$(dirname "${BASH_SOURCE[0]}")/badge-test-icon.swift" \
         "$icns" "$badged/AppIcon.icns" "$BUILT_AT" "$COMMIT $BUILT_AT" >/dev/null 2>&1 \
       && [ -s "$badged/AppIcon.icns" ]; then
      cp "$badged/AppIcon.icns" "$icns"
      /usr/libexec/PlistBuddy -c "Delete :CFBundleIconName" "$plist" 2>/dev/null || true
    else
      echo "note: could not draw the test badge, so this build has the plain icon"
    fi
    rm -rf "$badged"
  fi
}

# Signed before the swap, so that the permissions Notchy was given still apply
# to this build: with the shared certificate when this Mac has it, ad-hoc
# otherwise. How, and why: scripts/signing.sh.
#
# A minute at most. codesign waits for as long as a Keychain dialog stays
# unanswered, and a build an agent started may have nobody at the screen.
#
# What it says is replayed with "error:" turned into "warning:". Xcode fails
# the whole build on any script output line that starts with "error:", and
# codesign writes some of those itself; nothing here may fail a build that
# has already worked.
sign_staged() {
  local log pid rc=0
  log=$(mktemp "${TMPDIR:-/tmp}/notchy-sign.XXXXXX")
  notchy_sign "$DEST.new" >"$log" 2>&1 &
  pid=$!
  for _ in $(seq 60); do kill -0 "$pid" 2>/dev/null || break; sleep 1; done
  if kill -0 "$pid" 2>/dev/null; then
    pkill -P "$pid" 2>/dev/null || true
    kill "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
    rc=124
  else
    wait "$pid" || rc=$?
  fi
  sed -e 's/^error:/warning:/' "$log"
  rm -f "$log"
  if [ "$rc" -eq 124 ]; then
    echo "warning: codesign was still waiting after a minute, most likely on a Keychain dialog. When it asks whether codesign may use the Notchy Code Signing key, enter the login password and choose Always Allow; the next build is signed."
  fi
  return "$rc"
}

stage || exit 0
if ! sign_staged; then
  # Xcode's own copy, as every build was installed before this signed
  # anything: a signing problem must not cost a build that worked. It loses
  # the permissions, and says so.
  echo "warning: $DEST is installed with only Xcode's ad-hoc signature this time — macOS will not apply the permissions Notchy was given until a build signed with the Notchy certificate replaces it"
  stage || exit 0
fi

[ -d "$DEST" ] && mv "$DEST" "$DEST.old"
mv "$DEST.new" "$DEST"
rm -rf "$DEST.old"

# Without this the first build after a fresh clone leaves an app Spotlight has
# never heard of, which is the whole problem this script exists to solve.
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
[ -x "$LSREGISTER" ] && "$LSREGISTER" -f "$DEST" 2>/dev/null || true
# …and Xcode's own copy, left in DerivedData, is forgotten: registered, it was
# one more Notchy in Launchpad and Spotlight beside the installed one, and with
# a few worktrees nobody could tell which icon opened the build under test.
# By its real path as well: DerivedData can be a link, and LaunchServices keeps
# the resolved one.
if [ -x "$LSREGISTER" ]; then
  "$LSREGISTER" -u "$SRC" 2>/dev/null || true
  REAL_SRC=$(cd "$SRC" 2>/dev/null && pwd -P) || REAL_SRC=""
  [ -n "$REAL_SRC" ] && [ "$REAL_SRC" != "$SRC" ] && { "$LSREGISTER" -u "$REAL_SRC" 2>/dev/null || true; }
fi

echo "installed $DEST ($BRANCH $COMMIT, signed $(notchy_signature_of "$DEST"))"
