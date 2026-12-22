#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/coucou-island-mitosis.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
swiftc NotchBuddy/Sources/App/IslandMitosisMotion.swift \
    tests/IslandMitosisTests.swift -o "$TEST_DIR/island-mitosis-tests"
"$TEST_DIR/island-mitosis-tests"

# The TypeScript port reads the same table.
FIXTURE=tests/fixtures/island-mitosis.tsv
"$TEST_DIR/island-mitosis-tests" --dump > "$TEST_DIR/mitosis.tsv"
if ! diff -u "$FIXTURE" "$TEST_DIR/mitosis.tsv" > "$TEST_DIR/fixture.diff"; then
    head -40 "$TEST_DIR/fixture.diff"
    echo ""
    echo "  ✗ $FIXTURE is stale. Regenerate it:"
    echo "    swiftc NotchBuddy/Sources/App/IslandMitosisMotion.swift tests/IslandMitosisTests.swift -o /tmp/d && /tmp/d --dump > $FIXTURE"
    exit 1
fi

NODE_MAJOR="$(node --version 2>/dev/null | sed 's/^v\([0-9]*\).*/\1/')"
if [ -z "${NODE_MAJOR:-}" ] || [ "$NODE_MAJOR" -lt 22 ]; then
    echo ""
    echo "  ! node 22+ not found — the TypeScript half of this suite did NOT run."
    exit 1
fi
TABLE="$FIXTURE" node --no-warnings --experimental-strip-types tests/island-mitosis-parity.ts
