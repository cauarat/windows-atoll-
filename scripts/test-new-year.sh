#!/bin/bash
# When the turn of the year is shown, and what is on it at any instant.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT
swiftc -swift-version 6 NotchBuddy/Sources/App/NewYearRules.swift NotchBuddy/Sources/App/RecapRules.swift \
    tests/NewYearTests.swift -o "$OUT/new-year"
"$OUT/new-year"
