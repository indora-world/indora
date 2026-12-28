# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

# Locates the Godot 4 executable for run.ps1 and test.ps1 (dot-source this file).
# $env:GODOT wins if it is set; otherwise the newest winget install is used.
# -Console picks the console build (output in the terminal, exit codes).
function Find-Godot([switch]$Console) {
    if ($env:GODOT) { return $env:GODOT }
    $exe = Get-ChildItem "$env:LOCALAPPDATA\Microsoft\WinGet\Packages\GodotEngine.GodotEngine_*\Godot_v4*_win64*.exe" -ErrorAction SilentlyContinue |
        Where-Object { ($_.Name -like '*console*') -eq [bool]$Console } |
        Sort-Object Name | Select-Object -Last 1
    if (-not $exe) {
        throw 'Godot 4 not found: winget install GodotEngine.GodotEngine, or set $env:GODOT to the executable'
    }
    return $exe.FullName
}
