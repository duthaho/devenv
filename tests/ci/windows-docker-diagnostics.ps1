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
    Write-Output "DOCKER_SERVER_QUERY_EXIT=$LASTEXITCODE"
    $serverInfo | ForEach-Object {
        if ([string]$_ -match '^SERVER_OS=\w+ SERVER_VERSION=[\w.+-]+$') { Write-Output ([string]$_) }
    }
    # Probe the exact command used by module 40 too. A formatted server query
    # can succeed even if the CLI's full info/rendering path fails.
    $rawInfo = @(& $dockerCommand.Source info 2>&1)
    $probeSucceeded = $?
    $infoExit = $LASTEXITCODE
    if (-not $probeSucceeded -and $infoExit -eq 0) { $infoExit = 'not-started' }
    Write-Output "DOCKER_INFO_EXIT=$infoExit"
    if ($infoExit -ne 0) {
        $rawInfo | ForEach-Object {
            $line = [string]$_
            if ($line -match '(?i)^error|^fatal|error during connect|error response from daemon' -and
                $line -notmatch '(?i)password|secret|token|authorization|bearer|api[_-]?key') {
                $line = $line -replace '(?i)([a-z][a-z0-9+.-]*://)[^\s/@]+@', '${1}<redacted>@'
                Write-Output ('DOCKER_INFO_ERROR=' + $line.Substring(0, [Math]::Min(400, $line.Length)))
            }
        }
    }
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
