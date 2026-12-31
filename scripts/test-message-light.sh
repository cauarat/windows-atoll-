#!/usr/bin/env bash
# The light around the island while a message waits on it: when it is lit, what
# colour it is, and where along the edge of the screen it fades.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/coucou-message-light.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
APP=NotchBuddy/Sources/App
swiftc "$APP/SendGlowMotion.swift" "$APP/TimerLightMotion.swift" "$APP/MessageLightMotion.swift" \
    tests/MessageLightTests.swift -o "$TEST_DIR/message-light-tests"
"$TEST_DIR/message-light-tests"
