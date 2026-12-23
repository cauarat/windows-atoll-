#!/usr/bin/env bash
# What becomes a Jarvis notice, when, and about whom. No network, no app.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/coucou-jarvis-rules.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
swiftc -swift-version 6 NotchBuddy/Sources/App/{JarvisRules,JarvisBoard}.swift tests/{JarvisRules,JarvisBoard}Tests.swift -o "$TEST_DIR/t"
"$TEST_DIR/t"

# The Windows and Linux side, over the same scenes.
NODE_MAJOR="$(node --version 2>/dev/null | sed 's/^v\([0-9]*\).*/\1/')"
if [ -z "${NODE_MAJOR:-}" ] || [ "$NODE_MAJOR" -lt 22 ]; then
  echo ""
  echo "  ! node 22+ not found — the TypeScript half of the Jarvis rules did NOT run."
  exit 1
fi
for half in rules board permit; do
  node --no-warnings --experimental-strip-types --import ./tests/extensionless.mjs "tests/jarvis-$half.ts"
done
