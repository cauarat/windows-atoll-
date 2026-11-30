#!/usr/bin/env bash
# Writing to somebody new: who the recent people are, what a face without a
# picture shows, who answers to what was typed.
#
# The clients themselves need a server; these are the rules they hand their
# answers to, proved without one.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/notchy-message-compose.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
swiftc NotchBuddy/Sources/App/MessageCompose.swift \
    NotchBuddy/Sources/App/MessageSource.swift \
    tests/MessageComposeTests.swift -o "$TEST_DIR/message-compose-tests"
"$TEST_DIR/message-compose-tests"

# The page's half of the same rules (windows/src/core/compose.ts), asked the
# same questions. Node 22.6+ for --experimental-strip-types. Loudly skipped
# rather than silently passed: a check that quietly stops running is worse
# than none.
NODE_MAJOR="$(node --version 2>/dev/null | sed 's/^v\([0-9]*\).*/\1/')"
if [ -z "${NODE_MAJOR:-}" ] || [ "$NODE_MAJOR" -lt 22 ]; then
    echo ""
    echo "  ! node 22+ not found — the TypeScript half of this suite did NOT run."
    exit 1
fi
node --no-warnings --experimental-strip-types tests/compose-rules.ts
