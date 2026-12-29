#!/usr/bin/env bash
# How fast a received voice message is heard: 1x, 1.5x, 2x and round again, on
# the Mac, Windows and Linux alike.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/coucou-voice-speed.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
BIN="$TEST_DIR/voice-speed-tests"
swiftc NotchBuddy/Sources/App/MessageSource.swift \
    NotchBuddy/Sources/App/ReplyAttachment.swift \
    tests/VoiceSpeedTests.swift -o "$BIN"
"$BIN"
"$BIN" --dump > "$TEST_DIR/swift-voice-speed.tsv"

# Node 22.6+ for --experimental-strip-types. Loudly skipped rather than
# silently passed: a check that quietly stops running is worse than none.
NODE_MAJOR="$(node --version 2>/dev/null | sed 's/^v\([0-9]*\).*/\1/')"
if [ -z "${NODE_MAJOR:-}" ] || [ "$NODE_MAJOR" -lt 22 ]; then
    echo ""
    echo "  ! node 22+ not found — the TypeScript half of this suite did NOT run."
    exit 1
fi
TABLE="$TEST_DIR/swift-voice-speed.tsv" node --no-warnings --experimental-strip-types tests/voice-speed-parity.ts
