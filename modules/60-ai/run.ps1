#!/usr/bin/env pwsh
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if ($env:DEVENV_SKIP_NPM_INSTALL -eq '1') {
    Write-Output '60-ai: skipped (DEVENV_SKIP_NPM_INSTALL=1)'
    exit 0
}
if (-not (Get-Command node -ErrorAction SilentlyContinue)) {
    throw '60-ai: Node >=22.20 required; install Node via 30-toolchains'
}
& node (Join-Path $PSScriptRoot 'manage.cjs') install
exit $LASTEXITCODE
