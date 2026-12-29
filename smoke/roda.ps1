Add-Type -AssemblyName System.Windows.Forms, System.Drawing, UIAutomationClient, UIAutomationTypes
Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
public static class Win {
  public delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc f, IntPtr l);
  [DllImport("user32.dll")] public static extern bool EnumChildWindows(IntPtr p, EnumProc f, IntPtr l);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern IntPtr GetParent(IntPtr h);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int cmd);
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] public static extern void mouse_event(uint f, uint x, uint y, uint d, UIntPtr e);
  [DllImport("user32.dll")] public static extern bool GetGUIThreadInfo(uint tid, ref GUITHREADINFO info);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
  [StructLayout(LayoutKind.Sequential)] public struct GUITHREADINFO {
    public int cbSize; public int flags; public IntPtr hwndActive; public IntPtr hwndFocus;
    public IntPtr hwndCapture; public IntPtr hwndMenuOwner; public IntPtr hwndMoveSize;
    public IntPtr hwndCaret; public RECT rcCaret;
  }
  public static string ClassOf(IntPtr h) { var c = new StringBuilder(256); GetClassName(h, c, 256); return c.ToString(); }
  public static string TitleOf(IntPtr h) { var t = new StringBuilder(256); GetWindowText(h, t, 256); return t.ToString(); }
  public static string Describe(IntPtr h) {
    if (h == IntPtr.Zero) return "(none)";
    RECT r; GetWindowRect(h, out r);
    uint pid; GetWindowThreadProcessId(h, out pid);
    return string.Format("0x{0:X} pid={1} class={2} title=\"{3}\" visible={4} rect={5},{6} {7}x{8} parent=0x{9:X}",
      h.ToInt64(), pid, ClassOf(h), TitleOf(h), IsWindowVisible(h), r.L, r.T, r.R - r.L, r.B - r.T, GetParent(h).ToInt64());
  }
  public static string Foreground() { return Describe(GetForegroundWindow()); }
  // The window with the keyboard: the focus of the foreground thread.
  public static string Focus() {
    IntPtr fg = GetForegroundWindow();
    uint pid; uint tid = GetWindowThreadProcessId(fg, out pid);
    var info = new GUITHREADINFO(); info.cbSize = Marshal.SizeOf(info);
    if (!GetGUIThreadInfo(tid, ref info)) return "(unknown)";
    return Describe(info.hwndFocus);
  }
  public static List<string> Dump(uint want) {
    var lines = new List<string>();
    EnumWindows((h, l) => {
      uint pid; GetWindowThreadProcessId(h, out pid);
      if (pid != want) return true;
      lines.Add(Describe(h));
      EnumChildWindows(h, (c, l2) => { lines.Add("    " + Describe(c)); return true; }, IntPtr.Zero);
      return true;
    }, IntPtr.Zero);
    return lines;
  }
  // The island: the app's visible top-level window titled "Coucou".
  public static IntPtr Island(uint want) {
    IntPtr found = IntPtr.Zero;
    EnumWindows((h, l) => {
      uint pid; GetWindowThreadProcessId(h, out pid);
      if (pid == want && IsWindowVisible(h) && TitleOf(h) == "Coucou") { found = h; return false; }
      return true;
    }, IntPtr.Zero);
    return found;
  }
  public static RECT RectOf(IntPtr h) { RECT r; GetWindowRect(h, out r); return r; }
  // The pages on screen inside the island: visible webview hosts
  // smaller than the island's window.
  public static List<RECT> Pages(IntPtr island) {
    var list = new List<RECT>();
    RECT w; GetWindowRect(island, out w);
    EnumChildWindows(island, (c, l) => {
      if (GetParent(c) != island || ClassOf(c) != "WRY_WEBVIEW" || !IsWindowVisible(c)) return true;
      RECT r; GetWindowRect(c, out r);
      if ((r.R - r.L) < (w.R - w.L) && (r.R - r.L) > 0) list.Add(r);
      return true;
    }, IntPtr.Zero);
    return list;
  }
  [DllImport("user32.dll")] public static extern bool MoveWindow(IntPtr h, int x, int y, int w, int hh, bool repaint);
  public static IntPtr FindByClass(string cls) {
    IntPtr found = IntPtr.Zero;
    EnumWindows((h, l) => {
      if (IsWindowVisible(h) && ClassOf(h) == cls) { found = h; return false; }
      return true;
    }, IntPtr.Zero);
    return found;
  }
  public static void MinimizeConsoles() {
    EnumWindows((h, l) => {
      string c = ClassOf(h);
      if (IsWindowVisible(h) && (c == "CASCADIA_HOSTING_WINDOW_CLASS" || c == "ConsoleWindowClass")) ShowWindow(h, 6);
      return true;
    }, IntPtr.Zero);
  }
  public static void Click(int x, int y) {
    SetCursorPos(x, y);
    Thread.Sleep(400);
    Trace.Mark(string.Format("mouse down at {0},{1}", x, y));
    mouse_event(0x0002, 0, 0, 0, UIntPtr.Zero);
    Thread.Sleep(60);
    Trace.Mark("mouse up");
    mouse_event(0x0004, 0, 0, 0, UIntPtr.Zero);
  }
  // A press that stays down, moves sent as input rather than by
  // SetCursorPos (the page has to see them as pointer moves), and the
  // release: what carrying the island takes.
  [DllImport("user32.dll")] public static extern int GetSystemMetrics(int i);
  public static void Down(int x, int y) {
    SetCursorPos(x, y);
    Thread.Sleep(400);
    Trace.Mark(string.Format("mouse down at {0},{1}", x, y));
    mouse_event(0x0002, 0, 0, 0, UIntPtr.Zero);
  }
  public static void MoveTo(int x, int y) {
    int w = GetSystemMetrics(0), h = GetSystemMetrics(1);
    mouse_event(0x8001, (uint)(x * 65535 / (w - 1)), (uint)(y * 65535 / (h - 1)), 0, UIntPtr.Zero);
  }
  public static void Glide(int x0, int y0, int x1, int y1) {
    for (int i = 1; i <= 20; i++) {
      MoveTo(x0 + (x1 - x0) * i / 20, y0 + (y1 - y0) * i / 20);
      Thread.Sleep(25);
    }
    Trace.Mark(string.Format("moved to {0},{1}", x1, y1));
  }
  public static void Up() {
    Trace.Mark("mouse up");
    mouse_event(0x0004, 0, 0, 0, UIntPtr.Zero);
  }
}

