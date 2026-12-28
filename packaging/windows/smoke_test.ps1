# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later
<#
.SYNOPSIS
    Installs the setup .exe silently, starts the installed game on every map
    with the simulated trainer, and uninstalls it again.
.DESCRIPTION
    Meant for a throwaway machine (the release workflow): the "--sim" run is the
    normal game and writes settings to %APPDATA%.
#>
param(
    [Parameter(Mandatory = $true)]
    [string]$Installer,
    [string]$InstallDir = (Join-Path ([IO.Path]::GetTempPath()) 'IndoraSmoke')
)
$ErrorActionPreference = 'Stop'

# What Godot prints when the export lost a file or the native library does not load,
# and the game when nobody told it its version.
$bad = 'SCRIPT ERROR|SHADER ERROR|Parse Error|Failed loading resource|Can.t open dynamic library|GDExtension dynamic library not found|Cannot open file .res:|Indora development build'

$setup = (Resolve-Path -LiteralPath $Installer).Path
$p = Start-Process -FilePath $setup -Wait -PassThru -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/CURRENTUSER', "/DIR=`"$InstallDir`""
if ($p.ExitCode -ne 0) { throw "Installer failed with exit code $($p.ExitCode)" }

foreach ($f in 'Indora.exe', 'Indora.pck', 'indora_native.dll', 'LICENSE', 'THIRD_PARTY_NOTICES.md', 'THIRD_PARTY_LICENSES.md', 'unins000.exe') {
    if (-not (Test-Path -LiteralPath (Join-Path $InstallDir $f))) { throw "Not installed: $f" }
}

# The CI machine has the Visual C++ runtime, a player's fresh Windows may not.
$latin1 = [Text.Encoding]::GetEncoding(28591)
$imports = $latin1.GetString([IO.File]::ReadAllBytes((Join-Path $InstallDir 'indora_native.dll')))
if ($imports -match '(?i)(vcruntime|msvcp)\d+(_\d+)?\.dll') { throw "indora_native.dll needs $($Matches[0])" }

$runs = [ordered]@{
    menu    = @('--sim')
    valley  = @('--route=lake')
    volcano = @('--route=ring', '--style=volcano')
    fantasy = @('--route=castle_loop', '--style=fantasy')
}
foreach ($name in $runs.Keys) {
    $log = Join-Path ([IO.Path]::GetTempPath()) "indora-smoke-$name.log"
    $gameArgs = @('--headless', '--quit-after', '600', '--log-file', "`"$log`"", '--') + $runs[$name]
    $p = Start-Process -FilePath (Join-Path $InstallDir 'Indora.exe') -ArgumentList $gameArgs -PassThru
    $null = $p.Handle   # without this PowerShell loses the exit code
    if (-not $p.WaitForExit(600000)) { $p.Kill(); throw "$name run did not finish" }
    $text = Get-Content -Raw -LiteralPath $log
    Write-Host "--- $name (exit $($p.ExitCode))"
    Write-Host $text
    if ($p.ExitCode -ne 0) { throw "$name run failed with exit code $($p.ExitCode)" }
    if ($text -match $bad) { throw "$name run printed: $($Matches[0])" }
}

$p = Start-Process -FilePath (Join-Path $InstallDir 'unins000.exe') -Wait -PassThru -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART'
if ($p.ExitCode -ne 0) { throw "Uninstaller failed with exit code $($p.ExitCode)" }
# The uninstaller hands over to a copy of itself and removes the files a moment later.
for ($i = 0; $i -lt 30 -and (Test-Path -LiteralPath (Join-Path $InstallDir 'Indora.exe')); $i++) { Start-Sleep -Seconds 1 }
if (Test-Path -LiteralPath (Join-Path $InstallDir 'Indora.exe')) { throw 'Uninstall left the game behind' }
Write-Host 'Installer smoke test passed.'
