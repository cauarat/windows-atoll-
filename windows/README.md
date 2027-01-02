<div align="center">

<img src="src-tauri/icons/128x128.png" width="96" alt="Coucou icon">

# Coucou for Windows

**Mochi doesn't get a notch on a PC — so it lives in the corner by the clock instead.**

Approve Claude Code permissions, watch your session work, drop a file, chat with Claude, keep an eye on your services — without leaving what you're doing.

![Windows 10/11](https://img.shields.io/badge/Windows-10%2F11-0078D4?logo=windows)
![Tauri 2](https://img.shields.io/badge/Tauri-2-FFC131?logo=tauri&logoColor=black)
![Rust](https://img.shields.io/badge/Rust-backend-000?logo=rust)
![License: MIT](https://img.shields.io/badge/license-MIT-green)

</div>

<img src="screenshots/greeting.png" width="640" alt="Mochi waving hello at launch">

---

## Install

Both packages are on the
[latest Windows release](https://github.com/cauarat/windows-atoll-/releases/tag/windows-latest).

### The installer

Download **`Coucou-Windows-setup.exe`** and run it. It installs for the current
user only, so there is no admin prompt. It adds a Start Menu entry, and the last
page of the installer offers a Desktop icon — leave it ticked if you want
something to click.

### The portable .zip

Download **`Notchy-Windows-portable.zip`**, unzip it somewhere you will keep it,
and run `Notchy.exe`. Nothing is written outside your user profile.

`coucou-hook.exe` must stay next to `Notchy.exe` — that is the layout
`ensure_hook_exe()` falls back to, and it is what makes Claude Code hooks work
without an installer. Running it from inside the .zip does not work, because
Windows only extracts the file you double-click. `Create shortcuts.cmd` gives it
a Desktop icon and a Start Menu entry and, if you want, starts it when you sign
in — run it from a source checkout too, and it points at `target\release`.

### First run

Neither package is code-signed yet, and Windows has two separate guards that
react to that. They are not the same thing and they do not have the same fix.

**SmartScreen** — *"Windows protected your PC"*. Click **More info → Run
anyway**. This one has an override.

**Smart App Control** — *"Smart App Control blocked an app that might be
unsafe"*. **This one has no override**: the dialog offers only *OK* and *Get
apps from the Store*, and there is no per-app allowance. It blocks unsigned
code outright, the portable `.zip` included, because it inspects the
executable rather than the installer.

To run Coucou on a machine with Smart App Control on, turn it off:
**Settings → Privacy & security → Windows Security → App & browser control →
Smart App Control settings → Off**. Since the April 2026 update it can be
switched back on again afterwards; before that, turning it off was permanent
short of reinstalling Windows.

The real fix is an EV code-signing certificate, which Smart App Control
trusts on sight. An OV certificate also works but only once the build has
built up reputation, which takes weeks of installs.

There is no window and no taskbar entry. Mochi sits just above the taskbar in
the bottom-right corner, next to the clock, and in the notification area — and
it stays there. The compact bar is on screen for as long as Coucou runs, and
resting the mouse on it opens the island.

**Never**, beside **Settings… → General → Hide after**, is what keeps it out.
Turn it off and the bar retracts into the screen edge after that many seconds
of quiet, leaving an invisible strip behind: rest the mouse in that corner and
Mochi peeks back out. **Island sits at**, under **Settings… → Dynamic Island →
Behavior**, moves the whole thing to any of the six spots — the three along the
top edge and the three along the bottom.

Defender has previously flagged the unsigned NSIS installer as
`Trojan:Win32/Wacatac.H!ml`, a machine-learning false positive on unsigned Rust
binaries. The portable .zip has no NSIS stub and is the way around it; a real
fix needs a code-signing certificate.

## Using it

<img src="screenshots/compact.png" width="292" alt="The compact island, with the integration pills as mini Mochis">
<img src="screenshots/overview.png" width="640" alt="The overview: the focused integration on the left, the other pills on the right">
<img src="screenshots/approval.png" width="640" alt="A Claude Code permission request, with Deny and Allow">
<img src="screenshots/chat.png" width="640" alt="Chatting with Claude from the island">
<img src="screenshots/drop.png" width="640" alt="Mochi turned into a box, waiting for a file">

| What you do | What happens |
|---|---|
| Rest the mouse on the bar in the corner | The island opens |
| Rest the mouse in that corner, once the bar has hidden (**Never** off) | Mochi peeks back out of the edge |
| Click the small island | It opens |
| Click Mochi | It gets annoyed. Three times in a row and it goes dizzy |
| Rest the pointer on Mochi for two seconds | Hearts |
| Drag a file onto the island | Mochi turns into a box, swallows it, then offers to answer questions about it |
| `Esc` | Closes the island |
| Tray icon | Open, Settings…, Turn Coucou off, Quit — plus **Update to …** when there is one |

Everything else happens on its own: a Claude Code permission request opens the
island with **Deny / Allow**, a finished session shows what it did, and
your integrations sit in the coloured pills next to Mochi.

## Updates

Coucou keeps itself up to date. It asks GitHub every six hours whether a newer
release exists, and when there is one it appears as **Update to 0.1.5…** in the
menu by the clock and in **Settings → General → Updates**. One click downloads it, checks
its signature, installs it and restarts.

Nothing is downloaded and nothing restarts until you click that. Coucou answers
Claude Code permission requests, and a restart nobody asked for would drop
whichever request was waiting — so the choice stays yours.

The check is a plain request for one small JSON file on the releases page. It
carries no identifier, no install count and no usage of any kind, and it is the
only thing in Coucou that reaches a service you did not configure yourself.
Switch it off under **Settings → General → Updates** and the only check that ever happens
is the one you click.

Every package is signed. Coucou will not run an installer whose signature does
not match the key built into it, so a tampered or substituted download fails
verification and the copy you have keeps running.

**The portable .zip cannot replace itself** — installing over it would leave a
second copy in `%LOCALAPPDATA%` while the one on your screen stayed old. It says
a new version is out and opens the download page instead.

## Claude Code

Wiring the hooks up is a manual edit now. The settings window used to have
**Claude Code → Install hooks…**, with a diff and a dated backup; that section is
gone, and so is the Rust that wrote `%USERPROFILE%\.claude\settings.json`. Add the
entries yourself — `docs/INTEGRATIONS.md` §1 lists every event and its timeout,
and the command is the quoted exe path in forward slashes plus the event name.
An install made before this still works untouched.

The relay is a tiny executable, `coucou-hook.exe`, copied to
`%LOCALAPPDATA%\Coucou\bin\` at launch. It is given 300 ms to reach Coucou and
exits cleanly if the app is closed, slow or crashed — **a Claude Code session is
never blocked or slowed down by Coucou.** If nobody answers a permission request
in time, Coucou stays quiet and Claude Code asks in the terminal as usual.

It works from any terminal — Windows Terminal, PowerShell, VS Code, Git Bash.

## Chat and keys

**Settings… → Chat → Anthropic API** takes your Anthropic API key. Keys live in the **Windows
Credential Manager**, never on disk and never in the interface — the island can
only ask whether a key exists. Same for every integration key.

No telemetry. The only network requests Coucou makes are to the services you
configure yourself, to GitHub for updates, and one more, once: the speech model
below.

## Voice messages

A voice message from Ato, Mattermost or WhatsApp shows a player and, under it,
what was said. When the service has no transcript, this machine writes one: the page
decodes the audio, and `coucou-voice.exe`, a program of its own beside the app,
listens to it (whisper.cpp, on the processor). **The audio never leaves the
computer.** It is written in the language that is spoken, whatever the app's is.

The model it reads is 190 MB, so it does not travel in the installer. It is
downloaded once from Hugging Face, a minute after one of them connects,
checked against the hash in `voice/models.json`, and kept in
`%LOCALAPPDATA%\Coucou\voice\` (`~/.local/share/coucou/voice/` on Linux). On a
network that blocks huggingface.co, put the two files listed there in that folder
by hand. Until it is there, the card has the player and **Try again**.

It takes a couple of seconds for a short message, and about 500 MB of memory
which it gives back as soon as the text is out. Two builds of it ship:
`coucou-voice` for processors with AVX2 (since about 2015), and
`coucou-voice-basic`, much slower, for the others. The app asks the processor.

## Build it yourself

You need [Rust](https://rustup.rs), [Node 20+](https://nodejs.org), and the
**MSVC build tools** (Visual Studio Build Tools with "Desktop development with
C++", which brings CMake). WebView2 ships with Windows 10/11.

The program that writes down voice messages (`voice/`) also needs
[LLVM](https://releases.llvm.org) for libclang. It is built on its own before the
app, once, and kept until something in it changes. Without LLVM,
`npm run tauri dev` says so and carries on, and voice messages play without being
written down; `npm run pack` stops, unless `NOTCHY_VOICE=skip` is set.
`node scripts/check-voice.mjs` proves that what was built works.

```powershell
cd windows
npm install
npm run tauri dev      # live-reloading development build
npm run pack           # builds the installer and drops it in windows/release/
```

`npm run dev` alone serves the front end in an ordinary browser, which is enough
to work on the island's looks. It also serves `dev/upload-preview.html`, which
replays the whole file-drop choreography on a loop — the one part of the UI that
otherwise needs a real drag from Explorer to see — and `dev/nomochi-preview.html`,
which builds every card twice, with the characters on and off, so the gutter each
one leaves for a face can be read side by side. `dev/jarvis-preview.html` puts up
every Jarvis card, with made-up clients. None of these pages ship in the app.

`npm run pack` leaves two files in `windows/release/`, the same names the release
workflow publishes:

```
Notchy-Windows-X.Y.Z-setup.exe    the versioned installer
Notchy-Windows-setup.exe          the same file under the rolling name
```

Installing is optional — `target/release/coucou.exe` runs on its own. There is no
window in the taskbar and no console: the island in the corner of the screen and
the Mochi in the notification area are the whole app, and Quit lives in its menu.

The sounds, Mochi's 28 and the timer's alarms (`alarm-*.wav`), are the macOS app's own
files; they are never duplicated in this folder. The path is declared once, in `SOUNDS_DIR` at the top of
`vite.config.ts` — when they move to `shared/sounds/`, change that one line.

The app icon and the tray icon are drawn in code, like Mochi itself:

```powershell
npm run icons          # regenerates src-tauri/icons from scripts/gen-icons.mjs
```

### Layout

```
windows/
  src/                 island front end (TypeScript, no framework)
    mochi/             Mochi and the launch greeting, in Canvas 2D
    island/            state machine, hooks, integrations
    views/             every island view
    settings/          the settings window
  src-tauri/           Rust backend: window, named pipe, Claude API, usage
  hook/                coucou-hook.exe, the Claude Code relay
  portable/            what ships inside the portable .zip beside the binaries
  scripts/             icon generator
```

### Log

`%LOCALAPPDATA%\Coucou\coucou.log` — hook events, permission decisions,
connection problems. It stays on your machine.

## What's different from the Mac version

- No notch, so the island lives against a screen edge — bottom right by default,
  above the taskbar and next to the clock; the Mac's default, top centre, is the
  notch. Otherwise it goes where the Mac's does: press the middle of an open
  card's header, or the resting island, and move it. The zones it can snap to
  light up; let go along a side and it stands up as a tab there, anywhere else
  and it stays where you put it. Each display keeps its own spot. **Settings… →
  Dynamic Island → Behavior → Where Notchy sits** chooses the displays (follow
  the pointer, every display, the main display, or the ones you tick) and has a
  map of them to drag it around on.
- **It stays out.** There is no notch to disappear into here, so the resting
  bar simply sits in its corner rather than folding away — the Mac island is
  invisible at rest because the notch is already there, and a PC island that
  hid itself would be a thing you had to go and find. **Never**, beside
  **Hide after**, is on by default, and off is the old behaviour: the bar
  retracts into the edge after that many seconds of quiet and leaves the
  invisible wake strip. At a bottom corner the pointer then has to rest in that
  strip for a moment, because the corner is also the route to the clock and the
  tray. The Mac has the same **Never** button, off by default there.
- **And it costs nothing while it sits there.** Resting, the window shrinks to
  the bar itself, which parks the 60 Hz cursor poll exactly as folding away used
  to — hovering the bar is then the page's own job. What is left running is
  Mochi breathing on a 20 px canvas, which is the thing you asked to keep.
- Permission approval works from **any** terminal; the Mac build only listens to
  VS Code sessions.
- Not in this version: sending a file by email, dragging Mochi onto a window to
  attach it as context, and jumping to a specific terminal window — "Open
  terminal" opens the working folder in VS Code when `code` is on your `PATH`.
- The site and ChatGPT are drawn inside the island, as on the Mac: on Windows
  each is a second WebView2 inside the island's own window (Tauri's
  multiwebview, `web.rs`), laid over the card the island draws for it. Linux
  cannot put a webview over part of a window, so there each is a borderless
  window laid over the same card — and on Wayland, which does not let an app
  place its windows, wherever the compositor puts it. ChatGPT keeps its own
  browser profile, as on the Mac, so it asks you to sign in once more after
  the update that moved it. The site is set under **Settings → Dynamic Island →
  Content → Site**, and ChatGPT under **Settings → Chat → ChatGPT (website)**.
- The AI Agents dashboard has no Session and Week gauges: those come from
  Claude Code's statusline relay, which this build has no side of yet.
  Everything else on it — spend, trend, models, projects, thirteen weeks of
  activity — is read from Claude Code's transcripts, exactly as on the Mac.
  Its disc on the island's border is affected too: the Mac draws the five-hour
  window as an arc around the sparkles, and with no window to read the mark is
  drawn on its own.
- The ring is dealt differently on a fresh install. The Mac alternates its pills
  left and right and leaves the dashboard underneath; here the message services
  go down the near side and the player joins the dashboard in the row. Claude
  Code gets no disc on either platform, and is a line away in the ring editor on
  both. Everything after the first edit is whatever you arranged.

Replies carry files on both platforms — dropped on the open card, pasted,
chosen with the paperclip, or recorded with the microphone beside it — to
Mattermost, to Ato (uploaded to Actuar's storage first, then named in the
message, the console's own way; see `ato.rs`) and to WhatsApp.

WhatsApp is WhatsApp Web in a window of its own (`whatsapp.rs`), hidden
except while the QR code is being scanned from Settings (the welcome draws the
code in its own window instead), and blank until the pill is on and this machine
has been linked. It runs the same
`shared/whatsapp-bridge.js` the Mac injects. Unlike the Mac, the page gets no
IPC: it rings by changing its title and Rust drains its outbox with
`eval_with_callback`, so web.whatsapp.com never becomes a remote origin with a
way into the app's commands.

The microphone records a voice note into the reply, and the chip plays it back
before it goes. WebView2 and WebKitGTK both ask before opening a microphone,
and a chrome-less island is the worst place for their prompt, so
`Builder::on_permission_request` in `lib.rs` answers it — for the microphone,
in the island window, nowhere else. On Linux there is a second half:
`WebKitSettings:enable-media-stream` is off by default and wry never sets it,
so `platform::enable_media_stream` does, and capture needs
`gstreamer1.0-pulseaudio` installed or there is no source to open. The switch
underneath all of it is not Coucou's to answer: **Settings → Privacy &
security → Microphone → Let desktop apps access your microphone**. With that
off the recording fails whatever Coucou says, and the card says so.

The clip is an `.m4a` where the webview will record one, and a 16 kHz mono WAV
where it will not — which is most WebView2 builds, since they offer only
WebM/Opus. `.webm` cannot be sent as it stands: the server reads a file's type
from its name and every MIME table calls that one video, so a voice note would
reach the customer as a video. Re-encoding in the webview is the fix, and it is
why `.webm` is deliberately absent from the audio extensions in
`core/attachments.ts`.

The file picker is the one place Coucou calls something other than its own
command — `tauri-plugin-dialog`, noted as a deliberate exception in
`capabilities/default.json`. Reading the chosen file still goes through
Coucou's own `ingest_file`, and so do the bytes of a recording.

## Linux

The same app builds for Linux: everything that differs lives in
`src-tauri/src/platform/`, and the relay's transport in `hook/src/unix.rs`.

```bash
sudo apt install build-essential pkg-config \
  libwebkit2gtk-4.1-dev libgtk-layer-shell-dev libayatana-appindicator3-dev \
  librsvg2-dev libssl-dev libdbus-1-dev patchelf \
  gstreamer1.0-plugins-base gstreamer1.0-plugins-good gstreamer1.0-pulseaudio \
  cmake libclang-dev
npm install
npm run tauri dev      # live-reloading development build
npm run pack           # AppImage, .deb and .rpm in windows/release/
```

What changes on Linux:

- **The island** is a gtk-layer-shell overlay anchored where you put it, on
  compositors that support it: COSMIC, KDE Plasma, Hyprland, Sway
  and other wlroots compositors. At the top it sits over any panel, the way the
  Mac island sits in the notch; at the bottom it keeps clear of one, so it rests
  on your panel rather than covering its clock. GNOME has no layer-shell, so there the island
  is a regular window, and where it goes is the window manager's call.
  `COUCOU_LAYER_SHELL=0` forces that mode anywhere.
- **Click-through** is the window's input region, kept equal to the island
  shape, so the compositor sends every other click to what is underneath.
- **Mochi's eyes** follow the pointer only while it is over the island: Wayland
  gives no app the cursor position anywhere else. For the same reason the island
  cannot follow the pointer to another output, and a carried island stays on
  the output it was picked up on; the map in Settings moves it to another.
- **Claude Code hooks** go through `~/.local/share/coucou/bin/coucou-hook` and a
  Unix socket at `$XDG_RUNTIME_DIR/coucou.sock`. Both ends check that the other
  runs as the same user.
- **Keys** live in the Secret Service (GNOME Keyring, KWallet).
- **Files**: preferences in `~/.config/coucou/`, the log at
  `~/.local/share/coucou/coucou.log`.
- **Now Playing** reads nothing. Windows has GSMTC in the box — the same thing
  that draws the volume-key flyout — and the card is a view over it. The Linux
  equivalent is MPRIS over D-Bus, which is a dependency this app does not have
  yet, so the card shows what it shows with nothing playing. For the same
  reason it has no volume row (Windows reads the default output through
  IAudioEndpointVolume, `volume.rs`; Linux would need PulseAudio or PipeWire),
  its corner draws the note rather than the application's icon, and the Now
  Playing disc's second click brings nothing up.
- What the Windows build leaves out, this one does too: sending a file by
  email, dragging Mochi onto a window, and jumping to a specific terminal
  window — "Open terminal" opens the folder in VS Code.
