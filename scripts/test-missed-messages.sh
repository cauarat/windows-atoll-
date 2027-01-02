#!/usr/bin/env bash
# What came while Notchy was closed, the Mac asleep or the network down: how
# far back to ask, and which of what is found is still waiting.
#
# The rules are pure on purpose: a wrong one either loses a voice message for
# good or announces last week's again, and neither shows against a live server.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/coucou-missed-messages.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
swiftc NotchBuddy/Sources/App/MissedMessages.swift \
    tests/MissedMessagesTests.swift -o "$TEST_DIR/missed-messages-tests"
"$TEST_DIR/missed-messages-tests"
