#!/usr/bin/env bash
# A voice message is written down in the language that is spoken in it, and not
# in the one the app or the Mac happens to be in. Asked for English, the
# recognizer writes English-looking nonsense for a customer's Portuguese and
# says nothing about it.
set -euo pipefail
cd "$(dirname "$0")/.."
BIN="$(mktemp -d "${TMPDIR:-/tmp}/coucou-spoken-language.XXXXXX")/spoken-language-tests"
trap 'rm -rf "$(dirname "$BIN")"' EXIT
swiftc -swift-version 6 NotchBuddy/Sources/App/SpokenLanguage.swift tests/SpokenLanguageTests.swift -o "$BIN"
"$BIN"
