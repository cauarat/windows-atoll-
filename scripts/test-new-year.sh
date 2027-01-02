#!/bin/bash
# When the turn of the year is shown, what is on it at any instant, and what is heard.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT
swiftc -O -swift-version 6 NotchBuddy/Sources/App/NewYearRules.swift NotchBuddy/Sources/App/NewYearSoundRules.swift \
    NotchBuddy/Sources/App/RecapRules.swift tests/NewYearTests.swift -o "$OUT/new-year"
"$OUT/new-year"
