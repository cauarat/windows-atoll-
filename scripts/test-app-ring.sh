#!/usr/bin/env bash
# The app ring's rules: catalogue, geometry, the Dock's plist, what is on the
# ring in which order, the gesture machine (against
# tests/fixtures/app-ring/gesture.json), the button gate, the keyboard and the
# Accessibility card. Pure code only — no panel, tap or permission.
#
# `bash scripts/test-app-ring.sh --dump catalog|geometry|actions|mascots|windows` prints
# the tables the Windows twin is compared against.
# `--fill items` prints tests/fixtures/app-ring/items.json again with every
# composition as the Mac answers it today; Rust runs the same file.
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
    "$R/AppRingWindows.swift" \
    NotchBuddy/Sources/App/PillPresence.swift \
    tests/AppRingTests.swift -o "$TEST_DIR/app-ring-tests"
"$TEST_DIR/app-ring-tests" "$@"

# A table was asked for: that is all this run is.
[ "$#" -eq 0 ] || exit 0

# The ring's tables are what the Windows and Linux ring has to answer the same
# way: its numbers, where every slot sits, the Notchy slot's actions and what
# each mascot fans out into. They are checked in, so a change to the Swift
# answers shows up in review and Rust can read them with include_str!: a dump
# that differs from its table is a failure. Regenerate it with the command
# printed below and read the diff before committing.
FIXTURES=tests/fixtures/app-ring
for table in catalog geometry actions mascots windows; do
    "$TEST_DIR/app-ring-tests" --dump "$table" > "$TEST_DIR/$table.tsv"
    if ! diff -u "$FIXTURES/$table.tsv" "$TEST_DIR/$table.tsv" > "$TEST_DIR/fixture.diff"; then
        head -40 "$TEST_DIR/fixture.diff"
        echo ""
        echo "  ✗ $FIXTURES/$table.tsv is stale. Regenerate it:"
        echo "    bash scripts/test-app-ring.sh --dump $table > $FIXTURES/$table.tsv"
        exit 1
    fi
done
echo "  ✓ $FIXTURES/{catalog,geometry,actions,mascots,windows}.tsv are what the rules answer today"

# The TypeScript twins must agree, row for row.
#
# Node 22.6+ for --experimental-strip-types. Loudly skipped rather than
# silently passed: a check that quietly stops running is worse than none.
NODE_MAJOR="$(node --version 2>/dev/null | sed 's/^v\([0-9]*\).*/\1/')"
if [ -z "${NODE_MAJOR:-}" ] || [ "$NODE_MAJOR" -lt 22 ]; then
    echo ""
    echo "  ! node 22+ not found — the TypeScript half of this suite did NOT run."
    exit 1
fi
echo ""
echo "Windows and Linux twins (windows/src/core/appRing)"
# The twins import each other the way the bundler lets them, without an
# extension; tests/extensionless.mjs teaches Node's resolver the same.
DIR="$FIXTURES" node --no-warnings --experimental-strip-types \
    --import ./tests/extensionless.mjs tests/app-ring-parity.ts
