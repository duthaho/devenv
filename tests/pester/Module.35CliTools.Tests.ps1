. "$PSScriptRoot/TestHelper.ps1"

Describe '35-cli-tools selection and migration' {
    BeforeAll {
        . "$PSScriptRoot/TestHelper.ps1"
        $script:flags = @('DEVENV_CLOUD_WRANGLER','DEVENV_CLOUD_CLOUDFLARED','DEVENV_CLOUD_AWS',
            'DEVENV_PLATFORM_KUBECTL','DEVENV_PLATFORM_HELM','DEVENV_PLATFORM_OPENTOFU')
    }
    BeforeEach {
        $script:sandbox = New-DevenvTestSandbox
        $script:saved = @{}
        foreach ($flag in $script:flags) {
            $script:saved[$flag] = [Environment]::GetEnvironmentVariable($flag)
            [Environment]::SetEnvironmentVariable($flag, '0')
        }
        $script:fake = Join-Path $script:sandbox 'repo'
        New-Item -ItemType Directory -Force -Path "$script:fake/lib","$script:fake/modules/35-cli-tools" | Out-Null
        Copy-Item "$env:DEVENV_ROOT/bootstrap.ps1" $script:fake
        foreach ($name in 'log','os','markers','menu') { Copy-Item "$env:DEVENV_ROOT/lib/$name.ps1" "$script:fake/lib/" }
        $env:DEVENV_CLI_RUN_LOG = Join-Path $script:sandbox 'runs'
        'Add-Content $env:DEVENV_CLI_RUN_LOG "wrangler=$env:DEVENV_CLOUD_WRANGLER kubectl=$env:DEVENV_PLATFORM_KUBECTL"' |
            Set-Content "$script:fake/modules/35-cli-tools/run.ps1"
        '#!/usr/bin/env bash', 'echo "wrangler=$DEVENV_CLOUD_WRANGLER kubectl=$DEVENV_PLATFORM_KUBECTL" >> "$DEVENV_CLI_RUN_LOG"' |
            Set-Content "$script:fake/modules/35-cli-tools/run.sh"
    }
    AfterEach {
        foreach ($flag in $script:flags) { [Environment]::SetEnvironmentVariable($flag, $script:saved[$flag]) }
        Remove-Item Env:DEVENV_CLI_RUN_LOG -ErrorAction SilentlyContinue
        Remove-DevenvTestSandbox $script:sandbox
    }
    It 'maps old aliases despite old markers and adds tools without Force' {
        foreach ($alias in '35-cloud-cli','45-platform-cli') { Set-Content "$env:DEVENV_CACHE_DIR/$alias.done" 'old' }
        & pwsh -NoProfile -File "$script:fake/bootstrap.ps1" -Only 35-cloud-cli -NonInteractive
        $LASTEXITCODE | Should -Be 0
        $env:DEVENV_CLOUD_WRANGLER = '1'
        & pwsh -NoProfile -File "$script:fake/bootstrap.ps1" -Only 45-platform-cli -NonInteractive
        $LASTEXITCODE | Should -Be 0
        $env:DEVENV_PLATFORM_KUBECTL = '1'
        & pwsh -NoProfile -File "$script:fake/bootstrap.ps1" -Only 35-cli-tools -NonInteractive
        $LASTEXITCODE | Should -Be 0
        $out = & pwsh -NoProfile -File "$script:fake/bootstrap.ps1" -Only 35-cli-tools -NonInteractive 2>&1
        $LASTEXITCODE | Should -Be 0
        ($out -join "`n") | Should -Match 'up-to-date'
        @(Get-Content $env:DEVENV_CLI_RUN_LOG).Count | Should -Be 3
        Get-Content $env:DEVENV_CLI_RUN_LOG -Tail 1 | Should -Be 'wrangler=1 kubectl=1'
    }
    It 'invalidates markers when install skips are removed' {
        . "$env:DEVENV_ROOT/lib/markers.ps1"
        $env:DEVENV_SKIP_PLATFORM_CLI_INSTALL = '1'
        try {
            $before = Get-DevenvModuleSha "$env:DEVENV_ROOT/modules/35-cli-tools"
            $env:DEVENV_SKIP_PLATFORM_CLI_INSTALL = '0'
            Get-DevenvModuleSha "$env:DEVENV_ROOT/modules/35-cli-tools" | Should -Not -Be $before
        } finally { Remove-Item Env:DEVENV_SKIP_PLATFORM_CLI_INSTALL -ErrorAction SilentlyContinue }
    }
}

