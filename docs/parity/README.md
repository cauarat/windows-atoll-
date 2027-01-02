# Windows ↔ Mac parity

The Windows and Linux app (`windows/`) is meant to look and behave like the Mac app (`NotchBuddy/`): every view, control, colour, size, motion, string and interaction. The Mac is the source of truth. This folder is the checklist for getting there and staying there.

On 2026-11-20 seven read-only audits compared every Swift view with its Tauri twin. They found **295 gaps**, 68 of which you notice at once side by side. Each gap names the Mac code, the Windows code, and the fix.

| Surface | Gaps | High | File |
|---|---|---|---|
| Settings window | 54 | 21 | [settings.md](settings.md) |
| ChatGPT, the site and WhatsApp Web | 41 | 11 | [web-pages.md](web-pages.md) |
| Claude Code cards and Home | 34 | 11 | [session-cards.md](session-cards.md) |
| Built-in chat and message services | 51 | 14 | [chat-messages.md](chat-messages.md) |
| The island, its ring and pills | 40 | 4 | [island-chrome.md](island-chrome.md) |
| Feature views | 46 | 4 | [feature-views.md](feature-views.md) |
| Welcome, Mochi, tray and updater | 33 | 3 | [onboarding-mochi-shell.md](onboarding-mochi-shell.md) |

Gaps found after the audit are added to their surface's file, with a note on where they turned up, so the table counts a few more than 295.

Gap ids repeat between some reports, so three surfaces are prefixed: `SC-` (Claude Code cards), `IC-` (island chrome) and `OB-` (welcome, Mochi, tray).

## Owner decisions (2026-11-20)

- **Always.** The whole Windows app follows the Mac's design and UX, low-severity gaps included. `CLAUDE.md` carries the rule.
- **Placement.** Windows keeps **bottom-right** as its default, and keeps always-visible as the default that goes with it (IC-G01, IC-G03).
- **Windows-only extras.**
  - **Standby** is removed (W-15).
  - These stay, and are redrawn the Mac way: the **Never** hide button, the **Integrations** and **Site** header tabs, the **Pages** card (site URL), the key **Remove** button, and the file-drop **Cancel**.
