# Notchy on iPhone

Your computer does the work; Mochi keeps you in the loop on your iPhone: your agents live, a permission
request you can deny or allow (with Face ID), Claude's questions, the files an agent changed, and a chat
with Mochi through the AI providers set up on your computer. And the services your island has, each with
its own Mochi: Mattermost, Ato and WhatsApp messages you can answer, what is playing, today's Agenda.

The iPhone connects to Notchy on your computer **directly, over your local network**. There is no
account, no server and no iCloud in between.

<p align="center">
<img src="../ios/screenshots/sessions.png" width="180" alt="Mochi working in the island, with the agents listed under it">
<img src="../ios/screenshots/approval.png" width="180" alt="A command waiting, with Deny and Allow">
<img src="../ios/screenshots/question.png" width="180" alt="Claude's question with its choices">
<img src="../ios/screenshots/chat.png" width="180" alt="Chatting with Mochi">
</p>
<p align="center">
<img src="../ios/screenshots/sessions-bottom.png" width="180" alt="The island at the bottom of the screen, the agents standing on it">
<img src="../ios/screenshots/approval-bottom.png" width="180" alt="A command waiting, with the island at the bottom">
<img src="../ios/screenshots/question-bottom.png" width="180" alt="Claude's question, with the island at the bottom">
<img src="../ios/screenshots/chat-bottom.png" width="180" alt="Chatting with Mochi, the island grown up from the bottom">
</p>
<p align="center">
<img src="../ios/screenshots/ato.png" width="180" alt="An Ato message on the island with Ato's own mascot, and under it the agents, the player and the message services, each with its Mochi">
<img src="../ios/screenshots/mattermost.png" width="180" alt="A Mattermost message with the Mochi Mattermost's pill wears on the Mac">
<img src="../ios/screenshots/messages.png" width="180" alt="Mattermost's messages, its Mochi beside the name">
<img src="../ios/screenshots/player.png" width="180" alt="The player on the island, its Mochi on the cover">
</p>

## What you need

| | |
|---|---|
| **Computer** | Notchy on your Mac, with this version or later |
| **iPhone** | iOS 17 or later, on the **same Wi-Fi** as the Mac |
| **Notchy for iPhone** | one of the three ways below |

## Get it on your iPhone

There is no App Store version. Three ways, from the simplest to the one that needs a paid account:

### 1. From Xcode, with a free Apple ID (your own iPhone)

