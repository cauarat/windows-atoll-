#!/usr/bin/env bash
# A received voice message plays whole on the Mac and jumps where it is told:
# WhatsApp's Ogg and a browser's WebM alike, decoded once from start to end.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/coucou-voice-audio.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
BIN="$TEST_DIR/voice-audio-tests"
swiftc NotchBuddy/Sources/App/VoiceAudio.swift tests/VoiceAudioTests.swift -o "$BIN"
# A temporary folder of its own, so what is left behind can be looked for.
TMPDIR="$TEST_DIR/" "$BIN" tests/fixtures/voice
