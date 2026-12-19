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
$env:TACT_HOME = "$work/home"; $env:ANTDRIVE_NO_REFOCUS = "1"
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
function Shot($name) {
  $b = [System.Windows.Forms.SystemInformation]::VirtualScreen
  $bmp = New-Object System.Drawing.Bitmap $b.Width, $b.Height
  $g = [System.Drawing.Graphics]::FromImage($bmp); $g.CopyFromScreen($b.Left, $b.Top, 0, 0, $bmp.Size)
  $bmp.Save((Join-Path $Out $name), [System.Drawing.Imaging.ImageFormat]::Png); $g.Dispose(); $bmp.Dispose()
}
$p = Start-Process -FilePath (Join-Path $work (Split-Path $Exe -Leaf)) -WorkingDirectory $work -PassThru
Start-Sleep -Seconds 12; Shot "1-window.png"
# A second Tact.exe start with the floating button instead of the window.
Stop-Process -Id $p.Id -Force; Start-Sleep -Seconds 2
'{"overlay": true, "speak": false, "sounds": false, "wake": false}' | Out-File -Encoding ascii "$work/home/.antdrive/prefs.json"
$p = Start-Process -FilePath (Join-Path $work (Split-Path $Exe -Leaf)) -WorkingDirectory $work -PassThru
Start-Sleep -Seconds 12; Shot "2-button.png"
Stop-Process -Id $p.Id -Force
Get-ChildItem $Out
