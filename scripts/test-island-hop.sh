#!/usr/bin/env bash
# The island going from one display to another: it is that display's bar or tab
# at once, whatever was still folding, and never one display's shape at the
# other's spot (a full-width bar against the side, with a tab's buttons beside
# it). The swiftc suite renders the hop in a real window; the grep keeps the
# container on one watch for the display and the shape together.
set -euo pipefail
cd "$(dirname "$0")/.."

if grep -nE 'onChange\(of: state\.(screenGeometry|islandPlacement\.form|islandPlacement)\)' \
    NotchBuddy/Sources/App/IslandRootView.swift; then
  echo "✗ a watch on the display or the shape alone (above): both change in one go, so watch IslandStand"
  exit 1
fi

TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/coucou-island-hop.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
swiftc NotchBuddy/Sources/App/IslandMotion.swift \
    tests/IslandHopTests.swift -o "$TEST_DIR/island-hop-tests"
"$TEST_DIR/island-hop-tests"