- **The Mac gets "Never".** The Mac's Behavior group swaps its "Always visible" checkbox for the same Never button beside "Hide after … s without movement", on the same setting. W-14 lands that way on both sides.
- **Claude Code is not a pill (2026-11-30).** It is gone from the tab, the island at rest and Settings on every platform: `PillCatalog.available` and `INTEGRATION_AGENTS` no longer hold it, nothing is "Always on", and the resting Mochi wears the Notifications pill, or the first pill there is. A session the hooks announce still shows while it lasts — its task is made by its first event and removed by `SessionEnd`, the way Cursor's and an `agent_` pill's are — and the approval and question cards are untouched. Home's "Claude Code" choice is renamed "Pill in focus" (same stored value). The Mac's App Store build, where it is the only pill, keeps it always loaded; Windows and Linux have no such build.
- **Radial menu.** It is reworked with the owner on the Mac until it is useful, then ported (W-32, IC-G07). Reworked on 2026-11-28 into the app ring (owner's decisions: Beckon's ring with the Dock's looks; the middle click is swallowed except in a list of apps; Wayland opens it from a portal shortcut). Platform-forced, Mac only: the Accessibility card in the notch, since Windows and Linux have no such permission; and three fingers on the trackpad with its Settings row and haptic switch, since Windows and Linux touchpad settings already turn a three-finger tap into the middle click the ring listens for.
- **Mac-side fixes need a yes first.** Until then, Windows copies the Mac:
  - SC-G05: the approval target shows only the tool name.
  - SC-G21: the error card is a static mock.
  - CHAT-15 / UP-6: a file dropped after chatting is ignored.
  - Only the first text block of a web-search answer is kept.
  - Allow, Deny, Always, Retry and OK are untranslated.
  - Found during Phase 1 (Settings):
    - Shown in English whatever the language: the island position names (`IslandSettingsView.swift:204`), the "+ Add a button" entries (`:270`), "Connected as …" (`SettingsView.swift:1047`, `:1057`), "Startup: …" (`:997`), and the pill names in "Keeping a face of their own…" (`CharacterSettingsView.swift:289`). Windows translates all of these, because copying an untranslated label would be a regression.
    - The Activity tab's note says Home lives under General, but it is in Active pills (`IslandSettingsView.swift:187`).
    - At 100 %, the Volume readout wraps onto two lines inside its 36pt frame (`SettingsView.swift:327`).
- **Not done:**
  - MSG-35: AAC encoding.
  - OB-G29: the crash-recovery note.
  - OB-G31: tray shortcuts.
  - IC-G36: window level.
  - The notch row of W-17 and the Accessibility row of W-32 are platform-forced.
  - Platform-forced on Linux: a link to another site in ChatGPT opens in its page window rather than the browser, because WebKitGTK's navigation hook cannot tell a frame from the page; the proper fix is connecting decide-policy ourselves.
  - Platform-forced on Linux: Now Playing has no volume row, draws the note in its corner rather than the application's icon, and its disc's second click brings nothing up — the readers Windows uses (GSMTC, IAudioEndpointVolume, the process list) have no Linux twin without an MPRIS and a PulseAudio/PipeWire dependency.
  - Platform-forced: a received HEIC photo with no preview — one the Mattermost server made none of, or any from Ato, which never sends one — shows as a placeholder on Windows and Linux (the webview cannot decode HEIC), where the Mac draws it; a click still opens it in the system's viewer.
  - Platform-forced: the update card. Sparkle downloads and verifies a new Mac version in the background before the card appears, so the Mac's Update now goes straight to "Restarting…", and a version nobody clicks installs when Notchy quits. Tauri's updater downloads on the click, so the Windows and Linux card has a "Downloading…" bar between the two (a candy cane from 15 November to 6 January, the festive season), plus the states Sparkle answers with its own window: a copy that cannot replace itself (portable .zip, .deb/.rpm, a replaced signing key) and a failed install. Same card, same strings, same layout otherwise (`UpdateCardView.swift`, `views/update.ts`).
  - Platform-forced: Copy on a message card puts one form on the Windows and Linux clipboard — words as text, a photo as the image (or the file, for a format the decoder there does not read: HEIC, WebP, GIF), a voice message as the file, a PDF or any other file as the files, and a photo that came with other files as every one of those files — because arboard writes one kind per copy. The Mac lays a photo down as the file, its bytes, TIFF/PNG and its caption at once, with the post's other files after it as files; a voice message as the file with its transcript as the text; and other files as the files with what was written beside them as the text. So a message with words and a PDF copies the PDF alone on Windows and Linux.
  - Platform-forced: who writes a received voice message down. The Mac has a recogniser of its own (`SpeechTranscriber`, `VoiceTranscriber.swift`); Windows and Linux have none that takes a file and works in every language Notchy speaks, so the app carries one beside it (`windows/voice`, whisper.cpp) and downloads its model once, about 190 MB, after Ato or Mattermost connects. Both write in the language that is spoken and not in the app's: the Mac has each language Notchy speaks try and keeps the surest (`SpokenLanguage.swift`), the engine tells it by itself, from any language it knows, and falls back on the language of the last voice messages for a word too short to tell (`voice_text.rs`). The sound stays on the computer on all three, and what the card shows is decided by the same rules, held to the same answers (`InboxAudio.swift`, `core/voiceTranscript.ts`, `scripts/test-voice-transcript.sh`).
  - Platform-forced, Windows only: the emoji under a reply bar leave out the flags of countries and regions, because Windows' own emoji font has none and writes two letters for each. The rest of the catalogue is the Mac's, and searching it finds the same emoji in the same order (`EmojiCatalog.swift`, `core/emoji.ts`, `scripts/test-emoji.sh`).
  - Platform-forced: the name at the head of a Mattermost card opens the post in the application picked in Settings, on Windows and Linux, when its file name says it is Mattermost's or a browser's, and in the default browser otherwise. The Mac asks the system which applications take `mattermost://`; no such question has one answer on the other two. Ato opens in the browser and WhatsApp in the window Notchy is linked with, on all three.

## The app ring on a PC (2026-11-30)

The radial menu's app ring is the Mac's (`NotchBuddy/Sources/App/Radial/`), ported as one controller in Rust and a page that draws (IC-G07, W-32). What a PC forces to be different:

- **The taskbar where the Mac has the Dock.** "Taskbar apps" in Settings; no "Dock folders" switch, the taskbar keeping none; Explorer at 12 o'clock where the Mac has Finder; the bin opens in an Explorer window.
- **What is pinned comes from the taskbar's shortcut files**, in the order Explorer's own record names them. A Store app pinned there keeps no shortcut file, so it shows once it is running, among the other open apps. A window hosted by ApplicationFrameHost is listed by its title, one app per window.
- **No Accessibility row**, nothing having to be granted; **no trackpad row and no haptics**, three fingers and the Force Touch tick being the Mac's.
- **No Liquid Glass**, which is macOS 26's: Style offers Automatic, Glass and Outline, and glass is paint — a window cannot blur what is behind another app's here.
- **The ring never takes the keyboard's focus.** Its window is unfocusable; keys reach it through a keyboard hook that exists only while the ring has asked for them, so the app underneath keeps its caret. A key the ring has no use for goes on to that app, where the Mac's panel would beep.
- **The shortcut's default is Ctrl+Alt+Space**: Alt+Space, the Mac's ⌥Space, is Windows's own window menu. The sentence under the switch names no shortcut, where the Mac's names ⌥Space.
- **Not over an elevated window.** Windows keeps a low-level hook of an ordinary program out of what an administrator's window receives, so the trigger is not heard while one has the pointer.
- **The mouse hook costs a little while a mouse button is a trigger.** Windows offers no mask for it: every move of the pointer crosses into Notchy's hook, which returns at once. With both buttons switched off there is no hook.
- **Whether the trigger is still held is the hook's own record**, not the system's: a press the hook swallows never reaches the system's key state.
- **A slot's menu is drawn in the ring's page**, where the Mac shows a system menu: the ring's window never takes the foreground, and a system menu wants its owner in front to be put away properly. "Hide" is "Minimize" and "Show in Finder" is "Show in File Explorer"; on Linux, where an app is a launcher entry, that last entry is left out.
- **Linux, under X.** The trigger is a passive grab of the button on the root window, the keyboard is grabbed while the ring has it, and the ring's window is one the window manager does not manage, so no panel can push it aside. The pinned apps are the desktop's favourites (GNOME's), and a window is matched to its launcher entry by the class it declares, the entry's own name, or the program the entry starts. An icon is the theme's (the desktop's own, then what it inherits), then the picture the window carries, then the theme's picture of any program: no slot is left empty. Its first ring is drawn ahead of time, off the screen, as soon as its page has loaded, since the first ring WebKit draws is the slow one: on a virtual display with no graphics card that took the first press from 2.2 s to about 0.6 s, and every one after it takes 70 to 150 ms.
- **Linux, under Wayland: the desktop's shortcut, and nothing a program is not told.** No program hears a key or takes a mouse button there, or is told where the pointer is, which windows are open or which is in front. So the ring is opened by the shortcut the desktop binds for it (the GlobalShortcuts portal: Settings shows what it bound and says the system's keyboard settings change it), its window is a layer surface over the whole output with the keyboard while the ring has it, and that window says where the pointer is the moment it is up — which is where the ring then opens. Left out there, platform-forced: the middle and side buttons with the apps that keep their click, "Other open apps", and pressing twice for the previous app; a slot's menu offers Open, since nothing says an app is running. It takes a compositor with layer surfaces and a portal with global shortcuts (Plasma, Hyprland); where either is missing — GNOME has no layer surfaces — the pane stays out of Settings.
- **The Memory's phrases (2026-12-23).** The pills on the Clipboard's fan, their nickname or initials, the Memory's order and the click that opens the manager are the Mac's, held to `tests/fixtures/clipboard-memory.json` by all three (`ClipboardMemory.swift`, `clipboard.rs`, `core/clipboardMemory.ts`). Different, and why: *a pill's width is worked out from a table of letter widths* (`app_ring/phrases.rs`) where the Mac measures the words, because Rust decides what is under the pointer and has no text engine to ask; the page draws the pill the width it is told, so what is seen and what is hit never part. *Scrolling past the last pill puts the next ones in place* where the Mac slides them. Dragging a phrase in the manager (2026-12-28) goes by the same rules, `carried` and `landing`; the glide of the rows that make room and of the one let go is SwiftUI's `.smooth(duration: 0.25)` on the Mac, and in the page the 0.3 s curve that comes closest to it.
- **An app's windows (2026-11-30).** The count on each open app's icon, its windows as a column of cards beside the ring when the pointer rests on it (Beckon's, the owner's choice), the red badge of what an app has waiting, and raising the window chosen are the Mac's, held to `tests/fixtures/app-ring/windows.tsv` (`app_ring/windows.rs`, `core/appRing/windows.ts`). Different, and why:
  - *A browser's tabs are the Mac's only — the owner's choice.* The Mac asks Safari and the Chromium browsers for their tabs over Apple Events; Windows has no such door, only UI Automation, which switches a browser's whole accessibility tree on and breaks when it redraws its tab strip. So a browser here counts and shows its windows, and the Settings box has no "Show browser tabs" switch and no per-browser rows. The owner may ask for tabs through UI Automation later, as a change of its own.
  - *No Screen Recording row*, nothing having to be granted to picture a window here; pictures are taken with `PrintWindow` on Windows and from the compositor's copy of the window on Linux.
  - *A minimised window is a card, on Windows and Linux.* macOS keeps what a minimised window last showed and ScreenCaptureKit hands it over; Windows draws nothing for a minimised window, and under X a minimised window is unmapped. Linux pictures need a compositing window manager besides: without one, X hands over whatever covers a window, so every window is a card. Settings says both.
  - *"The current desktop" where the Mac says "the current Space"*: Accessibility lists the current Space's windows, and the Windows twin leaves out the windows of other virtual desktops (cloaked), the Linux one those of other desktops (`_NET_WM_DESKTOP`).
  - *Under Wayland there are no windows to count*: no program is told another's windows, so there are no numbers, no fans of windows and no Windows box in Settings.
  - *The red badge comes from the Dock on the Mac.* Windows lets no program read what another shows on the taskbar (overlay icons and badges have no reader), so there is no red badge there. On Linux it is the count an app publishes for docks (the Unity launcher API, under X and Wayland alike): only apps that publish one have it, and a count set before Notchy started shows from its next change.

