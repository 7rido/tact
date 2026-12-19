# First check on a PC: does the Windows helper start, and can it see the screen?
# It only LOOKS (hello, one observe). It sends no clicks or keys. Run from this folder:
#   powershell -ExecutionPolicy Bypass -File .\look-only-check.ps1
# Then send back look-only-result.txt (it lists button names from the window in front, nothing else).
$exe = Join-Path $PSScriptRoot "helper\antdrive-helper.exe"
$psi = New-Object System.Diagnostics.ProcessStartInfo $exe
$psi.UseShellExecute = $false; $psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
$psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
$env:ANTDRIVE_NO_REFOCUS = "1"
$p = [System.Diagnostics.Process]::Start($psi)
$out = @("ready: " + $p.StandardOutput.ReadLine())
# Each answer is the line with the same id (events and stray lines in between are skipped).
function Call($line) {
  $p.StandardInput.WriteLine($line); $p.StandardInput.Flush()
  $want = ($line | ConvertFrom-Json).id
  for ($i = 0; $i -lt 200; $i++) {
    $got = $p.StandardOutput.ReadLine()
    if ($null -eq $got) { return "(the helper closed its output)" }
    try { if (($got | ConvertFrom-Json).id -eq $want) { return $got } } catch {}
  }
  return "(no answer with id $want)"
}
$out += "hello: " + (Call '{"id":1,"cmd":"hello"}')
Start-Sleep -Seconds 2   # time to click on another window (e.g. Notepad) to look at
$obs = Call '{"id":2,"cmd":"observe","args":{"max_side":1280,"max_elements":40}}'
try {
  $o = ($obs | ConvertFrom-Json).result
  $out += "observe: app=" + $o.app.name + " window=" + $o.window.title + " picture=" + $o.image.width + "x" + $o.image.height + " elements=" + $o.elements.Count + " ms=" + ($o.timings_ms | ConvertTo-Json -Compress)
  $out += ($o.elements | Select-Object -First 15 | ForEach-Object { "  " + $_.id + " " + $_.role + " '" + $_.label + "' " + ($_.frame -join ",") })
  $out += "picture saved at: " + $o.image.path
} catch { $out += "observe failed: " + $obs }
# Reading words off the window in front (Windows' own text recognition): how many lines, and the first few.
$ocr = Call '{"id":11,"cmd":"observe","args":{"max_side":0,"ocr":true,"max_elements":1}}'
try {
  $r = ($ocr | ConvertFrom-Json).result
  $out += "words read: " + $r.seen.Count + " lines in " + $r.timings_ms.ocr + " ms"
  $out += ($r.seen | Select-Object -First 8 | ForEach-Object { "  " + $_.id + " '" + $_.text + "' " + ($_.frame -join ",") })
} catch { $out += "word reading failed: " + $ocr }
# Live view: the screen stream should be running a second after watch, and a region signature
# should come back (144 numbers).
[void](Call '{"id":15,"cmd":"watch","args":{"on":true,"max_side":1280,"film":true}}')
Start-Sleep -Milliseconds 1200
$sg = Call '{"id":16,"cmd":"region_sig","args":{"rect":[0,0,400,300]}}'
try { $r = ($sg | ConvertFrom-Json).result; $out += "live stream: frames so far " + $r.seq + " (expect about 10), region signature numbers " + @($r.sig).Count + " (expect 144), one screen picture took " + $r.grab_ms + " ms" } catch { $out += "live stream check failed: " + $sg }
[void](Call '{"id":17,"cmd":"watch","args":{"on":false,"film":false}}')
# Show me once, looking only: it starts and stops (click something in Notepad in between to see a
# step in the log if you like; nothing is done with it).
$rc = Call '{"id":19,"cmd":"record","args":{"on":true}}'
Start-Sleep -Milliseconds 300
$rc2 = Call '{"id":20,"cmd":"record","args":{"on":false}}'
$out += "show me once: start " + $rc + " stop " + $rc2
# The windows private mode walks, top first: notifications, Start and the taskbar should be listed
# (they then count as not shared and come out black).
$dw = Call '{"id":18,"cmd":"debug_windows"}'
try { $out += "windows private mode sees (program / kind):"; foreach ($w in ($dw | ConvertFrom-Json).result.windows) { $out += "  " + $w.exe + " / " + $w.class + " / " + ($w.rect -join ",") + " / " + $w.exstyle } } catch { $out += "window list failed: " + $dw }
# Private mode, looking only: with just Notepad shared, the picture should show Notepad's windows (if
# one is open) and nothing else; every other window, the taskbar and the desktop should be black.
[void](Call '{"id":12,"cmd":"privacy","args":{"apps":["notepad.exe"]}}')
$pv = Call '{"id":13,"cmd":"observe","args":{"max_side":1280,"max_elements":1}}'
[void](Call '{"id":14,"cmd":"privacy","args":{"apps":[]}}')
try { $r = ($pv | ConvertFrom-Json).result; $out += "private mode picture (only Notepad should show, the rest black): " + $r.image.path + " app in front: " + $r.app.name }
catch { $out += "private mode check failed: " + $pv }
$out += "session: " + (Call '{"id":3,"cmd":"session_state"}')
$out += "refusal check: " + (Call '{"id":4,"cmd":"act","args":{"actions":[{"action":"key","text":"shift+del"}]}}')
# File access, without changing anything: a list of the home folder (only how many items, no names),
# three things it must refuse, and a dry run that says what it would write but writes nothing.
function FileCheck($id, $what, $json) {
  $r = (Call ('{"id":' + $id + ',"cmd":"act","args":{"actions":[' + $json + ']}}') | ConvertFrom-Json).result.results[0]
  if ($r.ok) { return "files " + $what + ": ok " + ($r.output | Select-Object would, path, count | ConvertTo-Json -Compress) } else { return "files " + $what + ": refused (" + $r.error + ")" }
}
$out += FileCheck 6 "list home" '{"action":"files","op":"list","path":"~"}'
$out += FileCheck 7 "AppData (must be refused)" '{"action":"files","op":"list","path":"~/AppData"}'
$out += FileCheck 8 "Documents to the Recycle Bin, dry (must be refused)" '{"action":"files","op":"trash","path":"~/Documents","dry":true}'
$out += FileCheck 9 "write a .bat, dry (must be refused)" '{"action":"files","op":"write","path":"~/x.bat","text":"x","dry":true}'
$out += FileCheck 10 "write a note, dry (nothing is written)" '{"action":"files","op":"write","path":"~/tact-check.txt","text":"x","dry":true}'
[void](Call '{"id":5,"cmd":"shutdown"}')
$out | Out-File -Encoding utf8 -FilePath (Join-Path $PSScriptRoot "look-only-result.txt")
$out
