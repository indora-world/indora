# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

# Runs every automated check: the source check (headers, line endings), the
# Rust tests of the extension and the server, and the headless Godot suites in
# game/tests. test_online rides against a temporary local server (in-memory
# database, port 17351), started here and stopped afterwards.
# Exit code 0 only if all of them pass.
#   .\test.ps1              everything
#   .\test.ps1 -GodotOnly   only the Godot suites (the extension must be built;
#                           test_online then skips the server part)
# The suites drive the game's simulator only: they never scan for or control a
# Bluetooth trainer.
param([switch]$GodotOnly)
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
. "$root\tools\find_godot.ps1"

$godot = Find-Godot -Console
$failed = @()
if (-not $GodotOnly) {
    Write-Host '== sources'
    python -I "$root\tools\normalize_sources.py" "$root" --check
    if ($LASTEXITCODE -ne 0) { $failed += 'sources (run: python -I tools\normalize_sources.py .)' }
    python -I "$root\tools\legal_doc.py" "$root" --check
    if ($LASTEXITCODE -ne 0) { $failed += 'legal notices (run: python -I tools\legal_doc.py .)' }
    python -I "$root\tools\ai_label.py" "$root" --check
    if ($LASTEXITCODE -ne 0) { $failed += 'AI labels (run: python -I tools\ai_label.py .)' }
    python -I "$root\tools\split_textures.py" "$root\game\assets" --check
    if ($LASTEXITCODE -ne 0) { $failed += 'textures stored twice (run: python -I tools\split_textures.py)' }
    Write-Host '== third-party notices'
    python -I "$root\tools\third_party_notices.py" "$root" --godot "$godot" --check
    if ($LASTEXITCODE -ne 0) { $failed += 'third-party notices (run: python -I tools\third_party_notices.py .)' }
    Write-Host '== cargo test'
    Push-Location "$root\native"
    try {
        cargo build
        if ($LASTEXITCODE -ne 0) { throw 'cargo build failed' }
        cargo test
        if ($LASTEXITCODE -ne 0) { $failed += 'cargo test' }
    } finally { Pop-Location }
    Write-Host '== server: fmt, clippy, test'
    Push-Location "$root\server"
    try {
        cargo fmt --check
        if ($LASTEXITCODE -ne 0) { $failed += 'server fmt (run: cargo fmt)' }
        cargo clippy --all-targets --quiet -- -D warnings
        if ($LASTEXITCODE -ne 0) { $failed += 'server clippy' }
        cargo test --quiet
        if ($LASTEXITCODE -ne 0) { $failed += 'server test' }
        cargo build --quiet
        if ($LASTEXITCODE -ne 0) { throw 'server build failed' }
    } finally { Pop-Location }
}

# A throwaway server for test_online: nothing is stored, the key is new each time.
$server = $null
$serverUrl = 'http://127.0.0.1:17351'
$serverExe = "$root\server\target\debug\indora-server.exe"
if (-not $GodotOnly -and (Test-Path $serverExe)) {
    $env:INDORA_BIND = '127.0.0.1:17351'
    $env:INDORA_DATABASE = ':memory:'
    $env:INDORA_KEY_FILE = 'ephemeral'
    $env:INDORA_WORLD_DIR = "$root\server\data\maps"
    try {
        $server = Start-Process -FilePath $serverExe -PassThru -WindowStyle Hidden `
            -RedirectStandardError "$root\server\target\test-server.log" -RedirectStandardOutput "$root\server\target\test-server.out"
    } finally {
        Remove-Item Env:INDORA_BIND, Env:INDORA_DATABASE, Env:INDORA_KEY_FILE, Env:INDORA_WORLD_DIR
    }
    $ready = $false
    for ($i = 0; $i -lt 50 -and -not $ready; $i++) {
        try { $ready = (Invoke-WebRequest "$serverUrl/readyz" -UseBasicParsing -TimeoutSec 1).StatusCode -eq 200 } catch { Start-Sleep -Milliseconds 200 }
    }
    if (-not $ready) { $failed += 'test server did not start (see server\target\test-server.log)' }
}
# Imports new assets and regenerates the translations from i18n/strings.csv.
& $godot --headless --path "$root\game" --import | Out-Null
try {
    foreach ($suite in Get-ChildItem "$root\game\tests\test_*.gd" | Sort-Object Name) {
        Write-Host "== $($suite.BaseName)"
        $extra = @()
        if ($suite.BaseName -eq 'test_online' -and $server) { $extra = @('--', "--server=$serverUrl") }
        & $godot --headless --path "$root\game" -s "tests/$($suite.Name)" @extra
        if ($LASTEXITCODE -ne 0) { $failed += $suite.BaseName }
    }
} finally {
    if ($server) { Stop-Process -Id $server.Id -ErrorAction SilentlyContinue }
}
if ($failed) {
    Write-Host "FAILED: $($failed -join ', ')" -ForegroundColor Red
    exit 1
}
Write-Host 'All checks passed.' -ForegroundColor Green