Describe '35-cli-tools PowerShell all subsets' {
    BeforeAll {
        . "$PSScriptRoot/TestHelper.ps1"
        . "$env:DEVENV_ROOT/lib/os.ps1"
        # Installers are tested above and in the existing Windows suites.
        # Here every subset uses existing executable stubs; any unintended
        # installer call produces an extra recorded version command or fails.
        $script:stubs = Join-Path $TestDrive 'stubs'
        New-Item -ItemType Directory -Path $script:stubs | Out-Null
        $script:commands = @('wrangler','cloudflared','aws','kubectl','helm','tofu')
        $script:flags = @('DEVENV_CLOUD_WRANGLER','DEVENV_CLOUD_CLOUDFLARED','DEVENV_CLOUD_AWS',
            'DEVENV_PLATFORM_KUBECTL','DEVENV_PLATFORM_HELM','DEVENV_PLATFORM_OPENTOFU')
        $script:origPath = $env:PATH
        $script:savedFlags = @{}
        foreach ($flag in $script:flags) { $script:savedFlags[$flag] = [Environment]::GetEnvironmentVariable($flag) }
        $env:DEVENV_CLI_CALLS = Join-Path $TestDrive 'calls'
        foreach ($command in $script:commands) {
            $version = if ($command -eq 'aws') { 'aws-cli/2.0.0' } else { 'v1.0.0' }
            if ($IsWindows) {
                "@echo off`necho $command>> `"%DEVENV_CLI_CALLS%`"`necho $version`nexit /b 0" |
                    Set-Content "$script:stubs/$command.cmd"
            } else {
                "#!/bin/sh`necho $command>> `"`$DEVENV_CLI_CALLS`"`necho $version" |
                    Set-Content "$script:stubs/$command"
                & chmod +x "$script:stubs/$command"
            }
        }
        $env:PATH = "$script:stubs$([IO.Path]::PathSeparator)$script:origPath"
    }
    AfterAll {
        $env:PATH = $script:origPath
        foreach ($flag in $script:flags) { [Environment]::SetEnvironmentVariable($flag, $script:savedFlags[$flag]) }
        Remove-Item Env:DEVENV_CLI_CALLS -ErrorAction SilentlyContinue
    }
    It 'invokes only selected tools for every one of 64 subsets' {
        foreach ($mask in 0..63) {
            Set-Content $env:DEVENV_CLI_CALLS '' -NoNewline
            $expected = @()
            foreach ($i in 0..5) {
                $value = ($mask -shr $i) -band 1
                [Environment]::SetEnvironmentVariable($script:flags[$i], "$value")
                if ($value) { $expected += $script:commands[$i] }
            }
            $originalError = [Console]::Error
            $messages = [IO.StringWriter]::new()
            try {
                [Console]::SetError($messages)
                & "$env:DEVENV_ROOT/modules/35-cli-tools/run.ps1" | Out-Null
            } finally { [Console]::SetError($originalError) }
            $actual = @(Get-Content $env:DEVENV_CLI_CALLS | Select-Object -Unique)
            # Existing platform tools only log their presence (no version call).
            foreach ($pair in @(@('kubectl','kubectl'),@('helm','Helm'),@('tofu','OpenTofu'))) {
                if ($messages.ToString() -match "INFO  $($pair[1]) already installed") { $actual += $pair[0] }
            }
            ($actual -join ',') | Should -Be ($expected -join ',') -Because "subset $mask"
        }
    }
}
