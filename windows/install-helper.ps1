# Only for running Tact inside the Claude desktop app on Windows (instead of Tact.exe):
# puts the helper where the Tact page looks for it, %USERPROFILE%\.antdrive\bin\antdrive-helper.exe.
# Tact.exe doesn't need this; it carries its own helper.
$dest = Join-Path $env:USERPROFILE ".antdrive\bin"
New-Item -ItemType Directory -Force -Path $dest | Out-Null
Copy-Item -Force (Join-Path $PSScriptRoot "helper\antdrive-helper.exe") (Join-Path $dest "antdrive-helper.exe")
Write-Host "Tact helper installed in $dest"
