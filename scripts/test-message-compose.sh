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
