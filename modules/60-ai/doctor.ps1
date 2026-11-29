#!/usr/bin/env pwsh
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if (-not (Get-Command node -ErrorAction SilentlyContinue)) {
    Write-Output 'FAIL 60-ai: Node >=22.20 MISSING'
    exit 1
}
& node (Join-Path $PSScriptRoot 'manage.cjs') doctor
exit $LASTEXITCODE
