BeforeAll {
    $installer = Join-Path $PSScriptRoot '..\..\standalone\install.ps1'

    function New-FakeProgram {
        param([string] $Root, [string] $Name, [switch] $WithUpgrade, [switch] $Fails)
        $dir = Join-Path $Root $Name
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $paramBlock = if ($WithUpgrade) { 'param([switch] $Upgrade)' } else { 'param()' }
        $upgradeText = if ($WithUpgrade) { '$Upgrade' } else { '"n/a"' }
        $body = if ($Fails) { 'throw "boom"' } else { "Add-Content -Path (Join-Path `$PSScriptRoot '..\..\log.txt') -Value ('$Name upgrade=' + $upgradeText)" }
        Set-Content -Path (Join-Path $dir 'install.ps1') -Value "$paramBlock`n$body"
    }
}

Describe 'standalone/install.ps1' {
    BeforeEach {
        $base = Join-Path $TestDrive ([guid]::NewGuid())
        $programs = Join-Path $base 'programs'
        $log = Join-Path $base 'log.txt'
        $localPath = Join-Path $base 'standalone.local.ps1'
        New-Item -ItemType Directory -Path $programs -Force | Out-Null
        function Invoke-Runner { & $installer -ProgramsRoot $programs -LocalPath $localPath @args 6>&1 | Out-String }
    }

    It 'runs every program that has an install.ps1, ignoring other folders' {
        New-FakeProgram -Root $programs -Name 'alpha'
        New-FakeProgram -Root $programs -Name 'beta'
        New-Item -ItemType Directory -Path (Join-Path $programs 'no-installer') | Out-Null
        Invoke-Runner | Out-Null
        Get-Content -Path $log | Should -Be @('alpha upgrade=n/a', 'beta upgrade=n/a')
    }

    It 'passes -Upgrade only to installers that declare it' {
        New-FakeProgram -Root $programs -Name 'alpha' -WithUpgrade
        New-FakeProgram -Root $programs -Name 'beta'
        Invoke-Runner -Upgrade | Out-Null
        Get-Content -Path $log | Should -Be @('alpha upgrade=True', 'beta upgrade=n/a')
    }

    It 'keeps going after a failure, then throws naming the count' {
        New-FakeProgram -Root $programs -Name 'alpha' -Fails
        New-FakeProgram -Root $programs -Name 'beta'
        { Invoke-Runner } | Should -Throw '*1 standalone program(s) failed*'
        Get-Content -Path $log | Should -Be @('beta upgrade=n/a')
    }

    It 'skips programs listed by standalone.local.ps1 and still runs the others' {
        New-FakeProgram -Root $programs -Name 'alpha'
        New-FakeProgram -Root $programs -Name 'beta'
        Set-Content -Path $localPath -Value "@(`n    'alpha'`n)"
        $output = Invoke-Runner
        Get-Content -Path $log | Should -Be @('beta upgrade=n/a')
        $output | Should -Match 'alpha: excluded by standalone.local.ps1'
    }

    It 'excludes nothing when standalone.local.ps1 is empty or missing' {
        New-FakeProgram -Root $programs -Name 'alpha'
        Invoke-Runner | Out-Null
        Set-Content -Path $localPath -Value "@(`n    # 'alpha'`n)"
        Invoke-Runner | Out-Null
        @(Get-Content -Path $log) | Should -HaveCount 2
    }

    It 'lets standalone.local.ps1 decide conditionally' {
        New-FakeProgram -Root $programs -Name 'alpha'
        Set-Content -Path $localPath -Value "if (`$true) { 'alpha' }"
        Invoke-Runner | Out-Null
        $log | Should -Not -Exist
    }

    It 'says so when a listed name matches no program (a typo), and still runs everything else' {
        New-FakeProgram -Root $programs -Name 'alpha'
        Set-Content -Path $localPath -Value "@('alhpa')"
        $output = Invoke-Runner
        $output | Should -Match "lists 'alhpa'"
        Get-Content -Path $log | Should -Be @('alpha upgrade=n/a')
    }

    It 'fails clearly, installing nothing, when standalone.local.ps1 throws' {
        New-FakeProgram -Root $programs -Name 'alpha'
        Set-Content -Path $localPath -Value 'throw "bad list"'
        { Invoke-Runner } | Should -Throw '*Invalid local program list*bad list*'
        $log | Should -Not -Exist
    }

    It 'skips quietly when there are no programs' {
        Invoke-Runner | Should -Match 'No standalone programs'
    }
}

Describe 'standalone/standalone.local.ps1.template' {
    It 'outputs no program names, so a fresh machine skips nothing' {
        $template = Get-Content -Path (Join-Path $PSScriptRoot '..\..\standalone\standalone.local.ps1.template') -Raw
        @(& ([scriptblock]::Create($template))) | Should -BeNullOrEmpty
    }
}