// Every change of foreground window, keyboard focus and mouse
// capture on the desktop, as it happens, from a WinEvent hook on a
// thread of its own: which window took the keyboard, and when,
// relative to the clicks and keys the run sends.
public static class Trace {
  public delegate void WinEventProc(IntPtr hook, uint ev, IntPtr hwnd, int idObject, int idChild, uint thread, uint time);
  [DllImport("user32.dll")] static extern IntPtr SetWinEventHook(uint min, uint max, IntPtr mod, WinEventProc proc, uint pid, uint tid, uint flags);
  [DllImport("user32.dll")] static extern int GetMessage(out MSG m, IntPtr h, uint a, uint b);
  [DllImport("user32.dll")] static extern bool TranslateMessage(ref MSG m);
  [DllImport("user32.dll")] static extern IntPtr DispatchMessage(ref MSG m);
  [StructLayout(LayoutKind.Sequential)] public struct MSG { public IntPtr h; public uint msg; public IntPtr w; public IntPtr l; public uint time; public int x; public int y; }
  static WinEventProc keep;
  static System.IO.StreamWriter writer;
  static readonly object gate = new object();
  public static void Mark(string text) {
    lock (gate) { if (writer != null) writer.WriteLine(DateTime.Now.ToString("HH:mm:ss.fff") + " ** " + text); }
  }
  public static void Start(string path) {
    writer = new System.IO.StreamWriter(path); writer.AutoFlush = true;
    var t = new Thread(() => {
      keep = (hook, ev, hwnd, idObject, idChild, thread, time) => {
        string what;
        if (ev == 0x0003) what = "foreground";
        else if (ev == 0x8005) { if (idObject != 0 && idObject != -4) return; what = "focus"; }
        else if (ev == 0x0008) what = "capture start";
        else if (ev == 0x0009) what = "capture end";
        else return;
        lock (gate) { writer.WriteLine(DateTime.Now.ToString("HH:mm:ss.fff") + " " + what + ": " + Win.Describe(hwnd)); }
      };
      SetWinEventHook(0x0003, 0x0003, IntPtr.Zero, keep, 0, 0, 0);
      SetWinEventHook(0x0008, 0x0009, IntPtr.Zero, keep, 0, 0, 0);
      SetWinEventHook(0x8005, 0x8005, IntPtr.Zero, keep, 0, 0, 0);
      MSG m;
      while (GetMessage(out m, IntPtr.Zero, 0, 0) > 0) { TranslateMessage(ref m); DispatchMessage(ref m); }
    });
    t.IsBackground = true;
    t.Start();
  }
}
'@

