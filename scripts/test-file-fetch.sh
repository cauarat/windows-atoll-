#!/usr/bin/env bash
# Fetching a file from Finder with a card open to write to somebody: when the
# card waits, when a drag of files brings it back, and when it goes again.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/notchy-file-fetch.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
swiftc NotchBuddy/Sources/App/FileFetch.swift tests/FileFetchTests.swift -o "$TEST_DIR/file-fetch-tests"
"$TEST_DIR/file-fetch-tests"
