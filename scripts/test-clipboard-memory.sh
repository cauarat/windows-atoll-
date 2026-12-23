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

# The manager's page on Windows and Linux, by the same fixture. Loudly failed
# rather than skipped: a check that quietly stops running is worse than none.
NODE_MAJOR="$(node --version 2>/dev/null | sed 's/^v\([0-9]*\).*/\1/')"
if [ -z "${NODE_MAJOR:-}" ] || [ "$NODE_MAJOR" -lt 22 ]; then
    echo "  ! node 22+ not found — the TypeScript half of this suite did NOT run."
    exit 1
fi
node --no-warnings --experimental-strip-types tests/clipboard-memory-parity.ts