## The phone link (2026-11-25)

Settings → General → **Phone** (`PhoneLink/PhoneLinkSettings.swift`) and the link behind it are Mac-only for
now: the Windows/Linux app has no phone link, so it has no twin of the box. Coucou's Rust server
(`windows/src-tauri/src/phone_link/` in Louis-CFM/coucou) speaks the same protocol and is the one to port,
with the box in the General pane, the Mac's strings and the same switches (docs/PHONE_LINK.md). Until then,
Windows and Linux are not a gap in the island's parity but a missing feature, said so in docs/ANDROID.md and
the README.

## Jarvis (2026-12-23)

The owner's own assistant, a local server on each computer (`http://127.0.0.1:8420`), told in cards. One feature on three platforms: `JarvisStore.swift` / `core/jarvisStore.ts` (the clock, the network, the island), `JarvisRules.swift` / `core/jarvisRules.ts` (what counts as news; `scripts/test-jarvis-rules.sh` runs both), `JarvisBoard.swift` / `core/jarvisBoard.ts` (what waits in his panel and in which of its four colours), `JarvisNoticeView.swift` + `JarvisInboxView.swift` / `views/jarvis.ts` (cards, summary, panel), `JarvisSettingsView.swift` + `JarvisLookSettings.swift` / `settings/panes/jarvis.ts`, and the mascot (`JarvisLook`, `JarvisHeadset`, `JarvisMark` / `mochi/jarvis*.ts`, held together by `scripts/test-jarvis-look-parity.sh`). Rules that hold everywhere: while he is switched off nothing is asked; nothing that writes in Jarvis without a click and a second one to confirm; nothing sent to anybody but the first message to a client whose audit passed, on the click of the button that says so.

