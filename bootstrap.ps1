#!/usr/bin/env pwsh
param(
    [string]$Only = '',
    [string]$Skip = '',
    [string]$From = '',
    [switch]$Force,
    [switch]$Reconfigure,
    [switch]$NonInteractive,
    [switch]$Help
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$Here = Split-Path -Parent $MyInvocation.MyCommand.Path
. "$Here/lib/log.ps1"
. "$Here/lib/os.ps1"
. "$Here/lib/markers.ps1"
. "$Here/lib/menu.ps1"

function Show-Usage {
@'
Usage: bootstrap.ps1 [flags]

Flags:
  -Only "m1,m2"          only run these modules
  -Skip "m1,m2"          skip these modules
  -From "name"           run starting from this module
  -Force                 ignore .done markers
  -Reconfigure           (re)open the first-run menu to pick optional modules + languages
  -NonInteractive        set $env:DEVENV_NON_INTERACTIVE = 1
  -Help                  print this help
'@
}

if ($Help) { Show-Usage; return }
if ($NonInteractive) { $env:DEVENV_NON_INTERACTIVE = '1' }

function Test-CsvContains { param($Needle, $Csv) return @($Csv -split ',' | Where-Object { $_.Trim() -eq $Needle }).Count -gt 0 }

# Selection aliases retained for one release.
$Only = (($Only -split ',' | ForEach-Object { if ($_ -in '60-claude','65-ai-cli') { '60-ai' } elseif ($_ -in '35-cloud-cli','45-platform-cli') { '35-cli-tools' } else { $_ } }) -join ',')
$Skip = (($Skip -split ',' | ForEach-Object { if ($_ -in '60-claude','65-ai-cli') { '60-ai' } elseif ($_ -in '35-cloud-cli','45-platform-cli') { '35-cli-tools' } else { $_ } }) -join ',')
if ($From -in '35-cloud-cli','45-platform-cli') { $From = '35-cli-tools' }
if ($From -in '60-claude','65-ai-cli') { $From = '60-ai' }

# First-run (or -Reconfigure) curated menu: pick optional modules + languages.
if (Test-DevenvMenuShouldShow -Reconfigure:$Reconfigure) {
    Invoke-DevenvMenu (Join-Path $Here 'modules/30-toolchains/mise.config.toml')
    if ($script:DevenvMenuSkip) {
        $Skip = if ($Skip) { "$Skip,$($script:DevenvMenuSkip)" } else { $script:DevenvMenuSkip }
    }
}

$os = Get-DevenvOs
Write-DevenvInfo "devenv bootstrap on $os"

$modulesDir = Join-Path $Here 'modules'
if (-not (Test-Path $modulesDir)) { Write-DevenvError "modules/ not found at $modulesDir"; exit 1 }

$mods = Get-ChildItem $modulesDir -Directory | Sort-Object Name
$reachedFrom = -not $From

$failed = $false
foreach ($mod in $mods) {
    $name = $mod.Name

    if ($From -and -not $reachedFrom) {
        if ($name -eq $From) { $reachedFrom = $true } else { Write-DevenvDebug "skip (before -From): $name"; continue }
    }
    if ($Only -and -not (Test-CsvContains $name $Only)) { Write-DevenvDebug "skip (not in -Only): $name"; continue }
    if ($Skip -and       (Test-CsvContains $name $Skip)) { Write-DevenvInfo "skip (in -Skip): $name"; continue }

    $runner = if ($os -eq 'windows') { 'run.ps1' } else { 'run.sh' }
    $runnerPath = Join-Path $mod.FullName $runner
    if (-not (Test-Path $runnerPath)) { Write-DevenvWarn "${name}: no $runner, skipping"; continue }

    $sha = Get-DevenvModuleSha -ModuleDir $mod.FullName
    if ($name -ne '60-ai' -and -not $Force -and $sha -and (Test-DevenvDone -Module $name -Sha $sha)) {
        Write-DevenvInfo "${name}: up-to-date (cached)"; continue
    }

    Write-DevenvInfo "==> $name"
    try {
        if ($runner -eq 'run.ps1') {
            & pwsh -NoProfile -File $runnerPath
        } else {
            & bash $runnerPath
        }
        if ($LASTEXITCODE -ne 0) { throw "$name exit $LASTEXITCODE" }
    } catch {
        Write-DevenvError "$name failed: $_"
        $failed = $true
        break
    }

    if ($sha -and -not (Test-DevenvDone -Module $name -Sha $sha)) { Set-DevenvDone -Module $name -Sha $sha }
}

if ($failed) {
    Write-DevenvError 'bootstrap aborted. Inspect ~/.cache/devenv/*.log, then re-run.'
    exit 1
}

function Set-DevenvCliShim {
    $bin = Join-Path $Here 'bin'
    $ps1 = Join-Path $bin 'devenv.ps1'
    if (-not (Test-Path $ps1)) { Write-DevenvWarn 'bin/devenv.ps1 missing; skipping CLI shim'; return }
    $shim = Join-Path $bin 'devenv.cmd'
    @"
@echo off
pwsh -NoProfile -File "$ps1" %*
"@ | Set-Content -Encoding ASCII -Path $shim
    Write-DevenvInfo "Wrote CLI shim $shim"

    $user = [Environment]::GetEnvironmentVariable('PATH', 'User')
    $onPath = $false
    if ($user) { $onPath = ($user -split ';') -icontains $bin }
    if ($onPath) {
        Write-DevenvInfo "$bin already in user PATH"
    } else {
        $newPath = if ($user) { "$user;$bin" } else { $bin }
        [Environment]::SetEnvironmentVariable('PATH', $newPath, 'User')
        Write-DevenvInfo "Added $bin to user PATH (restart shells to pick it up)"
    }
    Update-DevenvPath
}
Set-DevenvCliShim

Write-DevenvInfo 'bootstrap complete'
