# Phone link (protocol v1)

How Notchy for iPhone and Notchy for Android talk to Notchy on the computer. It is Coucou's
"Android link" (Louis-CFM/coucou, `docs/ANDROID_LINK.md`, MIT), with Notchy's own names, so a phone
paired with Coucou is never offered a Notchy and the other way round. Both phones speak exactly this;
the computer cannot tell them apart.

There is no server anywhere: the phone connects to the computer directly over the local network.
Coucou's iPhone app uses iCloud instead, which needs the Mac app signed by a paid Apple developer
team; Notchy's Mac build has no Team ID, so both phones use this link.

| Side | Code |
|---|---|
| Mac (server) | `NotchBuddy/Sources/App/PhoneLink/`, tests in `tests/PhoneLinkTests.swift` (`scripts/test-phone-link.sh`); its connections over real TLS in `tests/PhoneLinkServerTests.swift` (`scripts/test-phone-link-server.sh`) and the Keychain in `tests/PhoneLinkKeychainTests.swift` (`scripts/test-phone-link-keychain.sh`) |
| iPhone (client) | `ios/Notchy/Link/` |
| Android (client) | `android/app/src/main/kotlin/com/cauarati/notchy/link/` |
| Windows/Linux (server) | not yet: Coucou's `windows/src-tauri/src/phone_link/` is the one to port |

## Transport

