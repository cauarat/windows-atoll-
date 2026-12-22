#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/coucou-jarvis-look.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
BIN="$TEST_DIR/jarvis-look-tests"
swiftc -swift-version 6 NotchBuddy/Sources/App/EyeShape.swift \
    NotchBuddy/Sources/App/MochiShape.swift \
    NotchBuddy/Sources/App/MochiCharacter.swift \
    NotchBuddy/Sources/App/JarvisLook.swift \
    tests/JarvisLookTests.swift -o "$BIN"
"$BIN"
