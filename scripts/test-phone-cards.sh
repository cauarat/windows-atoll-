#!/usr/bin/env bash
# What the Mac says about its services, read by the iPhone.
#
# The phone link's two ends are written apart: PhoneLinkServices.swift makes the lines, ios/Notchy/Link reads them.
# A field renamed on one side alone fails nothing there and leaves a Mochi without its hat, or a message without its
# sender, on the other. So the very lines the Mac sends go through the very parser the iPhone has. Both are plain
# Foundation; the iPhone's drawing is not compiled.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/notchy-phone-cards.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
APP=NotchBuddy/Sources/App
swiftc -swift-version 6 -strict-concurrency=complete \
    $APP/PhoneLink/PhoneLinkProtocol.swift $APP/PhoneLink/PhoneLinkServices.swift $APP/PillPresence.swift \
    $APP/MessageSource.swift $APP/AgendaRules.swift $APP/HomeContent.swift $APP/IslandTypes.swift $APP/IslandScreenGeometry.swift \
    $APP/EyeShape.swift $APP/MochiCharacter.swift $APP/MochiShape.swift \
    ios/Notchy/Link/LinkMessages.swift ios/Notchy/Link/IslandCards.swift \
    tests/PhoneCardsTests.swift -o "$TEST_DIR/phone-cards-tests"
"$TEST_DIR/phone-cards-tests"
