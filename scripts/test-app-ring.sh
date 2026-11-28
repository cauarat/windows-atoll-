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
    tests/AppRingTests.swift -o "$TEST_DIR/app-ring-tests"
"$TEST_DIR/app-ring-tests" "$@"
