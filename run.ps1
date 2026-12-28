# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

# Builds the native extension and starts Indora.
#   .\run.ps1            play
#   .\run.ps1 -Editor    open the Godot editor
#   .\run.ps1 -Sim       play without the trainer: keyboard power, nothing saved
# Set $env:GODOT to use a Godot executable that was not installed with winget.
param([switch]$Editor, [switch]$Sim)
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
. "$root\tools\find_godot.ps1"

$godot = Find-Godot
Push-Location "$root\native"
try {
    cargo build
    if ($LASTEXITCODE -ne 0) { throw 'cargo build failed' }
} finally { Pop-Location }
if ($Editor) { & $godot --editor --path "$root\game" }
else {
    $cache = "$root\game\.godot\global_script_class_cache.cfg"
    $stamp = "$root\game\.godot\.import_stamp"
    $needsImport = (-not (Test-Path $cache)) -or (-not (Test-Path $stamp))
    if (-not $needsImport) {
        $stampTime = (Get-Item $stamp).LastWriteTimeUtc
        $newer = Get-ChildItem "$root\game" -Recurse -File -Force |
            Where-Object {
                $_.FullName -notlike "$root\game\.godot\*" -and
                $_.Extension -notin '.import', '.translation' -and
                $_.LastWriteTimeUtc -gt $stampTime
            } |
            Select-Object -First 1
        if ($newer) { $needsImport = $true }
    }
    if ($needsImport) {
        Write-Host "Importing Godot project assets..."
        & $godot --headless --path "$root\game" --import
        if ($LASTEXITCODE -ne 0) { throw 'godot import failed' }
        New-Item -ItemType File -Path $stamp -Force | Out-Null
        (Get-Item $stamp).LastWriteTimeUtc = [DateTime]::UtcNow
    }
    if ($Sim) { & $godot --path "$root\game" -- --sim }
    else { & $godot --path "$root\game" }
}
