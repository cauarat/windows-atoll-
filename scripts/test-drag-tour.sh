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

# The same steps on a PC. Loudly skipped rather than silently passed.
NODE_MAJOR="$(node --version 2>/dev/null | sed 's/^v\([0-9]*\).*/\1/')"
if [ -z "${NODE_MAJOR:-}" ] || [ "$NODE_MAJOR" -lt 22 ]; then
    echo ""
    echo "  ! node 22+ not found — the PC half of the walkthrough did NOT run."
    exit 1
fi
node --no-warnings --experimental-strip-types --import ./tests/extensionless.mjs tests/drag-tour-parity.ts
