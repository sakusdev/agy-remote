# SPDX-License-Identifier: AGPL-3.0-only
# Installs the latest agy-connector release of the sakusdev fork for Windows into
# %LOCALAPPDATA%\Programs\agy-connector.
#
#   irm https://sakus.org/agy/ps | iex
#
# Options (when run as a file): -Service (start at login via a Scheduled Task), -Dir <path>, -Version <tag>
# Environment: AGY_INSTALL_DIR, AGY_RELEASE_BASE.
#
# Fork note: this fork's releases are NOT signed (the upstream release key belongs to upstream),
# so unlike the upstream installer this script verifies only the release's checksums.txt, which
# catches a damaged or truncated download but proves nothing about who published the release.
param(
    [switch]$Service,
    [string]$Dir = $(if ($env:AGY_INSTALL_DIR) { $env:AGY_INSTALL_DIR } else { Join-Path $env:LOCALAPPDATA 'Programs\agy-connector' }),
    [string]$Version = ''
)
$ErrorActionPreference = 'Stop'
$repo = 'sakusdev/agy-remote'

if ($env:AGY_RELEASE_BASE) { $base = $env:AGY_RELEASE_BASE }
elseif ($Version) { $base = "https://github.com/$repo/releases/download/$Version" }
else {
    # Releases in this repo mix Android APKs and connector builds; resolve the newest connector-* tag.
    $releases = Invoke-RestMethod "https://api.github.com/repos/$repo/releases?per_page=20"
    $tag = ($releases | Where-Object { $_.tag_name -like 'connector-*' } | Select-Object -First 1).tag_name
    if (-not $tag) { throw "no connector release found in $repo" }
    Write-Host "Latest connector release: $tag"
    $base = "https://github.com/$repo/releases/download/$tag"
}

$arch = switch ($env:PROCESSOR_ARCHITECTURE) { 'AMD64' { 'x86_64' } 'ARM64' { 'aarch64' } default { throw "unsupported CPU $env:PROCESSOR_ARCHITECTURE" } }
$asset = "agy-connector-windows-$arch.zip"

$work = Join-Path ([IO.Path]::GetTempPath()) ("agy-install-" + [guid]::NewGuid())
New-Item -ItemType Directory -Force $work | Out-Null
try {
    Write-Host "Downloading $asset"
    Invoke-WebRequest "$base/$asset" -OutFile "$work\$asset" -UseBasicParsing
    Invoke-WebRequest "$base/checksums.txt" -OutFile "$work\checksums.txt" -UseBasicParsing
    $want = (Get-Content "$work\checksums.txt" | ForEach-Object { $p = $_ -split '\s+'; if ($p[1].TrimStart('*') -eq $asset) { $p[0] } } | Select-Object -First 1)
    if (-not $want) { throw "checksums.txt has no entry for $asset" }
    $have = (Get-FileHash "$work\$asset" -Algorithm SHA256).Hash.ToLower()
    if ($have -ne $want.ToLower()) { throw "checksum mismatch for $asset (expected $want, got $have)" }
    Write-Host 'Checksum OK'

    Expand-Archive "$work\$asset" -DestinationPath "$work\x" -Force
    if (-not (Test-Path "$work\x\agy-connector.exe")) { throw "$asset does not contain agy-connector.exe" }

    New-Item -ItemType Directory -Force $Dir | Out-Null
    $exe = Join-Path $Dir 'agy-connector.exe'
    # A running connector keeps its file: move it aside, then put the new one in place.
    if (Test-Path $exe) { Move-Item -Force $exe (Join-Path $Dir '.agy-connector.old.exe') }
    Copy-Item "$work\x\agy-connector.exe" $exe
    Write-Host "Installed $exe ($(& $exe --version))"
} finally {
    Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue
}

$userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
if (-not (($userPath -split ';') -contains $Dir)) {
    [Environment]::SetEnvironmentVariable('Path', ($userPath.TrimEnd(';') + ";$Dir"), 'User')
    $env:Path += ";$Dir"
    Write-Host "Added $Dir to your PATH (open a new terminal to use it)."
}

if ($Service) {
    $action = New-ScheduledTaskAction -Execute $exe -Argument 'up'
    $trigger = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1)
    Register-ScheduledTask -TaskName 'agy-connector' -Action $action -Trigger $trigger -Settings $settings -Force | Out-Null
    Start-ScheduledTask -TaskName 'agy-connector'
    Write-Host "agy-connector now starts at login (Scheduled Task 'agy-connector')."
} else {
    Write-Host ''
    Write-Host "Next: run 'agy-connector pair' and scan the QR code with the AGY Remote app."
}
