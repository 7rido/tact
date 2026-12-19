# Opens Tact.exe on the screen (a stand-in home, a stand-in key, no model reachable) and saves a picture of
# the whole screen after it settles, so its window and floating button can be compared with the Mac's.
# For a throwaway Windows machine (CI): it shows windows on the screen, and clicks nothing.
#   powershell -File tests\screenshot.ps1 <Tact.exe> <antdrive-helper.exe> <page folder> <out folder>
param([string]$Exe, [string]$Helper, [string]$Page, [string]$Out)
$ErrorActionPreference = "Stop"
$work = Join-Path $env:RUNNER_TEMP "tact-shot"
Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force -Path "$work/helper", "$work/home/.antdrive", $Out | Out-Null
Copy-Item $Exe $work; Copy-Item $Helper "$work/helper/"; Copy-Item -Recurse $Page "$work/page"
# The window, not the floating button only; no sounds; nothing to plan with.
'{"overlay": false, "speak": false, "sounds": false, "wake": false}' | Out-File -Encoding ascii "$work/home/.antdrive/prefs.json"
# ANTDRIVE_HL_CAPTURABLE: the button and the marks are normally left out of screen pictures (Tact's own too).
$env:TACT_HOME = "$work/home"; $env:ANTDRIVE_NO_REFOCUS = "1"; $env:ANTDRIVE_HL_CAPTURABLE = "1"; $env:TACT_PILL_LOG = Join-Path $Out "pill.jsonl"
# Every top-level window of a process: class, title, visible, where (to find the floating button).
Add-Type @"
using System; using System.Text; using System.Runtime.InteropServices; using System.Collections.Generic;
public static class Wins {
  delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc f, IntPtr l);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] static extern int GetWindowLong(IntPtr h, int i);
  public struct RECT { public int L, T, R, B; }
  [DllImport("user32.dll")] static extern IntPtr GetDC(IntPtr h);
  [DllImport("user32.dll")] static extern int ReleaseDC(IntPtr h, IntPtr dc);
  [DllImport("gdi32.dll")] static extern bool BitBlt(IntPtr d, int x, int y, int w, int h, IntPtr s, int sx, int sy, uint op);
  // SRCCOPY | CAPTUREBLT: layered windows (the floating button is one) are in the picture too.
  // (Graphics.CopyFromScreen refuses CaptureBlt in Windows PowerShell's .NET.)
  public static void Grab(IntPtr to, int x, int y, int w, int h) { IntPtr s = GetDC(IntPtr.Zero); BitBlt(to, 0, 0, w, h, s, x, y, 0x00CC0020 | 0x40000000); ReleaseDC(IntPtr.Zero, s); }
  public static List<string> Of(uint want) {
    var o = new List<string>();
    EnumWindows((h, l) => { uint pid; GetWindowThreadProcessId(h, out pid); if (pid == want) {
      var c = new StringBuilder(256); GetClassName(h, c, 256); var t = new StringBuilder(256); GetWindowText(h, t, 256); RECT r; GetWindowRect(h, out r);
      o.Add(String.Format("{0} '{1}' visible={2} rect={3},{4},{5},{6} exstyle=0x{7:x}", c, t, IsWindowVisible(h), r.L, r.T, r.R, r.B, GetWindowLong(h, -20))); } return true; }, IntPtr.Zero);
    return o;
  }
}
"@
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
function Shot($name) {
  $b = [System.Windows.Forms.SystemInformation]::VirtualScreen
  $bmp = New-Object System.Drawing.Bitmap $b.Width, $b.Height
  $g = [System.Drawing.Graphics]::FromImage($bmp); $hdc = $g.GetHdc(); [Wins]::Grab($hdc, $b.Left, $b.Top, $b.Width, $b.Height); $g.ReleaseHdc($hdc)
  $bmp.Save((Join-Path $Out $name), [System.Drawing.Imaging.ImageFormat]::Png); $g.Dispose(); $bmp.Dispose()
}
$p = Start-Process -FilePath (Join-Path $work (Split-Path $Exe -Leaf)) -WorkingDirectory $work -PassThru
Start-Sleep -Seconds 12; Shot "1-window.png"
"-- window mode" | Out-File -Encoding utf8 (Join-Path $Out "windows-1.txt"); [Wins]::Of([uint32]$p.Id) | Out-File -Append -Encoding utf8 (Join-Path $Out "windows-1.txt")
# A second Tact.exe start with the floating button instead of the window.
Stop-Process -Id $p.Id -Force; Start-Sleep -Seconds 2
'{"overlay": true, "speak": false, "sounds": false, "wake": false}' | Out-File -Encoding ascii "$work/home/.antdrive/prefs.json"
$p = Start-Process -FilePath (Join-Path $work (Split-Path $Exe -Leaf)) -WorkingDirectory $work -PassThru
Start-Sleep -Seconds 12; Shot "2-button.png"
[Wins]::Of([uint32]$p.Id) | Out-File -Encoding utf8 (Join-Path $Out "windows.txt")
Get-Content (Join-Path $Out "windows.txt")
Stop-Process -Id $p.Id -Force
Get-ChildItem $Out
