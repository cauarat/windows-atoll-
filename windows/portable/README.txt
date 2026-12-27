Notchy for Windows — portable
=============================

Mochi lives at the top centre of your screen and keeps an eye on your
Claude Code sessions.

This is the portable build: no installer, nothing written to Program Files,
nothing added to the registry unless you ask for it below.


Quick start
-----------

1. Unzip this folder somewhere you will keep it, for example
   C:\Users\<you>\Apps\Notchy
   Do NOT run it from inside the .zip — Notchy.exe needs the other .exe
   files sitting next to it, and Windows hides them when previewing an
   archive. coucou-hook.exe is for Claude Code; coucou-voice.exe and
   coucou-voice-basic.exe write down voice messages.

2. Double-click  Create shortcuts.cmd

   It puts a Notchy icon on your Desktop and in your Start Menu, and asks
   whether you also want it to start when you sign in. It writes only to
   your own user profile and needs no administrator rights.

   Run it again later to remove what it added.

3. Double-click the Notchy icon on your Desktop.

   There is no window and no taskbar entry. That is normal. Look for:
     - the island at the top centre of your screen (move the mouse up there)
     - the Mochi icon in the notification area, next to the clock

   Clicking the Desktop icon again, any time, brings Mochi back down.
   To close Notchy: right-click the Mochi icon by the clock -> Quit.

4. Right-click the notification-area icon -> Settings...
   -> Claude Code -> Install hooks...

   You will see the exact diff of what changes in
   %USERPROFILE%\.claude\settings.json and the path of the dated backup
   taken first. Nothing is written until you click. Your own hooks are
   never touched.

5. Start a Claude Code session in any terminal. Permission requests now
   appear in the island with Deny / Allow.


If Windows warns you
--------------------

These binaries are not code-signed yet. Windows has two separate guards
that react to that, and they do not have the same fix.

SmartScreen shows "Windows protected your PC".
  -> Click "More info", then "Run anyway".

Smart App Control shows "Smart App Control blocked an app that might be
unsafe", and offers no way past it -- no "run anyway", no per-app
allowance. Unzipping does not help: it inspects Notchy.exe itself.
  -> Settings > Privacy & security > Windows Security >
     App & browser control > Smart App Control settings > Off
     (Since the April 2026 update this can be switched back on later.)

If Microsoft Defender quarantines a file, it is a false positive on
unsigned Rust binaries. Report it at
https://www.microsoft.com/wdsi/filesubmission and, if you want to run it
meanwhile, add the folder under Windows Security -> Virus & threat
protection -> Manage settings -> Exclusions.


Updates
-------

The installer keeps itself up to date: it checks GitHub every few hours and
offers the new version from the notification-area icon, one click to install.

This portable build cannot do that. Replacing itself would mean running the
installer, which would put a second copy in %LOCALAPPDATA% and leave this
folder old -- so instead it tells you a new version is out and opens the
download page. Unzip the new one over this folder, keeping all the .exe
files together.

Turn the check off entirely under Settings... -> Updates.


Where things are
----------------

  Log       %LOCALAPPDATA%\Coucou\coucou.log
  Relay     %LOCALAPPDATA%\Coucou\bin\coucou-hook.exe   (copied on launch)
  Speech    %LOCALAPPDATA%\Coucou\voice\                (see below)
  Settings  %APPDATA%\Coucou\
  API keys  Windows Credential Manager (never on disk)

No telemetry. Notchy only talks to services you configure yourself.

The one exception is the speech model. Voice messages from Ato or Mattermost
are written down on this computer, and what is said never leaves it, but the
model that does it is 190 MB. Notchy downloads it once from huggingface.co,
soon after Ato or Mattermost connects.


Uninstalling
------------

Run "Create shortcuts.cmd" and choose remove, quit Notchy from the
notification-area icon, then delete this folder. To also remove the hooks,
use Settings... -> Claude Code -> Uninstall hooks first. The speech model
goes with %LOCALAPPDATA%\Coucou\voice\.
