. "$PSScriptRoot/TestHelper.ps1"

Describe 'lib/menu.ps1' {
    BeforeAll {
        . "$PSScriptRoot/TestHelper.ps1"
        . "$env:DEVENV_ROOT/lib/log.ps1"
        . "$env:DEVENV_ROOT/lib/markers.ps1"
        . "$env:DEVENV_ROOT/lib/menu.ps1"

        $script:cfg = Join-Path $TestDrive 'mise.config.toml'
        @'
# comment
[tools]
node    = "lts"
python  = "3.13"
go      = "1.24"
rust    = "stable"

[settings]
experimental = true
'@ | Set-Content -Path $script:cfg

        $env:DEVENV_CACHE_DIR = Join-Path $TestDrive 'cache'
        New-Item -ItemType Directory -Force -Path $env:DEVENV_CACHE_DIR | Out-Null
    }

    BeforeEach {
        $env:DEVENV_CLOUD_WRANGLER = $null
        $env:DEVENV_CLOUD_CLOUDFLARED = $null
        $env:DEVENV_CLOUD_AWS = $null
        $env:DEVENV_LANGS = $null
        $env:DEVENV_LANGS_SET = $null
        $env:DEVENV_GUI_ENABLED = $null
        $env:DEVENV_PLATFORM_KUBECTL = $null
        $env:DEVENV_PLATFORM_HELM = $null
        $env:DEVENV_PLATFORM_OPENTOFU = $null
        $script:DevenvMenuSkip = $null
    }

    AfterEach {
        'DEVENV_CLOUD_WRANGLER','DEVENV_CLOUD_CLOUDFLARED','DEVENV_CLOUD_AWS',
        'DEVENV_PLATFORM_KUBECTL','DEVENV_PLATFORM_HELM','DEVENV_PLATFORM_OPENTOFU' |
            ForEach-Object { Remove-Item "Env:$_" -ErrorAction SilentlyContinue }
    }

    It 'Get-DevenvMenuLangs lists [tools] keys in order' {
        (Get-DevenvMenuLangs $script:cfg) | Should -Be @('node','python','go','rust')
    }

    It 'Test-DevenvMenuShouldShow is false under DEVENV_NON_INTERACTIVE' {
        $env:DEVENV_NON_INTERACTIVE = '1'
        try { Test-DevenvMenuShouldShow -Reconfigure | Should -BeFalse }
        finally { Remove-Item Env:DEVENV_NON_INTERACTIVE }
    }

    It 'Invoke-DevenvMenu maps a selection to skip + langs' {
        Mock Invoke-DevenvGumChoose {
            if ($Header -like '*module*') { return @('50-ide','70-repos') }
            if ($Header -like '*lang*')   { return @('node','go') }
            return @()
        }
        Invoke-DevenvMenu $script:cfg
        $script:DevenvMenuSkip | Should -Not -Match '60-ai'
        $script:DevenvMenuSkip | Should -Match '80-gui'
        $script:DevenvMenuModules | Should -Not -Contain '60-ai'
        $script:DevenvMenuSkip | Should -Not -Match '50-ide'
        $env:DEVENV_LANGS | Should -Be 'node,go'
        $env:DEVENV_LANGS_SET | Should -Be '1'
        [string]::IsNullOrEmpty($env:DEVENV_GUI_ENABLED) | Should -BeTrue
    }

    It 'mandatory AI CLIs are absent from the optional menu' {
        $script:DevenvMenuModules | Should -Not -Contain '60-claude'
        $script:DevenvMenuModules | Should -Not -Contain '65-ai-cli'
        $script:DevenvMenuModules | Should -Not -Contain '60-ai'
    }

    It 'Invoke-DevenvMenu enables selected cloud CLI tools only' {
        Mock Invoke-DevenvGumChoose {
            if ($Header -like '*module*') { return @('35-cli-tools','50-ide') }
            if ($Header -like '*lang*') { return @('node') }
            if ($Header -like '*CLI tools*') { return @('wrangler') }
            return @()
        }
        Invoke-DevenvMenu $script:cfg
        $env:DEVENV_CLOUD_WRANGLER | Should -Be '1'
        $env:DEVENV_CLOUD_CLOUDFLARED | Should -Be '0'
        $env:DEVENV_CLOUD_AWS | Should -Be '0'
    }

    It 'Invoke-DevenvMenu enables selected platform CLI tools only' {
        Mock Invoke-DevenvGumChoose {
            if ($Header -like '*module*') { return @('35-cli-tools','50-ide') }
            if ($Header -like '*lang*') { return @('node') }
            if ($Header -like '*CLI tools*') { return @('kubectl') }
            return @()
        }
        Invoke-DevenvMenu $script:cfg
        $env:DEVENV_PLATFORM_KUBECTL | Should -Be '1'
        $env:DEVENV_PLATFORM_HELM | Should -Be '0'
        $env:DEVENV_PLATFORM_OPENTOFU | Should -Be '0'
    }

    It 'Invoke-DevenvMenu marks langs set even when none chosen' {
        Mock Invoke-DevenvGumChoose {
            if ($Header -like '*module*') { return @('50-ide') }
            return @()   # zero languages
        }
        Invoke-DevenvMenu $script:cfg
        $env:DEVENV_LANGS_SET | Should -Be '1'
        [string]::IsNullOrEmpty($env:DEVENV_LANGS) | Should -BeTrue
    }

    It 'Invoke-DevenvMenu enables gui when 80-gui chosen' {
        Mock Invoke-DevenvGumChoose {
            if ($Header -like '*module*') { return @('50-ide','80-gui') }
            if ($Header -like '*lang*')   { return @('node') }
            return @()
        }
        Invoke-DevenvMenu $script:cfg
        $env:DEVENV_GUI_ENABLED | Should -Be '1'
        $script:DevenvMenuSkip | Should -Not -Match '80-gui'
    }

    It 'Invoke-DevenvMenu leaves vars unset when gum cancels' {
        Mock Invoke-DevenvGumChoose { throw 'cancelled' }
        Invoke-DevenvMenu $script:cfg
        [string]::IsNullOrEmpty($env:DEVENV_LANGS) | Should -BeTrue
        [string]::IsNullOrEmpty($script:DevenvMenuSkip) | Should -BeTrue
    }
    It 'combines cloud and platform choices in a single submenu' {
        Mock Invoke-DevenvGumChoose {
            if ($Header -like '*module*') { return @('35-cli-tools') }
            if ($Header -like '*lang*') { return @('node') }
            return @('wrangler','helm')
        }
        Invoke-DevenvMenu $script:cfg
        $env:DEVENV_CLOUD_WRANGLER | Should -Be '1'
        $env:DEVENV_PLATFORM_HELM | Should -Be '1'
        $env:DEVENV_PLATFORM_KUBECTL | Should -Be '0'
        Should -Invoke Invoke-DevenvGumChoose -Times 1 -Exactly -ParameterFilter { $Header -eq 'Select CLI tools' }
    }

    It 'clears inherited flags on an empty CLI selection' {
        $env:DEVENV_CLOUD_WRANGLER = '1'
        $env:DEVENV_PLATFORM_KUBECTL = '1'
        Mock Invoke-DevenvGumChoose {
            if ($Header -like '*module*') { return @('35-cli-tools') }
            if ($Header -like '*lang*') { return @('node') }
            return @()
        }
        Invoke-DevenvMenu $script:cfg
        $env:DEVENV_CLOUD_WRANGLER | Should -Be '0'
        $env:DEVENV_PLATFORM_KUBECTL | Should -Be '0'
    }

    It 'clears inherited flags when the CLI submenu is cancelled' {
        $env:DEVENV_CLOUD_WRANGLER = '1'
        $env:DEVENV_PLATFORM_KUBECTL = '1'
        Mock Invoke-DevenvGumChoose {
            if ($Header -like '*module*') { return @('35-cli-tools') }
            if ($Header -like '*lang*') { return @('node') }
            throw 'cancelled'
        }
        Invoke-DevenvMenu $script:cfg
        $env:DEVENV_CLOUD_WRANGLER | Should -Be '0'
        $env:DEVENV_PLATFORM_KUBECTL | Should -Be '0'
    }

}
