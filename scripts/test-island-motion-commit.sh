#!/usr/bin/env bash
# The island's mode changes through IslandMotion.animate(_:committing:_:), never
# a plain withAnimation: callers go on changing AppState in the same turn, and
# a plain one let SwiftUI build the cards the opening inserts from the values
# before that change (Home drawn inside the "New message" list). The swiftc
# suite renders the shape in a real window; the grep keeps the call sites on it.
set -euo pipefail
cd "$(dirname "$0")/.."

if grep -rnE 'withAnimation\([^{]*\{[[:space:]]*(self\.)?state\.mode[[:space:]]*=' NotchBuddy/Sources/App; then
  echo "✗ a plain withAnimation around a change to state.mode (above): use IslandMotion.animate(_:committing:_:)"
  exit 1
fi

TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/coucou-island-motion-commit.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
swiftc NotchBuddy/Sources/App/IslandMotion.swift \
    tests/IslandMotionCommitTests.swift -o "$TEST_DIR/island-motion-commit-tests"
"$TEST_DIR/island-motion-commit-tests"