**He is not in every copy.** He exists only on a computer that has a file named `jarvis-on` in Notchy's own folder (`%APPDATA%\Coucou`, `~/.config/coucou` or `~/Library/Application Support/Notchy`; what is in it does not matter). `jarvis.rs` and `JarvisPermit` (`JarvisRules.swift`) read it once as the app opens, and every request is refused without it (`jarvis.rs`, `JarvisClient.swift`); without it there is no Settings row, no button, no tab, no stage on an Ato message, no notice, no summary, and none of his four steps in the walkthrough (`whats_new.rs`). With it he is on until somebody switches him off. The app never writes the file, and neither installing nor updating touches that folder. `tests/jarvis-permit.ts`, `tests/JarvisRulesTests.swift` and the tests in `jarvis.rs` hold it.

To see the cards without a Jarvis: `NOTCHY_SEED_JARVIS=<scene>` on the Mac, `dev/jarvis-preview.html` or `/?seed-jarvis=<scene>` in `npm run dev`. The scenes are the same, word for word.

- **Platform-forced:** the requests go through Rust (`jarvis.rs`), because a page's own carry an `Origin` and Jarvis takes only a request without one as the machine's own. It knows the few addresses the feature needs and refuses any other.
- **Still to bring to Windows:** the "Open in Jarvis" button on the card of a failed audit, and asking Jarvis to put his own window in front (`POST /api/mostrar`, on the Mac in `JarvisStore.openJarvis`). Until then every such button there opens his page as an address in the default browser.
- **The engine's own, and small:** his wink is drawn whole, and the ink of his eyes is one shade.
- **His colours are the Mac's**, cat-ear pink and the arc of a sleeping eye included, where the other characters on Windows still keep their own values.
- **The resting island's cue does not count his notices**, on either side: it is for the timer and the water.

