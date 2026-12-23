#!/usr/bin/env bash
# The emoji under a message card's reply bar: every one is there and named in
# the three languages, and a word finds the same ones on Windows and Linux as
# on the Mac.
#
# Run from the repository's root, since both halves read shared/emojis.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/notchy-emoji.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
BIN="$TEST_DIR/emoji-tests"
swiftc -O NotchBuddy/Sources/App/EmojiCatalog.swift tests/EmojiCatalogTests.swift -o "$BIN"
"$BIN"

# The TypeScript twin must find what Swift finds, in the same order.
"$BIN" --dump > "$TEST_DIR/swift-emoji.tsv"

# Node 22.6+ for --experimental-strip-types. Loudly skipped rather than
# silently passed: a check that quietly stops running is worse than none.
NODE_MAJOR="$(node --version 2>/dev/null | sed 's/^v\([0-9]*\).*/\1/')"
if [ -z "${NODE_MAJOR:-}" ] || [ "$NODE_MAJOR" -lt 22 ]; then
    echo ""
    echo "  ! node 22+ not found — the TypeScript half of this suite did NOT run."
    exit 1
fi
TABLE="$TEST_DIR/swift-emoji.tsv" node --no-warnings --experimental-strip-types tests/emoji-parity.ts