$shots = Join-Path $env:RUNNER_TEMP 'shots'
New-Item -ItemType Directory -Force -Path $shots | Out-Null
$tree = Join-Path $shots 'windows.txt'
$script:proc = $null
[Trace]::Start((Join-Path $shots 'focus-trace.txt'))

function Shot([string]$name) {
  [Trace]::Mark("shot $name")
  $b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
  $bmp = New-Object System.Drawing.Bitmap $b.Width, $b.Height
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  $g.CopyFromScreen($b.Location, [System.Drawing.Point]::Empty, $b.Size)
  $bmp.Save((Join-Path $shots "$name.png"), [System.Drawing.Imaging.ImageFormat]::Png)
  $g.Dispose(); $bmp.Dispose()
  $lines = @("", "== $name  $(Get-Date -Format HH:mm:ss.fff)", "foreground: $([Win]::Foreground())", "keyboard:   $([Win]::Focus())")
  if ($script:proc -and -not $script:proc.HasExited) { $lines += [Win]::Dump([uint32]$script:proc.Id) } else { $lines += 'coucou is not running' }
  Add-Content -Path $tree -Value $lines
  "shot $name"
}

# How many Edge processes a WebView2 profile folder has running:
# ChatGPT's and WhatsApp's are built only when wanted, and ChatGPT's
# is closed again when it goes cold — so 0 at rest.
function ProfileProcs([string]$dir) {
  @(Get-CimInstance Win32_Process -Filter "Name = 'msedgewebview2.exe'" |
    Where-Object { $_.CommandLine -and $_.CommandLine.Contains($dir) }).Count
}

function Note([string]$text) {
  Add-Content -Path $tree -Value @("", "-- $text")
  [Trace]::Mark($text)
  "-- $text"
}

function IslandRect {
  if (-not $script:proc) { return $null }
  $h = [Win]::Island([uint32]$script:proc.Id)
  if ($h -eq [IntPtr]::Zero) { return $null }
  return [Win]::RectOf($h)
}

# A button of the island's, by its accessible name (the title it
# carries), through UI Automation. Returns its centre, or $null.
function FindButton([string]$name) {
  $h = [Win]::Island([uint32]$script:proc.Id)
  if ($h -eq [IntPtr]::Zero) { return $null }
  $root = [System.Windows.Automation.AutomationElement]::FromHandle($h)
  $cond = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::NameProperty, $name)
  for ($i = 0; $i -lt 10; $i++) {
    $el = $root.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $cond)
    if ($el) {
      $r = $el.Current.BoundingRectangle
      if ($r.Width -gt 0) { return @([int]($r.X + $r.Width / 2), [int]($r.Y + $r.Height / 2)) }
    }
    Start-Sleep -Milliseconds 500
  }
  return $null
}