1. Install Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).
2. `cd ios && xcodegen && open NotchyPhone.xcodeproj`
3. Plug in your iPhone (or pair it over Wi-Fi in Xcode's Devices window) and turn on **Developer Mode** on
   it (Settings → Privacy & Security).
4. In Xcode, select the **Notchy** target → Signing & Capabilities → Team: your Apple ID ("Personal
   Team"). Do the same for **NotchyWidgets**. If Xcode says the bundle identifier is taken, change
   `com.cauarati.NotchyPhone` to something of your own in both targets (the widget's must start with the
   app's).
5. Pick your iPhone as the destination and press Run. The first time, trust your developer certificate on
   the iPhone: Settings → General → VPN & Device Management.

A free Apple ID signs the app for **7 days**: run it from Xcode again after that.

### 2. SideStore or AltStore, with the `.ipa` (no Mac needed after setup)

Every `ios-v*` release on GitHub carries an unsigned `Notchy.ipa`. [SideStore](https://sidestore.io) or
[AltStore](https://altstore.io) sign it with your own free Apple ID and refresh it every 7 days by
themselves. Install one of them (their sites explain how), then open `Notchy.ipa` with it.

### 3. TestFlight (needs an Apple Developer Program membership, $99/year)

With a paid membership, `ios/scripts/testflight.sh` archives the app and uploads it to App Store Connect;
from there TestFlight can send it to up to 10,000 testers with a public link, the way Coucou does. See the
script's header for the one-time setup (an App Store Connect API key and your team ID).

## Pair it with your computer

1. **On the Mac:** menu bar icon → **Settings… → General → Phone**, turn on **Show my agent sessions on
   my phone**, then click **Show the pairing code**.
2. **On the iPhone:** open Notchy, tap **Scan the pairing code** and point it at the QR code (or copy the
   link under it on the Mac, and tap **Paste the link**). Notchy names the computer and asks before it
   pairs.
3. Allow notifications and local network access when the iPhone asks.

Optional switches on the Mac, in the same box, all off until you turn them on:

- session details (every step), the files an agent changed (with their diffs), answering Claude Code's
  questions, and chatting with your AI providers;
- **Show my messages on the phone**: Mattermost, Ato and WhatsApp, each with its Mochi, and their latest
  messages. **Let the phone reply to my messages** adds the reply box;
- **Show what is playing on the phone, and let it play, pause and skip**;
- **Show today's Agenda on the phone**.

## What you can do

| | |
|---|---|
| **Follow every session** | The island, at the top of the screen or the bottom, shows the session in focus with its live ticker; every agent is listed next to it with its own Mochi, in its pill's colour and character |
| **Put it at the top or the bottom** | At the top it hangs from the Dynamic Island; at the bottom it is within reach of your thumb. Carry it there, or choose in Settings → Where Notchy sits (see below) |
| **Allow or Deny** | The island turns amber with the command. Deny goes at once; Allow asks for Face ID first. A command longer than the phone can show can only be denied from the phone |
| **Answer Claude** | Its question and choices show in the island; your answer asks for Face ID first |
| **Read the diffs** | Open a session, tap a file |
| **See your services** | Every service whose pill is on your island has a row with that very Mochi: the character and colour the pill wears on the Mac, asleep when the pill is, faded while the service is not connected, and Ato as Ato. What Home holds on the Mac (a message, the player, the service in focus) is on the phone's island too |
| **Read and answer messages** | Tap a service for its latest messages, and one of them to read it (past 4,000 characters the rest is on the Mac, and it says so); that marks it read in Notchy on the Mac. A reply goes when you tap the arrow, and it is the Mac that sends it, as its own reply box does. What you typed stays with its message until it is sent. If the link drops before the Mac has answered, tap the arrow again: the same words never go out twice |
| **Play, pause, skip** | The buttons and the scrubber press the Mac's player. Without the Mac the player and the Agenda go after ten seconds; messages stay, with their times |
| **Today's Agenda** | The meetings the Mac shows, with their times and where each one stands |
| **Chat with Mochi** | The chat tab, with the provider and model set up on your Mac. Your keys never leave the Mac |
| **Mochi on the Lock Screen** | While an agent works and Notchy is open, Mochi goes to the Lock Screen and the Dynamic Island (Settings → Where Notchy sits → Mochi on the Lock Screen) |

### Top or bottom

<p align="center">
<img src="../ios/screenshots/carry.png" width="720" alt="The island held by its top edge, carried down the screen, the bottom place lighting up, and the island landing there">
</p>

The island starts at the top. To move it, press and hold the empty middle of its top edge, between the tabs
and the buttons, until it lifts, then drag it up or down. The two places light up as on the Mac; let go on
one and the island lands there, or let go between them and it goes back. **Settings → Where Notchy sits**
does the same with a Top / Bottom switch, which is the way with VoiceOver. At the bottom the island covers
the home indicator, the agents stand on it, the chat grows up from it, and it sits on the keyboard while
you type.

## The honest limit: the iPhone in your pocket

Without a push server, the iPhone hears from your computer while Notchy is open and for the short time
iOS leaves an app after it goes to the background. A request that arrives later waits on the Mac's island
as usual and shows up on the phone the next time you open Notchy. (Android keeps its link up in the
background; iOS does not allow that without Apple's push service, which needs a paid developer account.)

## Privacy

- The phone talks only to your computer, over your network, in a TLS connection pinned to your computer's
  own certificate. The pairing secret lives in the iPhone's Keychain.
- No account, no analytics, no server. Unpairing on the phone (Settings → Unpair) or **Pair again** on the
  Mac ends it.
- Never sent to the phone: a prompt, a command's output, file contents, full paths, API keys.
- Messages, the player and the Agenda reach the phone only with their switch on, and a switch that is off
  does not even say which services you have. A message's text and who sent it go; its links, files, photos
  and audio never do. The phone keeps them in memory, not on disk.

## Troubleshooting

**"Looking for your Mac…"**
- Same Wi-Fi on both? Guest networks and some routers keep devices from seeing each other.
- Notchy running on the Mac, with **Show my agent sessions on my phone** on?
- Did the iPhone ask for **local network** access? If you said no: iPhone Settings → Privacy & Security →
  Local Network → Notchy.
- A firewall on the Mac must let Notchy accept incoming connections.

**"Not paired any more"** — the Mac made a new pairing code. Scan it again.

**Allow does nothing** — the iPhone needs Face ID, Touch ID or a passcode set up.

## Build it yourself

`ios/project.yml` is the XcodeGen spec (the Xcode project is generated, not committed). The app compiles
the Mac's own Mochi sources from `NotchBuddy/Sources/App` (BotEngine, MochiShape, MochiCharacter…), so the
character is the island's line for line; `ios/Shared/MacShims.swift` supplies the few AppKit names they
expect. The link protocol is in [PHONE_LINK.md](PHONE_LINK.md).

For screenshots without a computer, a Debug build reads
`NOTCHY_DEMO=sessions|approval|question|finished|chat|ato|mattermost|messages|player|services` (the last five add
the services), and `NOTCHY_ISLAND_POSITION=top-centre|bottom-centre` for where the island sits (kept afterwards,
as a drag would keep it). In the Simulator: `SIMCTL_CHILD_NOTCHY_DEMO=approval SIMCTL_CHILD_NOTCHY_ISLAND_POSITION=bottom-centre
xcrun simctl launch booted com.cauarati.NotchyPhone`.
