$ErrorActionPreference = 'Continue'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices;
public static class Clip {
  [DllImport("user32.dll")] public static extern IntPtr GetClipboardOwner();
  [DllImport("user32.dll")] public static extern IntPtr GetOpenClipboardWindow();
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
}
'@
function Who([string]$when) {
  foreach ($k in 'GetClipboardOwner', 'GetOpenClipboardWindow') {
    $h = [Clip]::$k(); $p = [uint32]0; if ($h -ne [IntPtr]::Zero) { [void][Clip]::GetWindowThreadProcessId($h, [ref]$p) }
    "  $when $k $h pid=$p $((Get-Process -Id $p -ErrorAction SilentlyContinue).ProcessName)"
  }
}
"this shell is $PID, $([System.Threading.Thread]::CurrentThread.GetApartmentState())"
$photo = (Resolve-Path 'smoke/fotos/retrato.jpg').Path
function Fresh { powershell -NoProfile -STA -Command "Add-Type -AssemblyName System.Windows.Forms, System.Drawing; `$i = [System.Windows.Forms.Clipboard]::GetImage(); if (`$i) { '  another program sees ' + `$i.Width + 'x' + `$i.Height } else { '  another program sees no picture' }" }
foreach ($kind in 'debug', 'release') {
  $exe = "smoke/sonda/target/$kind/sonda.exe"
  "== $kind, untouched clipboard"; Who 'before'; & $exe $photo; Who 'after'; Fresh
  "== $kind, after some text"; cmd /c 'echo antes| clip'; Who 'before'; & $exe $photo; Fresh
  "== $kind, after this shell's own Clear(), the way roda.ps1 does it"; [System.Windows.Forms.Clipboard]::Clear(); Who 'before'
  $p = Start-Process $exe $photo -PassThru -NoNewWindow -RedirectStandardOutput "$env:TEMP\o.txt"
  Start-Sleep -Milliseconds 4000; Get-Content "$env:TEMP\o.txt"; "  finished: $($p.HasExited)"
  if (-not $p.HasExited) { [System.Windows.Forms.Application]::DoEvents(); Start-Sleep 2; Get-Content "$env:TEMP\o.txt"; "  finished after pumping: $($p.HasExited)" }
  Fresh
}
