. "$PSScriptRoot/TestHelper.ps1"

Describe '60-ai cross-platform reconciler' {
    BeforeAll {
        . "$PSScriptRoot/TestHelper.ps1"
    }
    It 'passes the shared install, doctor and idempotency regressions' {
        & node --test (Join-Path $env:DEVENV_ROOT 'tests/ai-manager.test.cjs')
        $LASTEXITCODE | Should -Be 0
    }
    It 'PowerShell runner honors the offline CI skip' {
        $previous = $env:DEVENV_SKIP_NPM_INSTALL
        try {
            $env:DEVENV_SKIP_NPM_INSTALL = '1'
            $out = & pwsh -NoProfile -File (Join-Path $env:DEVENV_ROOT 'modules/60-ai/run.ps1')
            $LASTEXITCODE | Should -Be 0
            $out | Should -Match 'DEVENV_SKIP_NPM_INSTALL=1'
        } finally { $env:DEVENV_SKIP_NPM_INSTALL = $previous }
    }
}

Describe '60-ai PowerShell bootstrap aliases' {
    BeforeAll {
        . "$PSScriptRoot/TestHelper.ps1"
        $script:aliasRoot = Join-Path $TestDrive 'repo'
        foreach ($dir in 'lib','config','modules/60-ai') {
            New-Item -ItemType Directory -Force (Join-Path $script:aliasRoot $dir) | Out-Null
        }
        Copy-Item (Join-Path $env:DEVENV_ROOT 'bootstrap.ps1') $script:aliasRoot
        foreach ($name in 'log','os','markers','menu','versions') {
            Copy-Item (Join-Path $env:DEVENV_ROOT "lib/$name.ps1") (Join-Path $script:aliasRoot 'lib')
        }
        Copy-Item (Join-Path $env:DEVENV_ROOT 'config/tool-versions.txt') (Join-Path $script:aliasRoot 'config')
        foreach ($runner in 'run.sh','run.ps1') {
            Copy-Item (Join-Path $env:DEVENV_ROOT "modules/60-ai/$runner") (Join-Path $script:aliasRoot 'modules/60-ai')
        }
    }
    It 'maps <Alias> to 60-ai despite old completion markers' -TestCases @(
        @{ Alias = '60-claude' }, @{ Alias = '65-ai-cli' }
    ) {
        param($Alias)
        $previousSkip = $env:DEVENV_SKIP_NPM_INSTALL
        $previousCache = $env:DEVENV_CACHE_DIR
        try {
            $env:DEVENV_SKIP_NPM_INSTALL = '1'
            $env:DEVENV_CACHE_DIR = Join-Path $TestDrive 'cache'
            New-Item -ItemType Directory -Force $env:DEVENV_CACHE_DIR | Out-Null
            Set-Content (Join-Path $env:DEVENV_CACHE_DIR "$Alias.done") 'old-sha'
            $out = & pwsh -NoProfile -File (Join-Path $script:aliasRoot 'bootstrap.ps1') -Only $Alias -NonInteractive 2>&1
            $LASTEXITCODE | Should -Be 0
            ($out -join "`n") | Should -Match '==> 60-ai'
            Test-Path (Join-Path $env:DEVENV_CACHE_DIR '60-ai.done') | Should -BeTrue
        } finally {
            $env:DEVENV_SKIP_NPM_INSTALL = $previousSkip
            $env:DEVENV_CACHE_DIR = $previousCache
        }
    }
}
