BeforeAll {
    $installer = Join-Path $PSScriptRoot '..\..\..\standalone\twg\install.ps1'
    # A stand-in for the twg CLI, for the "already on PATH" cases.
    function global:Invoke-FakeTwg {
        $global:FakeTwgCalls.Add(($args -join ' '))
        $global:LASTEXITCODE = $global:FakeTwgExit
    }
}

AfterAll {
    Remove-Item -Path Function:\Invoke-FakeTwg -ErrorAction Ignore
    Remove-Variable -Name FakeTwgCalls, FakeTwgExit -Scope Global -ErrorAction Ignore
}

Describe 'standalone/twg/install.ps1' {
    BeforeEach {
        $global:FakeTwgCalls = [System.Collections.Generic.List[string]]::new()
        $global:FakeTwgExit = 0
        $base = Join-Path $TestDrive ([guid]::NewGuid())
        $msiDir = Join-Path $base 'twg-msi'
        $otherDir = Join-Path $base 'twg-direct'
        # Seam scriptblocks run inside the installer, so they capture these (by closure) rather than reading test scope.
        $downloads = [System.Collections.Generic.List[string]]::new()
        $msiexecCalls = [System.Collections.Generic.List[string]]::new()
        $state = @{ Signature = [pscustomobject]@{ Status = 'Valid'; SignerCertificate = [pscustomobject]@{ Subject = 'CN=Atlassian Pty Ltd, O=Atlassian Pty Ltd' } } }
        $installMsi = { New-Item -ItemType Directory -Path $msiDir -Force | Out-Null; Set-Content -Path (Join-Path $msiDir 'twg.exe') -Value 'exe' }.GetNewClosure()
        $common = @{
            TwgCommand    = 'definitely-not-twg'
            MsiDir        = $msiDir
            OtherDirs     = @($otherDir)
            Architecture  = 'X64'
            Download      = { param($Uri, $OutFile) $downloads.Add($Uri); Set-Content -Path $OutFile -Value 'msi' }.GetNewClosure()
            GetSignature  = { param($Path) $state.Signature }.GetNewClosure()
            InvokeMsiexec = { param($Arguments) $msiexecCalls.Add($Arguments -join ' '); & $installMsi; 0 }.GetNewClosure()
        }
    }

    It 'downloads the x64 MSI, installs it per-user and quietly, and points at twg setup' {
        $output = & $installer @common 6>&1 | Out-String
        $downloads | Should -Be @('https://teamwork-graph.atlassian.com/cli/twg-windows-x64.msi')
        $msiexecCalls | Should -HaveCount 1
        $msiexecCalls[0] | Should -Match '^/i ".*twg-windows-x64\.msi" /qn /norestart$'
        Join-Path $msiDir 'twg.exe' | Should -Exist
        $output | Should -Match 'twg setup'
    }

    It 'picks the arm64 MSI on Windows on ARM' {
        $common.Architecture = 'Arm64'
        & $installer @common 6> $null
        $downloads | Should -Be @('https://teamwork-graph.atlassian.com/cli/twg-windows-arm64.msi')
    }

    It 'throws for an architecture with no MSI, downloading nothing' {
        $common.Architecture = 'X86'
        { & $installer @common 6> $null } | Should -Throw '*no Windows MSI*'
        $downloads | Should -BeNullOrEmpty
    }

    It 'does nothing when twg is already on PATH' {
        $common.TwgCommand = 'Invoke-FakeTwg'
        & $installer @common 6> $null
        $global:FakeTwgCalls | Should -BeNullOrEmpty
        $downloads | Should -BeNullOrEmpty
    }

    It 'does nothing when twg.exe is in a known folder that is not on PATH yet' {
        New-Item -ItemType Directory -Path $otherDir -Force | Out-Null
        Set-Content -Path (Join-Path $otherDir 'twg.exe') -Value 'exe'
        & $installer @common 6> $null
        $downloads | Should -BeNullOrEmpty
        $msiexecCalls | Should -BeNullOrEmpty
    }

    It 'runs `twg upgrade` instead of reinstalling with -Upgrade' {
        $common.TwgCommand = 'Invoke-FakeTwg'
        & $installer @common -Upgrade 6> $null
        $global:FakeTwgCalls | Should -Be @('upgrade')
        $downloads | Should -BeNullOrEmpty
    }

    It 'throws when `twg upgrade` fails' {
        $common.TwgCommand = 'Invoke-FakeTwg'
        $global:FakeTwgExit = 2
        { & $installer @common -Upgrade 6> $null } | Should -Throw '*twg upgrade exited 2*'
    }

    It 'skips, installing nothing, when the download fails (offline)' {
        $common.Download = { param($Uri, $OutFile) throw 'no network' }
        $output = & $installer @common 6>&1 | Out-String
        $output | Should -Match 'skipped twg'
        $msiexecCalls | Should -BeNullOrEmpty
    }

    It 'refuses an MSI whose signature is not valid' {
        $state.Signature = [pscustomobject]@{ Status = 'HashMismatch'; SignerCertificate = $null }
        { & $installer @common 6> $null } | Should -Throw '*HashMismatch*'
        $msiexecCalls | Should -BeNullOrEmpty
    }

    It 'refuses an MSI signed by someone else' {
        $state.Signature = [pscustomobject]@{ Status = 'Valid'; SignerCertificate = [pscustomobject]@{ Subject = 'CN=Somebody Else' } }
        { & $installer @common 6> $null } | Should -Throw '*not Atlassian*'
        $msiexecCalls | Should -BeNullOrEmpty
    }

    It 'throws when msiexec fails' {
        $common.InvokeMsiexec = { param($Arguments) 1603 }
        { & $installer @common 6> $null } | Should -Throw '*msiexec exited 1603*'
    }

    It 'accepts 3010 (restart pending) as success' {
        $common.InvokeMsiexec = { param($Arguments) & $installMsi; 3010 }.GetNewClosure()
        { & $installer @common 6> $null } | Should -Not -Throw
    }

    It 'throws when msiexec succeeds but twg.exe did not appear' {
        $common.InvokeMsiexec = { param($Arguments) 0 }
        { & $installer @common 6> $null } | Should -Throw "*twg.exe isn't in*"
    }
}
