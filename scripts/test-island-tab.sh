#!/usr/bin/env bash
# The docked tab's geometry: how tall it is for what it holds, where each slot
# sits, the outline's shoulders, the handle's arc, and where the picker opens.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/coucou-island-tab.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
BIN="$TEST_DIR/island-tab-tests"
swiftc NotchBuddy/Sources/App/IslandTabLayout.swift \
    NotchBuddy/Sources/App/IslandAnchor.swift \
    NotchBuddy/Sources/App/IslandGrab.swift \
    tests/IslandTabLayoutTests.swift -o "$BIN"
"$BIN"

# The TypeScript and Rust twins must agree, value for value: the page draws the
# tab from tab.ts and Rust sizes its window from tab.rs, and a number that
# drifts on one side is a tab drawn past its window. The table is checked in
# so the Rust tests can read it with include_str! and so a change shows in
# review; a dump that differs from it is a failure.
FIXTURE=tests/fixtures/island-tab.tsv
"$BIN" --dump > "$TEST_DIR/swift-tab.tsv"
if ! diff -u "$FIXTURE" "$TEST_DIR/swift-tab.tsv" > "$TEST_DIR/fixture.diff"; then
    head -40 "$TEST_DIR/fixture.diff"
    echo ""
    echo "  ✗ $FIXTURE is stale. Regenerate it:"
    echo "    swiftc NotchBuddy/Sources/App/IslandTabLayout.swift NotchBuddy/Sources/App/IslandAnchor.swift NotchBuddy/Sources/App/IslandGrab.swift tests/IslandTabLayoutTests.swift -o /tmp/t && /tmp/t --dump > $FIXTURE"
    exit 1
fi

# Node 22.6+ for --experimental-strip-types. Loudly skipped rather than
# silently passed: a check that quietly stops running is worse than none.
NODE_MAJOR="$(node --version 2>/dev/null | sed 's/^v\([0-9]*\).*/\1/')"
if [ -z "${NODE_MAJOR:-}" ] || [ "$NODE_MAJOR" -lt 22 ]; then
    echo ""
    echo "  ! node 22+ not found — the TypeScript half of this suite did NOT run."
    exit 1
fi
# layout.ts imports its neighbours without an extension, as Vite allows and
# Node does not; tests/extensionless.mjs teaches Node to.
TABLE="$FIXTURE" node --no-warnings --experimental-strip-types \
    --import ./tests/extensionless.mjs tests/island-tab.ts
