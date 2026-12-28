# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

<#
.SYNOPSIS
    Authenticode-signs Windows PE binaries (.exe, .dll, .msi) using the
    configured signing provider ($env:SIGNING_PROVIDER).
.DESCRIPTION
    Supported SIGNING_PROVIDER values:
      - none (default): skips signing with a warning so unsigned builds succeed.
      - pfx:            uses signtool with WIN_CERT_PFX_BASE64 + WIN_CERT_PASSWORD.
      - azure:          uses Azure Artifact Signing (Trusted Signing) dlib.
      - esigner:        uses SSL.com CodeSignTool (Cloud HSM).
    Note: SignPath Foundation signing is invoked via the official GitHub Action
    in .github/workflows/release.yml rather than this local script.
#>
param(
    [Parameter(Mandatory = $true)]
    [string[]]$Files,
    [string]$Description = "Indora",
    [string]$Url = "https://github.com/indora-world/indora",
    [string]$TimestampUrl = "http://timestamp.digicert.com"
)

$ErrorActionPreference = 'Stop'

$provider = if ($env:SIGNING_PROVIDER) { $env:SIGNING_PROVIDER.Trim().ToLowerInvariant() } else { 'none' }

if ($provider -eq 'none' -or $provider -eq 'signpath') {
    Write-Host "::warning::Skipping local Authenticode signing (SIGNING_PROVIDER=$provider)."
    exit 0
}

function Find-SignTool {
    $cmd = Get-Command signtool.exe -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    $kits = Get-ChildItem "C:\Program Files (x86)\Windows Kits\10\bin\*\x64\signtool.exe" -ErrorAction SilentlyContinue |
        Sort-Object FullName -Descending | Select-Object -First 1
    if ($kits) { return $kits.FullName }
    throw "signtool.exe not found in PATH or Windows 10 SDK."
}

foreach ($f in $Files) {
    if (-not (Test-Path -LiteralPath $f)) {
        throw "File to sign does not exist: $f"
    }
}

switch ($provider) {
    'pfx' {
        if (-not $env:WIN_CERT_PFX_BASE64) { throw "WIN_CERT_PFX_BASE64 secret is required for SIGNING_PROVIDER=pfx." }
        if (-not $env:WIN_CERT_PASSWORD) { throw "WIN_CERT_PASSWORD secret is required for SIGNING_PROVIDER=pfx." }
        $signtool = Find-SignTool
        $pfxPath = Join-Path $env:RUNNER_TEMP "codesign_$([Guid]::NewGuid().ToString('N')).pfx"
        try {
            [IO.File]::WriteAllBytes($pfxPath, [Convert]::FromBase64String($env:WIN_CERT_PFX_BASE64))
            foreach ($f in $Files) {
                Write-Host "Signing $f (pfx)..."
                & $signtool sign /f $pfxPath /p $env:WIN_CERT_PASSWORD /fd SHA256 /tr $TimestampUrl /td SHA256 /d $Description /du $Url $f
                if ($LASTEXITCODE -ne 0) { throw "signtool sign failed for $f" }
                & $signtool verify /pa /v $f
                if ($LASTEXITCODE -ne 0) { throw "signtool verify failed for $f" }
            }
        } finally {
            if (Test-Path -LiteralPath $pfxPath) { Remove-Item -LiteralPath $pfxPath -Force }
        }
    }
    'azure' {
        foreach ($v in @('AZURE_SIGNING_ENDPOINT', 'AZURE_SIGNING_ACCOUNT', 'AZURE_SIGNING_CERT_PROFILE', 'AZURE_SIGNING_DLIB_PATH')) {
            if (-not (Get-Item "Env:$v" -ErrorAction SilentlyContinue)) {
                throw "Environment variable $v is required for SIGNING_PROVIDER=azure."
            }
        }
        $signtool = Find-SignTool
        $metaPath = Join-Path $env:RUNNER_TEMP "azure_signing_meta.json"
        @{
            Endpoint               = $env:AZURE_SIGNING_ENDPOINT
            CodeSigningAccountName = $env:AZURE_SIGNING_ACCOUNT
            CertificateProfileName = $env:AZURE_SIGNING_CERT_PROFILE
        } | ConvertTo-Json | Set-Content -Path $metaPath -Encoding UTF8
        try {
            foreach ($f in $Files) {
                Write-Host "Signing $f (Azure Artifact Signing)..."
                & $signtool sign /v /fd SHA256 /tr "http://timestamp.acs.microsoft.com" /td SHA256 /d $Description /du $Url /dlib $env:AZURE_SIGNING_DLIB_PATH /dmdf $metaPath $f
                if ($LASTEXITCODE -ne 0) { throw "Azure signtool sign failed for $f" }
                & $signtool verify /pa /v $f
                if ($LASTEXITCODE -ne 0) { throw "signtool verify failed for $f" }
            }
        } finally {
            if (Test-Path -LiteralPath $metaPath) { Remove-Item -LiteralPath $metaPath -Force }
        }
    }
    'esigner' {
        foreach ($v in @('ESIGNER_CREDENTIAL_ID', 'ESIGNER_USERNAME', 'ESIGNER_PASSWORD', 'ESIGNER_TOTP_SECRET')) {
            if (-not (Get-Item "Env:$v" -ErrorAction SilentlyContinue)) {
                throw "Environment variable $v is required for SIGNING_PROVIDER=esigner."
            }
        }
        $tool = Get-Command CodeSignTool.bat -ErrorAction SilentlyContinue
        if (-not $tool) { throw "CodeSignTool.bat not found on PATH." }
        foreach ($f in $Files) {
            Write-Host "Signing $f (SSL.com eSigner)..."
            & $tool.Source sign `
                -credential_id=$env:ESIGNER_CREDENTIAL_ID `
                -username=$env:ESIGNER_USERNAME `
                -password=$env:ESIGNER_PASSWORD `
                -totp_secret=$env:ESIGNER_TOTP_SECRET `
                -input_file_path=$f `
                -override=true
            if ($LASTEXITCODE -ne 0) { throw "CodeSignTool sign failed for $f" }
        }
    }
    default {
        throw "Unsupported SIGNING_PROVIDER '$provider'. Expected one of: none, pfx, azure, esigner, signpath."
    }
}