# A button whose accessible name matches a wildcard pattern — the Now
# Playing disc is named after the track once one is playing.
function FindButtonLike([string[]]$patterns) {
  $h = [Win]::Island([uint32]$script:proc.Id)
  if ($h -eq [IntPtr]::Zero) { return $null }
  $root = [System.Windows.Automation.AutomationElement]::FromHandle($h)
  $cond = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ControlTypeProperty, [System.Windows.Automation.ControlType]::Button)
  for ($i = 0; $i -lt 10; $i++) {
    foreach ($el in $root.FindAll([System.Windows.Automation.TreeScope]::Descendants, $cond)) {
      $name = $el.Current.Name
      foreach ($p in $patterns) {
        if ($name -like $p) {
          $r = $el.Current.BoundingRectangle
          if ($r.Width -gt 0) { return @([int]($r.X + $r.Width / 2), [int]($r.Y + $r.Height / 2), $name) }
        }
      }
    }
    Start-Sleep -Milliseconds 500
  }
  return $null
}

# ── What this run looks at: a photo from Ato, the timer, the message field and
# the welcome's sign-ins, against a made-up Ato and Mattermost on this machine.
$here = $PSScriptRoot
Set-DisplayResolution -Width 1440 -Height 900 -Force -ErrorAction SilentlyContinue
Start-Sleep -Seconds 2
$s = [System.Windows.Forms.Screen]::PrimaryScreen
Note "screen $($s.Bounds.Width)x$($s.Bounds.Height), work area $($s.WorkingArea)"

$node = Start-Process node -ArgumentList "`"$here\ato-falso.mjs`"", "`"$here\fotos`"", "`"$shots\ato.log`"" -PassThru -WindowStyle Hidden -RedirectStandardError "$shots\ato.err"
$cfg = Join-Path $env:APPDATA 'Coucou'
New-Item -ItemType Directory -Force -Path $cfg | Out-Null
$settings = [System.IO.File]::ReadAllText("$here\settings-pronto.json")
function Ready { [System.IO.File]::WriteAllText((Join-Path $cfg 'settings.json'), $settings, (New-Object System.Text.UTF8Encoding $false)) }

if (Select-String -Path 'src-tauri/src/message_proto.rs' -Pattern 'ATO_(USER|SUPPORT|STORAGE)_SERVICE: &str = "https' -Quiet) { throw 'this copy still points at the real Ato: run hosts.py on it first' }
$exe = (Resolve-Path 'target/debug/coucou.exe').Path
$bytes = [System.IO.File]::ReadAllBytes($exe)
$sub = [BitConverter]::ToInt32($bytes, 0x3C) + 4 + 20 + 68
$bytes[$sub] = 2
[System.IO.File]::WriteAllBytes($exe, $bytes)
[Win]::MinimizeConsoles()

function Launch { $script:proc = Start-Process -FilePath $exe -PassThru; Note "launched as $($script:proc.Id)" }
function Quit {
  if ($script:proc) { Stop-Process -Id $script:proc.Id -Force -ErrorAction SilentlyContinue }
  Start-Sleep -Seconds 2
  Get-Process msedgewebview2 -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
  Start-Sleep -Seconds 2
  $script:proc = $null
}

