#!/usr/bin/env bash
# The turn of the year on Windows and Linux (windows/src/core/newYear.ts). The
# Mac's rules are test-new-year.sh.
set -euo pipefail
cd "$(dirname "$0")/.."
# Node 22.6+ for --experimental-strip-types. Loudly skipped rather than
# silently passed: a check that quietly stops running is worse than none.
NODE_MAJOR="$(node --version 2>/dev/null | sed 's/^v\([0-9]*\).*/\1/')"
if [ -z "${NODE_MAJOR:-}" ] || [ "$NODE_MAJOR" -lt 22 ]; then
    echo "  ! node 22+ not found — this suite did NOT run."
    exit 1
fi
TZ=America/Sao_Paulo node --no-warnings --experimental-strip-types \
    --import ./tests/extensionless.mjs tests/new-year-windows.ts