## The timer and its light (2026-12-23)

The timer's card, its 17 alarms and the light around the island are one design on every platform (the owner's choices: the wheels, the light as the time left, one alarm by default all year, a volume of the alarm's own). The light's shape and timing, the clock's wording, the wheels and the alarm's turns are the same arithmetic in both, checked by `scripts/test-timer.sh` against the fixtures the Swift suite writes. What differs:

- **Platform-forced: the window stays full-size while the light is on.** A closed island on a PC rests in a window hardly larger than its bar, and the light reaches 335 px to each side of its middle. So the page asks for the panel for as long as there is a light (`fold()` in island.ts, `TimerLight.onSwitch`), as it does for the "+" card of a docked tab. Clicks outside the island still go through. The Mac's panel is always full-size.
- **Platform-forced: how the glow is made.** The Mac blurs strokes in a SwiftUI `Canvas`; a PC draws the same strokes as canvas shadows, because WebKitGTK has no canvas filter. The widths, the blurs and the opacities are the same numbers (`TimerLightMotion.solid`, `.gauge` ↔ `SOLID`, `GAUGE`).
- **Both:** the light is on the island in use. A resting copy on another display has the badge with its ring, and no light.

## Where the island sits (2026-11-28)

The island can be carried anywhere on any display, docked to a side as a tab, and each display keeps a spot of its own; the displays mode says where it may be (follow the pointer, every display, main display, custom). The rules are one table for three ports — `IslandAnchor.swift` / `core/anchor.ts` / `anchor.rs` and `IslandDisplays.swift` / `core/displays.ts` / `displays.rs`, each checked against the fixtures the Swift suites write (`tests/fixtures/island-anchor.tsv`, `island-displays.tsv`) — so what differs below is where a platform cannot do what the Mac does, not arithmetic.