# Anything on screen of the app's by its name, in whichever of its windows.
function Named([string[]]$patterns, [int]$tries = 6) {
  $mine = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ProcessIdProperty, [int]$script:proc.Id)
  $any = [System.Windows.Automation.Condition]::TrueCondition
  for ($i = 0; $i -lt $tries; $i++) {
    foreach ($w in [System.Windows.Automation.AutomationElement]::RootElement.FindAll([System.Windows.Automation.TreeScope]::Children, $mine)) {
      foreach ($el in $w.FindAll([System.Windows.Automation.TreeScope]::Descendants, $any)) {
        try { $name = $el.Current.Name; $r = $el.Current.BoundingRectangle; $off = $el.Current.IsOffscreen } catch { continue }
        if (-not $name -or $off -or $r.Width -le 0 -or [double]::IsInfinity($r.X)) { continue }
        foreach ($p in $patterns) {
          if ($name -like $p) { return @([int]($r.X + $r.Width / 2), [int]($r.Y + $r.Height / 2), $name) }
        }
      }
    }
    Start-Sleep -Milliseconds 400
  }
  return $null
}
# By name first; else where it is on a card, from its bottom right corner.
function Go([string[]]$patterns, [int]$dx = 0, [int]$dy = 0, [switch]$hover) {
  $p = Named $patterns 4
  if ($p) { Note "'$($p[2])' at $($p[0]),$($p[1])" }
  elseif ($dx) {
    $r = IslandRect
    if (-not $r) { Note "no island for '$patterns'"; return }
    $p = @(($r.R - $dx), ($r.B - $dy)); Note "'$patterns' has no name, going to $($p[0]),$($p[1]) (window $($r.L),$($r.T) to $($r.R),$($r.B))"
  } else { Note "'$patterns' not found"; return }
  if ($hover) { [Win]::MoveTo($p[0] - 3, $p[1]); Start-Sleep -Milliseconds 80; [Win]::MoveTo($p[0], $p[1]) } else { [Win]::Click($p[0], $p[1]) }
}
function Away { [Win]::MoveTo(200, 200); Start-Sleep -Milliseconds 60; [Win]::MoveTo(203, 203) }
function Rest([double]$s) { Start-Sleep -Milliseconds ([int]($s * 1000)) }
function Scene([string]$name) {
  $answer = (Invoke-WebRequest -UseBasicParsing "http://127.0.0.1:8799/push?scene=$name").Content
  Note "scene $name -> $answer"
}
function Keys([string]$k) { [System.Windows.Forms.SendKeys]::SendWait($k) }
function OpenIsland {
  $r = IslandRect
  if ($r) { [Win]::Click([int](($r.L + $r.R) / 2), [int]($r.B - 14)) }
}
function AddressTyped {
  $mine = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ProcessIdProperty, [int]$script:proc.Id)
  $edit = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ControlTypeProperty, [System.Windows.Automation.ControlType]::Edit)
  foreach ($w in [System.Windows.Automation.AutomationElement]::RootElement.FindAll([System.Windows.Automation.TreeScope]::Children, $mine)) {
    foreach ($el in $w.FindAll([System.Windows.Automation.TreeScope]::Descendants, $edit)) {
      try { if ($el.Current.Name -like '*URL*' -and -not $el.Current.IsOffscreen) { return $el.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).Current.Value } } catch {}
    }
  }
  return ''
}
function Dump-Names([string]$what) {
  $mine = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ProcessIdProperty, [int]$script:proc.Id)
  $names = foreach ($w in [System.Windows.Automation.AutomationElement]::RootElement.FindAll([System.Windows.Automation.TreeScope]::Children, $mine)) {
    foreach ($el in $w.FindAll([System.Windows.Automation.TreeScope]::Descendants, [System.Windows.Automation.Condition]::TrueCondition)) {
      try { $c = $el.Current; if ($c.Name -and -not $c.IsOffscreen) { "$($c.ControlType.ProgrammaticName) '$($c.Name)' $($c.BoundingRectangle)" } } catch {}
    }
  }
  Add-Content -Path (Join-Path $shots 'nomes.txt') -Encoding UTF8 -Value (@("== $what") + $names)
}

# The runner's own "paging file" notices sit on top and take the keyboard.
function ClearDesk {
  Get-Process | Where-Object { $_.ProcessName -ne 'explorer' } | Where-Object { $_.ProcessName -like 'SystemProperties*' -or $_.MainWindowTitle -in @('System Properties', 'Performance Options', 'Virtual Memory') } | ForEach-Object { Note "closing $($_.ProcessName) '$($_.MainWindowTitle)'"; Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue }
  [Win]::MinimizeConsoles()
}
ClearDesk

# The first start of all is slow; nothing is photographed.
Ready; Launch; Rest 18; Quit; [Win]::MinimizeConsoles()

