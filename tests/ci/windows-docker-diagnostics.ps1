param([Parameter(Mandatory)][string]$Phase)

# Observations only. Docker health is still enforced by the real bootstrap.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Continue'
Write-Output "::group::Windows Docker diagnostics: $Phase"
Write-Output "PHASE=$Phase IMAGE=$env:ImageVersion"
Write-Output "DOCKER_HOST_SET=$([bool]$env:DOCKER_HOST) DOCKER_CONTEXT_SET=$([bool]$env:DOCKER_CONTEXT)"
$nodeCommand = Get-Command node -ErrorAction SilentlyContinue
if ($nodeCommand) {
    Write-Output "NODE_PATH=$($nodeCommand.Source)"
    & $nodeCommand.Source --version
}
$dockerCommand = Get-Command docker -ErrorAction SilentlyContinue
if ($dockerCommand) {
    Write-Output "DOCKER_PATH=$($dockerCommand.Source)"
    & $dockerCommand.Source --version
    & $dockerCommand.Source context show
    # Do not dump config, credentials, environment values or full server info.
    $serverInfo = @(& $dockerCommand.Source info --format 'SERVER_OS={{.OSType}} SERVER_VERSION={{.ServerVersion}}' 2>&1)
    $probeSucceeded = $?
    $infoExit = $LASTEXITCODE
    if (-not $probeSucceeded -and $infoExit -eq 0) { $infoExit = 'not-started' }
    $serverInfo | ForEach-Object {
        if ([string]$_ -match '^SERVER_OS=\w+ SERVER_VERSION=[\w.+-]+$') { Write-Output ([string]$_) }
    }
    Write-Output "DOCKER_INFO_EXIT=$infoExit"
} else {
    Write-Output 'DOCKER_COMMAND_MISSING'
}
if ($IsWindows) {
    Get-Service -Name docker,com.docker.service -ErrorAction SilentlyContinue |
        Select-Object Name,Status,StartType | Format-Table
}
Write-Output '::endgroup::'
# This is a diagnostic step, not a replacement for module 40's failing check.
exit 0