- **Owner's:** a display with no spot of its own takes bottom right on a PC, top centre (the notch) on a Mac — the placement decision above.
- **Platform-forced, every PC:**
  - The menu bar. On a Mac only the notch, top centre, sits over the menu bar; top left and top right sit just under it, so the Apple menu and the status items stay uncovered (`IslandAnchor.Rules.mac`). A PC's whole top row sits against the top of the screen, and its bottom row 2 px above the taskbar (`Rules.pc`).
  - Lifting. The island is out of sight for one round trip as it lifts: its window grows into a surface over the whole display, and for a frame it would otherwise be drawn in the display's top-left corner. The Mac's panel never changes size to be carried.
  - A display change mid-carry. Windows ends the carry and puts the island back if a display is added, removed, moved or rescaled while it is in the hand: the surface is one display's window, sized at the lift. A taskbar sliding out only redraws the zones. The Mac carries on, reading the displays every frame.
  - A docked tab's handle is cut short at the bottom of the work area rather than hung over the taskbar, whose clicks (the clock, Start) the window there would take.
  - The docked tab's shoulders (`IslandShape` with `IslandTabLayout`'s outline) are a CSS `clip-path: path()` over the island's rectangle, from the same arcs (`outlinePath` in core/tab.ts); SwiftUI draws the path, and springs it in from the square rectangle where CSS swaps the clip. The ears a bar or a card grows against any other bezel (`IslandShape.ears`, `IslandTabLayout.earsPath`) are the prototype's radial gradients on `#island[data-ears]::before/::after`, 14 px (`BEZEL_EAR`). The card the "+" opens is HTML with the same metrics (`#tab-picker`), and it needs the panel: a docked island on a PC rests in a window the size of its tab and handle, so the page asks for the panel while the card is up, where the Mac's panel is always full-size. A press outside the card closes it on the Mac (a global monitor); Rust reports no press outside the window, so on a PC the pointer leaving the tab and its card is what closes it, as does Escape. Rust is told the tab's slot count with every fold (`set_collapsed`), because it sizes the dock windows and the resting copies from the tab's height (tab.rs); the Mac's panel never changes size.
  - The zones are CSS approximations of `IslandDropZonesView`: its shadow, radius 6, is a 12 px drop-shadow; the 1.5 and 2.5 px strokes are inset box-shadows, because Chromium rounds borders to whole pixels; the corners are circular, not SwiftUI's continuous curve.
  - Resting copies (`IslandReplica.swift` ↔ `replicas.rs`, `src/replica/`) are a webview each, so they are made to cost less:
    - The copy on the live island's display is kept, hidden and drawing nothing, rather than closed and made again on the display it left, as the Mac does. Otherwise every crossing of the pointer would start a WebView2.
    - Mochi in a copy draws at 20 frames a second at most, and at none once nothing of it is on screen. The Mac's draws at the display's rate.
    - A copy does not turn into the mailbox while a file is dropped on the live island. The Mac's copies share its state, so theirs do.
    - The turn of the year plays on every copy, at the display's rate, as on the Mac (`NewYearCopy.swift` ↔ `src/replica/year.ts`). A copy's window is its resting footprint, so for the length of the showing Rust gives it the window an open card has, and every click goes through that to what is under it. The Mac draws the showing in a panel of its own, and the copy keeps the clicks on the card.
  - A folded-away island (with Never off) retracts to nothing against a PC's edge, so its copy draws nothing and takes no click; on the Mac the footprint stays clickable. A dropped bar stays a bar, and a docked copy keeps its 4 px strip and the click on its whole footprint, as on the Mac.
  - The zones of a carry are drawn over a copy. On the Mac a copy covers the zone at its own spot, because the zones' panel sits a level lower.
  - The map in Settings arranges the displays in physical pixels, as Windows' own display settings do, so a display at 150 % looks larger than one at 100 % of the same logical size. The Mac arranges them in points.
  - The map's way in from the keyboard: Enter or Space on a display opens its menu (ticks it, in Custom), and the menu key or Shift+F10 opens the menu anywhere. A screen reader hears the name, the spot and whether it is ticked. On the Mac it is VoiceOver's actions.
  - The drag hint is the Mac's sentence, "the notch, on a MacBook" included: a PC wording would be a string of its own.
