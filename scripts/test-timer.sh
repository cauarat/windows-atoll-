#!/usr/bin/env bash
# The timer: its figures, its wheels, the light around the island, its alarm —
# and the seventeen sounds themselves, which are read as they ship.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/coucou-timer.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
APP=NotchBuddy/Sources/App
swiftc -O "$APP/TimerLightMotion.swift" "$APP/TimerFace.swift" "$APP/AlarmMix.swift" "$APP/AlarmSound.swift" \
    tests/TimerTests.swift -o "$TEST_DIR/timer-tests"
"$TEST_DIR/timer-tests"

# The TypeScript port reads the same tables.
FIXTURES=tests/fixtures
stale=0
for pair in light:timer-light face:timer-face mix:alarm-mix; do
    table="${pair%%:*}" file="$FIXTURES/${pair#*:}.tsv"
    "$TEST_DIR/timer-tests" --dump "$table" > "$TEST_DIR/$table.tsv"
    [ "${1:-}" = "--write" ] && cp "$TEST_DIR/$table.tsv" "$file"
    if ! diff -u "$file" "$TEST_DIR/$table.tsv" > "$TEST_DIR/fixture.diff"; then
        head -20 "$TEST_DIR/fixture.diff" | cut -c1-200
        echo ""
        echo "  ✗ $file is stale. Regenerate it: bash scripts/test-timer.sh --write"
        stale=1
    fi
done
[ "$stale" = 0 ] || exit 1
"$TEST_DIR/timer-tests" --dump sounds > "$TEST_DIR/sounds.tsv"

NODE_MAJOR="$(node --version 2>/dev/null | sed 's/^v\([0-9]*\).*/\1/')"
if [ -z "${NODE_MAJOR:-}" ] || [ "$NODE_MAJOR" -lt 22 ]; then
    echo ""
    echo "  ! node 22+ not found — the TypeScript half of this suite did NOT run."
    exit 1
fi
LIGHT_TABLE="$FIXTURES/timer-light.tsv" FACE_TABLE="$FIXTURES/timer-face.tsv" MIX_TABLE="$FIXTURES/alarm-mix.tsv" \
    SOUND_TABLE="$TEST_DIR/sounds.tsv" node --no-warnings --experimental-strip-types tests/timer-parity.ts
