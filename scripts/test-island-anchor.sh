#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/coucou-island-anchor.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
BIN="$TEST_DIR/island-anchor-tests"
swiftc NotchBuddy/Sources/App/IslandAnchor.swift \
    tests/IslandAnchorTests.swift -o "$BIN"
"$BIN"

# The TypeScript and Rust twins must agree, value for value. Three hand-kept
# ports of the same rules drift silently otherwise, and here that means Rust
# putting the window somewhere the page is not drawing the island.
#
# The table is checked in, so Rust's tests can read it with include_str! and
# so a change to the Swift answers shows up in review. A dump that differs
# from it is a failure: regenerate it with the command below and look at the
# diff before committing it.
FIXTURE=tests/fixtures/island-anchor.tsv
"$BIN" --dump > "$TEST_DIR/swift-anchor.tsv"
if ! diff -u "$FIXTURE" "$TEST_DIR/swift-anchor.tsv" > "$TEST_DIR/fixture.diff"; then
    head -40 "$TEST_DIR/fixture.diff"
    echo ""
    echo "  ✗ $FIXTURE is stale. Regenerate it:"
    echo "    swiftc NotchBuddy/Sources/App/IslandAnchor.swift tests/IslandAnchorTests.swift -o /tmp/a && /tmp/a --dump > $FIXTURE"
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
TABLE="$FIXTURE" node --no-warnings --experimental-strip-types tests/island-anchor-parity.ts
