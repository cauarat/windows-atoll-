#!/usr/bin/env bash
# One card for every service, whichever way the message is going.
#
# The card a message arrives on got a new bar (the paper plane, the row of
# emoji, a click on the name) and the card for writing to somebody, which has
# its own file on both platforms, kept the old one. It looked as if Ato had been
# left on an older version, because Ato's people are mostly written to first.
#
# The bar and the name are one piece on each side now. What a compiler cannot
# say is that both cards still use it, so this reads the source: a card that
# grows a bar of its own fails here, and so does one that treats a service apart.
set -euo pipefail
cd "$(dirname "$0")/.."

FAILURES=0
say() { if [ "$1" = 0 ]; then echo "  ✓ $2"; else echo "  ✗ $2"; FAILURES=$((FAILURES + 1)); fi; }

# The code without its comments, so a sentence about a piece is not a use of it.
code() { sed -E 's@^[[:space:]]*(//|/?\*).*$@@; s@[[:space:]]//[[:space:]].*$@@' "$1"; }
has() { if grep -Eq "$2" <<<"$1"; then say 0 "$3"; else say 1 "$3"; fi; }
hasNot() { if grep -Eq "$2" <<<"$1"; then say 1 "$3"; else say 0 "$3"; fi; }

SERVICE='\.(ato|mattermost|whatsapp)\b|"(ato|mattermost|whatsapp)"'

echo ""
echo "The Mac: the card a message arrives on, and the one for writing to somebody"
APP=NotchBuddy/Sources/App
ARRIVES="$(code "$APP/MessageReplySection.swift")"
# The direct card alone: the "New message" list, WhatsApp's own way in, is
# another card in the same file.
WRITES="$(code "$APP/MessageComposeView.swift" | sed -n '/^struct DirectMessageView/,/^}/p')"
[ -n "$WRITES" ] || say 1 "DirectMessageView is where this looks for it"
REPLY="$(sed -n '/^struct MessageReplySection/,/^}/p' <<<"$ARRIVES")"
[ -n "$REPLY" ] || say 1 "MessageReplySection is where this looks for it"
BAR="$(sed -n '/^struct MessageBar/,/^}/p' <<<"$ARRIVES")"

has "$REPLY"  'MessageBar\('            "the reply is answered on the shared bar"
has "$WRITES" 'MessageBar\('            "and so is a message to somebody"
has "$WRITES" 'MessageOriginButton\('   "whose name opens the conversation"
has "$BAR"    'look: \.plane'           "the bar sends with the paper plane"
has "$BAR"    'EmojiTray\('             "and has the row of emoji under it"
hasNot "$REPLY"  'SendArrowButton\(|EmojiTray\(' "the reply has no bar of its own"
hasNot "$WRITES" 'SendArrowButton\(|EmojiTray\(' "nor has the message to somebody"
hasNot "$BAR"    "$SERVICE"             "the bar asks nothing about the service"
hasNot "$WRITES" "$SERVICE"             "and neither does the card around it"

echo ""
echo "Windows and Linux: the same two"
VIEWS=windows/src/views
ARRIVES="$(code "$VIEWS/message.ts")"
WRITES="$(code "$VIEWS/direct.ts")"
BAR="$(code "$VIEWS/messageBar.ts")"

has "$ARRIVES" 'buildMessageBar\('      "the reply is answered on the shared bar"
has "$WRITES"  'buildMessageBar\('      "and so is a message to somebody"
has "$ARRIVES" 'buildOrigin\('          "the sender's name opens the conversation"
has "$WRITES"  'buildOrigin\('          "and so does the name of who is written to"
has "$BAR"     'ICONS\.plane'           "the bar sends with the paper plane"
hasNot "$ARRIVES" 'ICONS\.(arrowRight|plane)|buildEmojiTray\(' "the reply has no bar of its own"
hasNot "$WRITES"  'ICONS\.(arrowRight|plane)|buildEmojiTray\(' "nor has the message to somebody"
hasNot "$BAR"     "$SERVICE"            "the bar asks nothing about the service"
hasNot "$WRITES"  "$SERVICE"            "and neither does the card around it"

echo ""
if [ "$FAILURES" = 0 ]; then echo "All good."; else echo "$FAILURES failure(s)."; exit 1; fi
