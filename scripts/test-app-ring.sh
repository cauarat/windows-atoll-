#!/usr/bin/env bash
# The app ring's rules: catalogue, geometry, the Dock's plist, what is on the
# ring in which order, the gesture machine (against
# tests/fixtures/app-ring/gesture.json), the button gate, the keyboard and the
# Accessibility card. Pure code only — no panel, tap or permission.
#
# `bash scripts/test-app-ring.sh --dump catalog|geometry` prints the tables the
# Windows twin is compared against.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/notchy-app-ring.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
R=NotchBuddy/Sources/App/Radial
swiftc -swift-version 6 \
    "$R/AppRingCatalog.swift" \
    "$R/AppRingGeometry.swift" \
    "$R/AppRingDockPlist.swift" \
    "$R/AppRingItems.swift" \
    "$R/AppRingTrigger.swift" \
    "$R/AppRingNavigator.swift" \
    "$R/AppRingAccessPolicy.swift" \
    "$R/RadialAction.swift" \
    "$R/AppRingMascots.swift" \
    NotchBuddy/Sources/App/PillPresence.swift \
    tests/AppRingTests.swift -o "$TEST_DIR/app-ring-tests"
"$TEST_DIR/app-ring-tests" "$@"

# A table was asked for: that is all this run is.
[ "$#" -eq 0 ] || exit 0

# What each mascot fans out into is a table the Windows and Linux ring has to
# answer the same way. It is checked in, so a change to the Swift answers shows
# up in review: a dump that differs from it is a failure. Regenerate it with
# the command below and read the diff before committing.
FIXTURE=tests/fixtures/app-ring/mascots.tsv
"$TEST_DIR/app-ring-tests" --dump mascots > "$TEST_DIR/mascots.tsv"
if ! diff -u "$FIXTURE" "$TEST_DIR/mascots.tsv" > "$TEST_DIR/fixture.diff"; then
    head -40 "$TEST_DIR/fixture.diff"
    echo ""
    echo "  ✗ $FIXTURE is stale. Regenerate it:"
    echo "    bash scripts/test-app-ring.sh --dump mascots > $FIXTURE"
    exit 1
fi
echo "  ✓ $FIXTURE is what the rules answer today"
