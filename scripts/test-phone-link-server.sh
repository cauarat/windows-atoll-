#!/usr/bin/env bash
# The Mac's end of a phone's connection, over real TLS on loopback (tests/PhoneLinkServerTests.swift): a phone that
# comes and goes, one whose pairing was replaced, one that only looks for the Mac, one that was unpaired. Whatever
# way a connection ends, the Mac keeps no socket of it.
#
# No Keychain, nothing announced on the network, and a port the system picks, so it runs beside a Notchy in use.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/notchy-phone-link-server.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
LINK=NotchBuddy/Sources/App/PhoneLink
swiftc -swift-version 6 -strict-concurrency=complete \
    $LINK/PhoneLinkProtocol.swift $LINK/PhoneLinkAdmission.swift $LINK/PhoneLinkHub.swift $LINK/PhoneLinkServices.swift \
    NotchBuddy/Sources/App/PillPresence.swift $LINK/PhoneLinkIdentity.swift $LINK/PhoneLinkKeychain.swift \
    $LINK/PhoneLinkServer.swift tests/PhoneLinkServerTests.swift -o "$TEST_DIR/phone-link-server-tests"
"$TEST_DIR/phone-link-server-tests"
