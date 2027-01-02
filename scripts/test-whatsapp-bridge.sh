#!/usr/bin/env bash
# The WhatsApp Web bridge, against a page made of cardboard: voice messages,
# their sound, and what came while nobody was listening.
set -euo pipefail
cd "$(dirname "$0")/.."
if ! command -v node >/dev/null 2>&1; then
    echo "  – node is not installed: the bridge was not run"
    exit 0
fi
node tests/whatsapp-bridge.mjs
