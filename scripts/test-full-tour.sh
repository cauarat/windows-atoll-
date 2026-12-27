#!/usr/bin/env bash
# The whole of the walkthrough: its steps, its words, its clock, its hand and
# the guard that keeps the made-up day apart from the real one.
set -euo pipefail
cd "$(dirname "$0")/.."
NODE_MAJOR="$(node --version 2>/dev/null | sed 's/^v\([0-9]*\).*/\1/')"
if [ -z "${NODE_MAJOR:-}" ] || [ "$NODE_MAJOR" -lt 22 ]; then
    echo "  ! node 22+ not found — this suite did NOT run."
    exit 1
fi
node --no-warnings --experimental-strip-types --import ./tests/extensionless.mjs tests/full-tour.ts
