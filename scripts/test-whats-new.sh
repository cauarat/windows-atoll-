#!/usr/bin/env bash
# What each version has to show, and when Notchy brings it up himself: the
# Swift rules, then the TypeScript ones, on the same cases.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/coucou-whats-new.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
swiftc -parse-as-library NotchBuddy/Sources/App/WhatsNewRules.swift tests/WhatsNewTests.swift -o "$TEST_DIR/whats-new"
"$TEST_DIR/whats-new"

NODE_MAJOR="$(node --version 2>/dev/null | sed 's/^v\([0-9]*\).*/\1/')"
if [ -z "${NODE_MAJOR:-}" ] || [ "$NODE_MAJOR" -lt 22 ]; then
    echo ""
    echo "  ! node 22+ not found — the TypeScript half of this suite did NOT run."
    exit 1
fi
node --no-warnings --experimental-strip-types --import ./tests/extensionless.mjs tests/whats-new-parity.ts
