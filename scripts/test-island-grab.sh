#!/usr/bin/env bash
# Picking the island up: where a press can start it, when a press becomes a
# drag, and the island staying shut under the hand that just put it down.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/coucou-island-grab.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
swiftc NotchBuddy/Sources/App/IslandGrab.swift \
    tests/IslandGrabTests.swift -o "$TEST_DIR/island-grab-tests"
"$TEST_DIR/island-grab-tests"

# The TypeScript twin answers the same cases. Node 22.6+ for
# --experimental-strip-types. Loudly skipped rather than silently passed: a
# check that quietly stops running is worse than none.
NODE_MAJOR="$(node --version 2>/dev/null | sed 's/^v\([0-9]*\).*/\1/')"
if [ -z "${NODE_MAJOR:-}" ] || [ "$NODE_MAJOR" -lt 22 ]; then
    echo ""
    echo "  ! node 22+ not found — the TypeScript half of this suite did NOT run."
    exit 1
fi
node --no-warnings --experimental-strip-types tests/island-grab.ts
