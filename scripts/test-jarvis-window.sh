#!/usr/bin/env bash
# Which browser tab is Jarvis's, when he runs on another machine. No browser is started.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/coucou-jarvis-window.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
swiftc -swift-version 6 NotchBuddy/Sources/App/JarvisWindow.swift tests/JarvisWindowTests.swift -o "$TEST_DIR/t"
"$TEST_DIR/t"