# 1. The welcome, from nothing, in Portuguese, down to its sign-ins.
Set-Culture pt-BR; Set-WinUserLanguageList -LanguageList pt-BR -Force -ErrorAction SilentlyContinue
[System.IO.File]::WriteAllText((Join-Path $cfg 'settings.json'), $settings.Replace('"onboardingVersion":1', '"onboardingVersion":0').Replace('"userName":"Teste"', '"userName":""'), (New-Object System.Text.UTF8Encoding $false))
ClearDesk; Launch; Rest 9; Shot 'v0-boas-vindas'; Dump-Names 'welcome'
foreach ($n in 1..4) {
  Go @('Come*ar', 'Come*ar com*', 'Continuar', 'Vamos l*', 'Begin', 'Continue')
  Rest 2; Shot "v$n"
}
Dump-Names 'v4'
Go @('Continuar', 'Continue'); Rest 1.5; Shot 'v5'
Dump-Names 'v5'
if (Named @('Vamos conectar*') 3) { Note 'on the sign-ins' }
Go @('Ato*Conectar', 'Ato*'); Rest 1.2; Shot 'w1-ato'; Dump-Names 'ato open'
Go @('E-mail*', 'Email*'); Keys 'teste@exemplo.com.br'; Keys '{TAB}'; Keys 'senha-de-teste'; Rest 0.6; Shot 'w2-ato-preenchido'
Keys '{ENTER}'; Rest 0.9; Shot 'w3-ato-conectando'; Rest 4; Shot 'w4-ato-conectado'
Go @('Mattermost*Conectar', 'Mattermost*'); Rest 1.2; Shot 'w5-mattermost'; Dump-Names 'mattermost open'
Go @('URL do servidor*', 'Server URL*'); Rest 0.4; Keys '^a'; Keys 'http://127.0.0.1:8799/mm'; Keys '{TAB}'; Keys 'teste'; Keys '{TAB}'; Keys 'senha-de-teste'; Rest 0.5; Shot 'w6-mattermost-preenchido'
# Only ever to the made-up server: anything else in the address, and it is not sent.
$address = AddressTyped; Note "address typed: '$address'"
if ($address -eq 'http://127.0.0.1:8799/mm') { Keys '{ENTER}' } else { Note 'NOT signing in' }
Rest 4.5; Shot 'w7-os-dois-conectados'
Go @('Continuar', 'Continue'); Rest 2.5; Shot 'w8'
Go @('Continuar', 'Concluir', 'Come*ar*', 'Pronto*'); Rest 3; Shot 'w9-pronto'
"kept sign-ins:"; cmdkey /list | Select-String 'louisraille' | ForEach-Object { Note $_.Line.Trim() }
Quit

# 2. The photo. What the welcome signed in to is used; if it did not get that
# far, the made-up accounts are put where the app keeps them.
Ready
if (-not (cmdkey /list | Select-String 'ato-password')) {
  Note 'the welcome left no Ato sign-in: putting it in place'
  @{ 'ato-email' = 'teste@exemplo.com.br'; 'ato-password' = 'senha-de-teste' }.GetEnumerator() | ForEach-Object { cmdkey /generic:"$($_.Key).fr.louisraille.coucou" /user:"$($_.Key)" /pass:"$($_.Value)" | Out-Null }
}
if (-not (cmdkey /list | Select-String 'mattermost-password')) {
  Note 'the welcome left no Mattermost sign-in: putting it in place'
  @{ 'mattermost-url' = 'http://127.0.0.1:8799/mm'; 'mattermost-login' = 'teste'; 'mattermost-password' = 'senha-de-teste' }.GetEnumerator() | ForEach-Object { cmdkey /generic:"$($_.Key).fr.louisraille.coucou" /user:"$($_.Key)" /pass:"$($_.Value)" | Out-Null }
}
ClearDesk; Launch; Rest 12; Shot 'a0-inicio'; Dump-Names 'start'
Go @('Agora n*o'); Rest 2; Away; Rest 4; Shot 'a1-fechada'
$r = IslandRect; if ($r) { Note "closed island window $($r.L),$($r.T) to $($r.R),$($r.B)" }
Scene 'jpeg'; Rest 4; Shot 'b1-jpeg'; Dump-Names 'jpeg card'; Rest 14
Scene 'legenda'; Rest 3.5; Shot 'b2-legenda'
[System.Windows.Forms.Clipboard]::Clear()
$r = IslandRect; [Win]::MoveTo($r.R - 260, $r.B - 230); Rest 0.3; [Win]::MoveTo($r.R - 262, $r.B - 232); Rest 1.2; Shot 'b3-sobre-a-foto'
Go @('Ver em tamanho real') 43 410; Rest 3; Shot 'b4-aberta'
$open = Get-ChildItem (Join-Path $env:TEMP 'Notchy Photos') -Recurse -File -ErrorAction SilentlyContinue
foreach ($f in $open) { Note "photo on disk: $($f.FullName) $($f.Length) same as sent: $((Get-FileHash $f.FullName).Hash -eq (Get-FileHash "$here\fotos\retrato.jpg").Hash)" }
Get-Process | Where-Object { $_.MainWindowTitle -and $_.Id -ne $script:proc.Id } | ForEach-Object { Note "window open: $($_.ProcessName) '$($_.MainWindowTitle)'" }
Get-Process | Where-Object { $_.ProcessName -match 'mspaint|Photos|msedge$|OpenWith|chrome|iexplore|dllhost|firefox' } | Stop-Process -Force -ErrorAction SilentlyContinue
Rest 1; Away; Rest 14
Scene 'legenda'; Rest 3.5
$r = IslandRect; [Win]::Click($r.R - 260, $r.B - 230); Rest 1.5; Shot 'b5-copiando'
$img = $null; for ($i = 0; $i -lt 24 -and -not $img; $i++) { $img = [System.Windows.Forms.Clipboard]::GetImage(); if (-not $img) { Rest 0.4 } }
Shot 'b5-copiada'; if ($img) { $img.Save((Join-Path $shots 'copiada-de-volta.png'), [System.Drawing.Imaging.ImageFormat]::Png); Note "the picture came after $i looks" }
if ($img) { Note "clipboard holds a picture $($img.Width)x$($img.Height)" } else { Note 'clipboard holds no picture' }
Away; Rest 14
Scene 'gif'; Rest 3.5; Shot 'b6-gif'; Away; Rest 14
Scene 'png'; Rest 3.5; Shot 'b7-png'; Away; Rest 14

