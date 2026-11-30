. "$PSScriptRoot/TestHelper.ps1"

Describe 'Windows Docker CI diagnostics' {
    BeforeAll { . "$PSScriptRoot/TestHelper.ps1" }
    It 'records a failed info probe as data and never changes Docker state' {
        $stubs = Join-Path $TestDrive 'diagnostic-stubs'
        New-Item -ItemType Directory -Path $stubs | Out-Null
        $previousPath = $env:PATH
        $previousLog = $env:DEVENV_DIAGNOSTIC_CALLS
        $env:DEVENV_DIAGNOSTIC_CALLS = Join-Path $TestDrive 'docker-calls.log'
        if ($IsWindows) {
            @'
@echo off
echo %* >> "%DEVENV_DIAGNOSTIC_CALLS%"
if "%1"=="info" exit /b 1
exit /b 0
'@ | Set-Content (Join-Path $stubs 'docker.cmd') -Encoding ASCII
        } else {
            $stub = @'
#!/bin/sh
printf '%s \n' "$*" >> "$DEVENV_DIAGNOSTIC_CALLS"
[ "$1" = info ] && exit 1
exit 0
'@
            $stub.Replace("`r`n", "`n") | Set-Content (Join-Path $stubs 'docker') -NoNewline
            & chmod +x (Join-Path $stubs 'docker')
        }
        try {
            $env:PATH = $stubs + [IO.Path]::PathSeparator + $env:PATH
            $out = & pwsh -NoProfile -File (Join-Path $env:DEVENV_ROOT 'tests/ci/windows-docker-diagnostics.ps1') -Phase test 2>&1
            $LASTEXITCODE | Should -Be 0
            ($out -join "`n") | Should -Match 'DOCKER_INFO_EXIT=1'
            $calls = @(Get-Content $env:DEVENV_DIAGNOSTIC_CALLS | ForEach-Object { $_.Trim() })
            $calls.Count | Should -Be 4
            $calls[0] | Should -Be '--version'
            $calls[1] | Should -Be 'context show'
            $calls[2] | Should -Match '^info --format '
            $calls[3] | Should -Be 'info'
        } finally {
            $env:PATH = $previousPath
            $env:DEVENV_DIAGNOSTIC_CALLS = $previousLog
        }
    }
}