- **Platform-forced, Linux:**
  - There is no cursor outside the island's own surface (Wayland), so "Follow the pointer" cannot follow it: the island stays on the output it is on, the main one at launch.
  - A carry stays on the output it began on, for the same reason. Settings' map of the displays moves it to another, and so does a click on a resting copy, in Every display and Custom.
  - A display is keyed by GDK's name for its output, twins numbered left to right as the Mac numbers displays that share a ColorSync UUID: tao gives nothing steadier. Windows keys one by its monitor's device path, which outlives a reboot.
  - GNOME has no layer-shell, so there the island is an ordinary window and the window manager decides where it goes: a spot, a dock and a carry all depend on it honouring the position asked for. Resting copies are ordinary windows there too.

## Phases

Each phase is one branch, one PR into `notchy`, merged when CI is green.

| Phase | What changes |
|---|---|
| 0 | This checklist, the `CLAUDE.md` rule, page windows no longer fetch at launch, comparison tooling |
| 1 | Settings looks like the Mac: sidebar, panes, light/dark, macOS controls, every existing row in its Mac pane |
| 2 | Settings flows: models, ChatGPT switch + clear data, service sign-in blocks, open shortcut, update window, tray |
| 3 | ChatGPT and the site drawn inside the island (child webview on Windows, glued window on Linux) |
| 4 | Island look: black cards, Mac sizes, resting tab/bar, displays, motion, ring visuals |
| 5 | Claude Code: approval card, Always, AskUserQuestion, finished files and diffs, terminal, AI Agents |
| 6 | Built-in chat (Markdown, providers, streaming) and message services (cards, inbox, Windows notifications) |
| 7 | Radial menu (Mac first, then Windows), Escape from any app, island behaviour and sounds |
| 8 | Feature views, Mochi wearing the user's character, welcome |
| 9 | Final side-by-side sweep; `windows/README.md` "What's different" reduced to the forced and owner-chosen items |

## Comparing the two

- **Mac references.** `bash scripts/capture-mac-reference.sh` captures the real Settings window, one pane at a time, in light and dark, into `design/captures/parity/`. That folder is gitignored: a Settings capture shows the account's names, server addresses and sign-in emails, so each Mac takes its own. Island views are rendered offscreen with ImageRenderer instead, from Phase 4 on.
- **Windows renders.** `cd windows && ./node_modules/.bin/vite`, then open `/dev/compare.html`. It shows a Mac capture beside any Windows page, side by side, as a difference overlay, or faded over it.
- **The real thing.** A side-by-side check on a Windows PC closes each phase. SSH cannot take Windows GUI screenshots, so that check runs in a session on the PC's own desktop.
