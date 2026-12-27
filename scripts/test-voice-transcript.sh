#!/usr/bin/env bash
# A voice message always shows its player and something to read under it: the
# words, that they are coming, that nobody speaks, or a way to try again.
#
# Which of those it is, what a service's late answer may change, and how often
# a failed transcript is tried again are one table in Swift and one in
# TypeScript. This holds both to the same answers, so the card reads the same
# on a Mac, on Windows and on Linux.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/coucou-voice-transcript.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
BIN="$TEST_DIR/voice-transcript-tests"
swiftc NotchBuddy/Sources/App/InboxAudio.swift tests/VoiceTranscriptTests.swift -o "$BIN"
"$BIN"

# The TypeScript twin must agree, answer for answer.
"$BIN" --dump > "$TEST_DIR/swift-voice-transcript.tsv"

# Node 22.6+ for --experimental-strip-types. Loudly skipped rather than
# silently passed: a check that quietly stops running is worse than none.
NODE_MAJOR="$(node --version 2>/dev/null | sed 's/^v\([0-9]*\).*/\1/')"
if [ -z "${NODE_MAJOR:-}" ] || [ "$NODE_MAJOR" -lt 22 ]; then
    echo ""
    echo "  ! node 22+ not found — the TypeScript half of this suite did NOT run."
    exit 1
fi
TABLE="$TEST_DIR/swift-voice-transcript.tsv" node --no-warnings --experimental-strip-types tests/voice-transcript-parity.ts

# From the message arriving to what stands under its player, with services and
# engines that fail in every way they can.
node --no-warnings --experimental-strip-types --import ./tests/extensionless.mjs tests/voice-queue.ts
