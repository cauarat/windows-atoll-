#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/coucou-drag-tour.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
BIN="$TEST_DIR/drag-tour-tests"
swiftc NotchBuddy/Sources/App/IslandAnchor.swift NotchBuddy/Sources/App/DragTourScript.swift \
    NotchBuddy/Sources/App/SendGlowMotion.swift NotchBuddy/Sources/App/IslandDisplays.swift \
    tests/DragTourTests.swift -o "$BIN"
"$BIN"