# 3. The timer, clicked where a person would.
Quit; ClearDesk; Launch; Rest 10; Go @('Agora n*o'); Rest 2; Away; Rest 3
OpenIsland; Rest 2; Shot 'c0-home'; Dump-Names 'home'
Go @('Timer', 'Timer de foco') 115 137; Rest 2; Shot 'c1-timer'; Dump-Names 'timer'
Go @('Minutos') 430 79; Rest 0.4; Keys '0'; Rest 1.2; Keys '{TAB}'; Rest 0.3; Keys '1'; Rest 0.15; Keys '8'; Rest 1.2; Shot 'c2-roda'
Go @('Come*ar') 154 34; Rest 3; Shot 'c3-contando'; Away; Rest 6; Shot 'c4-fechada'; Rest 10; Shot 'c5-esgotado'
Go @('Repetir') 407 40; Rest 1.5; Shot 'c6-repetir'; Away; Rest 19; Shot 'c7-esgotado'
Go @('Parar') 146 40; Rest 1.5; Shot 'c8-parado'
Go @('Fliperama*', '*Fliperama*', 'Toca*') 100 75; Rest 1.5; Shot 'c9-sons'; Dump-Names 'sounds'; Away; Rest 4

# 4. The field that writes to somebody.
# The debug build opens "New message" by itself, as a mascot's own menu does.
Quit; ClearDesk; $env:NOTCHY_SMOKE_VIEW = 'compose'; Launch; Rest 14; Shot 'd1-nova-mensagem'; Dump-Names 'compose'
Go @('Buscar por nome*'); Rest 0.5
Keys 'Ana'; Rest 2; Shot 'd2-ana'; Dump-Names 'ana'
Go @('Ana Beatriz Lima*', '*Ana Beatriz*'); Rest 1.8; Shot 'd3-campo'; Dump-Names 'field'
Keys 'Oi Ana, tudo certo por aqui'; Rest 0.6; Shot 'd4-escrita'; Keys '{ENTER}'; Rest 2; Shot 'd5-enviada'
Quit
Stop-Process -Id $node.Id -Force -ErrorAction SilentlyContinue
Copy-Item (Join-Path $env:LOCALAPPDATA 'Coucou\coucou.log') $shots -ErrorAction SilentlyContinue
Get-ChildItem $shots | Format-Table Name, Length
