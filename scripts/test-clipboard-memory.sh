#!/usr/bin/env bash
# The Clipboard Manager's Memory: phrases kept to be copied again. Against
# tests/fixtures/clipboard-memory.json, which the Tauri twin reads too.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/notchy-clipboard-memory.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
swiftc -swift-version 6 NotchBuddy/Sources/App/ClipboardMemory.swift \
    tests/ClipboardMemoryTests.swift -o "$TEST_DIR/clipboard-memory-tests"
"$TEST_DIR/clipboard-memory-tests"
