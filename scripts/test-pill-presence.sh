#!/usr/bin/env bash
# Who sleeps: a mascot nobody is using.
#
# Now Playing with nothing playing, a message service that cannot be reached,
# the Notifications queue when nothing feeds it. The rule is one pure file, so
# it is proved here rather than by watching the island — which cannot be
# driven from a script on this Mac, and where "he looked asleep to me" is not
# a result.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/coucou-pill-presence.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
BIN="$TEST_DIR/pill-presence-tests"
swiftc NotchBuddy/Sources/App/PillPresence.swift \
    tests/PillPresenceTests.swift -o "$BIN"
"$BIN"

# The Windows and Linux island sleeps by the same rule, and two hand-kept
# copies of a rule drift. The table is checked in, so a change to the Swift
# answers shows up in review: a dump that differs from it is a failure.
# Regenerate it with the command below and read the diff before committing.
FIXTURE=tests/fixtures/pill-presence.tsv
"$BIN" --dump > "$TEST_DIR/swift-presence.tsv"
if ! diff -u "$FIXTURE" "$TEST_DIR/swift-presence.tsv" > "$TEST_DIR/fixture.diff"; then
    head -40 "$TEST_DIR/fixture.diff"
    echo ""
    echo "  ✗ $FIXTURE is stale. Regenerate it:"
    echo "    swiftc NotchBuddy/Sources/App/PillPresence.swift tests/PillPresenceTests.swift -o /tmp/p && /tmp/p --dump > $FIXTURE"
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
TABLE="$FIXTURE" node --no-warnings --experimental-strip-types tests/pill-presence-parity.ts