- TCP, then TLS 1.2 or 1.3. The computer uses a self-signed ECDSA P-256 certificate (named curve
  `prime256v1`: Android's TLS refuses explicit curve parameters) that it makes once.
- Newline-delimited JSON, one object per line, UTF-8. A line over 64 KiB is a protocol error.
- No host name check and no certificate authority: the phone accepts exactly one certificate, the one
  whose SHA-256 it got when pairing (certificate pinning).
- Default port **47830** (any port works; it is in the pairing link).
- The Mac keeps the private key, the certificate and the pairing token in **one Keychain item** (a generic password
  with a random name; `phoneLinkItem` in UserDefaults is the name of the one in use), and gives Network.framework an
  identity made in memory from them (`SecIdentityCreate`). See "The Mac's Keychain item" below.

## Pairing

The computer shows a QR code (and a copyable link) in **Settings → General → Phone**, only after a click:

```
notchy://pair?v=1&host=192.168.1.20&port=47830&fp=<sha256 hex of the certificate>&token=<secret>&name=<computer name>
```

- `token` is 16 to 128 characters of `[A-Za-z0-9_-]`, random. It is the shared secret: it travels only
  inside the pinned TLS connection and is kept in the Keychain on both the Mac and the iPhone (the Android
  Keystore on Android).
- The phone names the computer and asks before it pairs, whether the link came from its own scanner, the
  camera app or the clipboard. A `host` that is not on a local network is refused.
- **Pair again** on the computer makes a new token: the phone that held the old one is told `auth` and
  disconnected.

## The Mac's Keychain item

macOS ties an item to its list of applications *and* to a partition: the Team ID of the app that made it, or,
for an app without one, that exact build's cdhash. Notchy's certificate has no Team ID, so each build, each
Sparkle update included, is a stranger to what the build before it stored.

- **A password item asks.** The new build reads it after one macOS question; *Always Allow* settles it for
  that build and the phones stay paired. That is the one question per build, whatever the link keeps.
- **A key item does not always ask.** Through 0.1.39 the link generated its key inside the keychain. The public
  half of that key is an item open to anyone, with no question attached, so the next build was refused
  (`errSecAuthFailed`, -25293) at the first step of every start, silently. That is why there is no key item.
- **Refused, damaged, removed or not deletable: the link still starts.** It makes a new pairing in a new item, reads
  it back, remembers its name, and only then removes the old one as far as macOS lets it. Settings says that phones
  paired before have to scan the code again, until one of them has. What stops it is a default keychain that
  cannot take a new item, because it is locked or there is none, and then nothing is replaced.
- **The name of the item in use is kept outside the Keychain**, with Notchy's settings, so an item that another program
  adds under Notchy's service is not what Notchy reads. Picking "the newest" let any such item be read, and a huge
  number in its name once crashed the link at every start. It is no defence against a program that can change Notchy's
  settings: that one can name another item there, and macOS then asks the user about it.
- **The link uses the keychain that has its item**, and the default one when none has it. Every call for the item names that
  keychain, so neither a replaced search list nor a default keychain that is another for a while (build scripts do
  both) costs the pairing. Both at once do: then nothing finds the item.
- **A keychain that is not the default one never stops the link.** It may be one whose password nobody has. What it does not
  give back (it is locked, or the new build is refused) is made anew in the default keychain, and what it no longer takes
  goes there too. What an older Notchy kept is looked for on the search list.
- Every Keychain call, with its OSStatus and never a secret, is in `~/Library/Logs/Notchy/PhoneLink.log`.
- An app with a Team ID (a paid Developer ID or the App Store) has the same partition at every build, so macOS
  has nothing to ask about an update. The App Store build has no phone link at all.

## Finding the computer again

While the link is on, the computer announces itself with DNS-SD, service type **`_notchy._tcp`**, TXT
`v=1` and `fp=<first 16 hex characters of the certificate's SHA-256>` — never the token. When the saved
address stops answering, a phone looks for that service, connects to a candidate, and keeps the new
address only once the full pinned fingerprint has matched and the computer has welcomed it.

## Messages

Phone to computer:

| `type` | fields | meaning |
|---|---|---|
| `hello` | `v`, `token`, `device`, `caps` | first message; must match the pairing |
| `decision` | `fingerprint`, `decision` (`allow` or `deny`) | answer to an approval; no "always" from a phone |
| `answer` | `fingerprint`, `picks` (one list of labels per question) | answer to Claude's question (cap `answers`) |
| `getDiff` | `pillId`, `fileId` | the lines of one file a session changed (cap `diffs`) |
| `chatModels`, `chatSend`, `chatCancel`, `chatReset` | see Chat | cap `chat` |
| `ping` | | keep-alive, every 20 s |
| `bye` | | courtesy before closing |

Computer to phone:

| `type` | fields | meaning |
|---|---|---|
| `welcome` | `v`, `desktop`, `os`, `caps` | reply to a valid `hello`; `caps` is what this computer offers this phone now |
| `error` | `code`, `message` | `auth` closes the link and the phone stops retrying |
| `sessions` | `sessions[]` | the full list, replacing the previous one |
| `approval` | `pillId`, `fingerprint`, `tool`, `command`, `createdAt`, `truncated` | an agent waits for permission |
| `approvalResolved` | `fingerprint` | answered elsewhere or timed out |
| `question` | `pillId`, `fingerprint`, `createdAt`, `questions[]` | Claude Code asks (cap `answers`) |
| `diff` | `pillId`, `fileId`, `name`, `added`, `removed`, `tooLarge`, `gone`, `truncated`, `part`, `parts`, `lines` | cap `diffs` |
| `chatModels`, `chatDelta`, `chatDone`, `chatError` | see Chat | cap `chat` |
| `pong` | | reply to `ping` |

A session is `{pillId, agent, state, statusText, stepIndex, stepCount, updatedAt}`, plus what the phone was
offered: `steps`, `finalLine`, `project` (a folder name, never a path), `color` (details); `files` (diffs);
`character` (character). Unknown message types and unknown fields are ignored, by contract.

## Approvals and questions

- `fingerprint` is the lowercase hex SHA-256 of `pillId`, `sessionId`, `tool`, `command` and the request's
  id, joined by U+001F. The request id is new for every request (`ApprovalInfo.requestId`,
  `AskQuestion.requestId` on the Mac), so a late decision for one request can never answer the next.
- The computer applies a decision only for the request **still pending**, once, and not after 115 s. It
  goes through `HookServer.sendApprovalDecision`, the path a click on the island takes; the island's own
  card keeps working all along.
- A command is sent in full up to 500 characters; a longer one is cut and marked `truncated`, and then
  only Deny is possible from a phone (the computer refuses an `allow` for it too).
- **Allow, and an answer to a question, ask for Face ID or the phone's screen lock first.** Deny does not.
  With no screen lock set up, Allow is refused.
- A question is offered only if it fits whole (at most 4 questions of 8 options, short texts): the answer
  must carry the exact labels back. The phone has no "Other…" free text.

## Capabilities and the Mac's switches

A phone lists in `hello.caps` what it understands; the computer offers in `welcome.caps` the ones its
user switched on, re-read for every connection. Changing a switch disconnects the phones once so they
reconnect and learn. All off by default.

| cap | Mac switch (Settings → General → Phone) | what it adds |
|---|---|---|
| `details` | Show session details on the phone | steps, last line, folder name, pill colour |
| `diffs` | Show the files an agent changed on the phone | `files` per session, `getDiff` / `diff` (200 lines at most, in parts of 100, 20 requests per 10 s) |
| `answers` | Let the phone answer Claude Code's questions | `question` / `answer` |
| `chat` | Let the phone chat with my AI providers | chat with the providers set up in Settings → Chat |
| `character` | none: what Mochi wears says nothing about your work | `character: {accessory, eye, shape, festive}` per session, the Mac's stored raw values (Notchy addition) |
| `nowPlaying` | Show what is playing on the phone, and let it play, pause and skip | `nowPlaying`, `artwork`, the player's pill in `pills`; the phone may send `media` (Notchy addition) |
| `inbox` | Show my messages on the phone | `inbox`, the message services' pills in `pills`; the phone may send `markRead` (Notchy addition) |
| `replies` | Let the phone reply to my messages (needs `inbox`) | the phone may send `reply`, answered `replyDone` / `replyError` (Notchy addition) |
| `agenda` | Show today's Agenda on the phone | `agenda` (Notchy addition) |

The Mac never offers `usage`, `services`, `recap`, `launch` or `prefs` (Coucou capabilities the Android app
still understands).

## The island's other cards (caps `nowPlaying`, `inbox`, `replies`, `agenda`)

Everything the island shows besides the agents, so a phone draws the same thing: the service pills and
their Mochis, the player, the messages from Ato, Mattermost and WhatsApp, today's Agenda, and what Home
holds. The Mac side is `PhoneLinkServices.swift` (the lines, tested by `scripts/test-phone-link.sh`); the
iPhone side is `ios/Notchy/Link/IslandCards.swift`, and `scripts/test-phone-cards.sh` feeds it the Mac's own
lines. Each line replaces the previous one of its type and is sent again only when something in it changed; a
phone that connects gets the current one of each, `pills` first.

| Direction | `type` | fields | cap |
|---|---|---|---|
| computer → phone | `pills` | `pills[]`, in the island's order: `{id, name, color, state, presence, link, character}` — see below | `nowPlaying` or `inbox` |
| computer → phone | `nowPlaying` | `app` (bundle id), `appName`, `title`, `artist`, `album`, `playing`, `position` and `duration` (seconds), `rate`, `at` (ms), `artworkId`, `skipBack`, `skipForward`; a bare line when nothing is loaded | `nowPlaying` |
| computer → phone | `artwork` | `id` (16 hex of the cover's SHA-256), `jpeg` (base64, at most 36 KiB before encoding, 300 px on its long side) | `nowPlaying` |
| phone → computer | `media` | `action`: `toggle`, `next`, `previous`, `seek` (to `time` seconds) or `skip` (by `time` seconds, ±600); 30 per 10 s | `nowPlaying` |
| computer → phone | `inbox` | `unread` per source (of all the island holds), `messages[]`: `{id, source, kind, sender, channel, text, truncated, at, read, audio, photo, files, canReply}`, newest first, the newest 15 of each source and 40 at most; a text over 4000 characters, or over what the line has room for, is cut and marked `truncated` | `inbox` |
| phone → computer | `markRead` | `id`; 60 per 10 s | `inbox` |
| phone → computer | `reply` | `id` (the message), `replyId` (1–64 of `[A-Za-z0-9_-]`, made by the phone), `text` (≤ 2000, refused whole when longer); 12 per minute | `replies` |
| computer → phone | `replyDone` / `replyError` | `replyId`; `reason` one of `off rate empty too_long gone no_conversation failed` | `replies` |
| computer → phone | `agenda` | `status` (`off signedOut loading ready noPanelAccess failed`), `meetings[]`: `{id, department, stage, start, end, title, publicId, attempt, attemptState, meetingState}`, `updatedAt` | `agenda` |
| computer → phone | `home` | `focus` (the pill in focus), `showsPlayer`, `source` (whose last message Home shows whenever it does not hold the player) | `nowPlaying`, `inbox` or `agenda` |

- **Every service has its own Mochi, the one the island draws.** A pill is who it is (`id` and `name` and
  `color` as in PillCatalog, never the sender or song its label turns into on the island), what it wears
  (`character`, as a session's), and the facts its Mochi is drawn from: `state` (a BotState, `question`
  while something waits), `presence` (`awake`, `asleep` or `offline`) and, for a message service, `link`
  (`connected`, `connecting` or `down`). What is drawn from those is the island's own rule, on both sides of
  the link: `PillPresenceRules` (asleep only with nothing to say, the body faded while offline;
  `tests/fixtures/pill-presence.tsv` holds a port to it) and, for Ato, which is its own mascot and not a
  Mochi, `AtoState(_:link:presence:)`.
- **A switch that is off says nothing.** A phone hears of the player's pill (`integration_music`) with
  `nowPlaying` and of every other with `inbox`, and `home` names no focus, source or player of a service the
  phone is not told of. Each phone has its own version of these two lines and is sent one only when that
  version changed: the same line again would tell a phone without the messages when one arrives.
- **A reply goes out once.** A phone that lost the link before `replyDone` may ask again with the same
  `replyId`, message and text: the computer waits for the first one if it is still on its way and answers
  `replyDone` if it went, and only a reply that failed is sent again. It remembers the last 64, in memory.
- **The player is not a stream.** `position` is where the track was at `at`; the phone moves its own
  scrubber at `rate` while `playing`. The computer sends the line again only when the track, its
  state or its cover changes, or when the position is more than 1.5 s from where the phone reckons
  it (a seek). The cover goes in its own `artwork` line, before the `nowPlaying` that names it. No line after a
  `media` means nothing changed over there: the phone goes back to what it was last told.
- **Home is the computer's decision.** `home` carries `AppState.homeShowsPlayer` and the source of
  `MessageInbox.homeMessage` (or of the message pill in focus), so the phone draws the card the
  island draws without a rule of its own.
- **Messages.** A message's text is what the island's row and card show (a voice message is its
  transcript, a photo says so). Never a link, a file or a photo's pixels. `markRead` and `reply` go
  through `MessageInbox`, the island's own path: a reply is sent by the computer exactly as its reply
  box sends one, and marks the message read. No attachments from a phone.

## Chat (cap `chat`)

| Direction | `type` | fields |
|---|---|---|
| phone → computer | `chatModels` | ask for the list |
| computer → phone | `chatModels` | `models[]`: `{id: "provider/model", provider, label}` |
| phone → computer | `chatSend` | `id` (1–64 of `[A-Za-z0-9_-]`, made by the phone), `model`, `text` (≤ 4000) |
| computer → phone | `chatDelta` | `id`, `text` to append (pieces of at most 8 KiB) |
| computer → phone | `chatDone` | `id`; `text` only if it replaces what was streamed |
| computer → phone | `chatError` | `id`, `reason`, `message` |
| phone → computer | `chatCancel` | `id` |
| phone → computer | `chatReset` | forget the conversation |

The models are the one chosen in Settings → Chat for each provider that is set up (a key, or a local
server's address). **The provider is called from the Mac with the Mac's key, which never leaves it.** One
answer at a time per phone, 12 messages per 10 minutes, a conversation of its own in memory only (the
island's chat is not touched). `reason` is one of `off not_allowed busy rate too_long empty no_key
unreachable auth provider canceled internal`; a provider's own error text is never forwarded.

## Admission

The server answers the local network before it knows who is calling, so: only private, loopback and
link-local addresses; at most 8 connections; at most 2 unauthenticated ones per address and 4 for all
strangers together; 10 s to say hello (3 s when the pool is filling); a wrong token costs a pause; 20
minutes of silence closes a connection. (`PhoneLinkAdmission.swift`, Coucou's numbers.)

## Behaviour rules

- Never block the agent: a phone that never answers changes nothing, the island's card stays usable.
- No telemetry. The only traffic is between the phone and its paired computer.
- Off by default. While off, nothing listens, nothing is announced, no timer runs.
- The phone keeps nothing it does not need: diff lines and the chat live in memory while they are shown.

## What a phone can do without the app in front

- **Android** keeps the link up in a foreground service, so approvals and questions reach it any time.
- **iPhone** has no push server here: it is connected while Notchy is open and for the short time iOS
  leaves an app after it goes to the background. Notifications (Deny, and Allow behind Face ID) and the
  Live Activity come from the app itself during that time. Reaching a locked iPhone would need Apple's
  push service (a paid developer account and a relay) or a Local Push Connectivity extension tied to a
  Wi-Fi network: possible later, not in this version.
