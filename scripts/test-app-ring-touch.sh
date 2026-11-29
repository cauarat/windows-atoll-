#!/usr/bin/env bash
# Three fingers on the Mac trackpad: the tap recogniser, the three-finger
# click's finger count, the frames the watcher refuses, which devices are
# trackpads, and what the setting does next to macOS's own three-finger drag
# and Look up. Pure code only — no MultitouchSupport, no tap.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/notchy-app-ring-touch.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
R=NotchBuddy/Sources/App/Radial
swiftc -swift-version 6 \
    "$R/AppRingCatalog.swift" \
    "$R/AppRingTouch.swift" \
    tests/AppRingTouchTests.swift -o "$TEST_DIR/app-ring-touch-tests"
"$TEST_DIR/app-ring-touch-tests" "$@"
