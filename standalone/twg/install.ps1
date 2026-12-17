#Requires -Version 7.4
<#
.SYNOPSIS
    Install the Atlassian Teamwork Graph CLI (twg) from Atlassian's signed per-user MSI (no admin, no winget or
    Scoop package exists). Installs only the binary: sign-in and agent skills stay a manual `twg setup`.
    Does nothing when twg is already installed, in any location; -Upgrade runs `twg upgrade` instead.
#>
[CmdletBinding()]
param(
    [switch] $Upgrade,
    [string] $BaseUrl = 'https://teamwork-graph.atlassian.com/cli',
    [string] $TwgCommand = 'twg',
    # The per-user MSI's folder, then the folders of Atlassian's other installers (direct script, legacy machine-wide).
    [string] $MsiDir = (Join-Path $env:LOCALAPPDATA 'Programs\twg-msi'),
    [string[]] $OtherDirs = @((Join-Path $env:LOCALAPPDATA 'Programs\twg\bin'), 'C:\Program Files\twg'),
    [string] $ExpectedPublisher = 'Atlassian',
    [string] $Architecture = [string] [Runtime.InteropServices.RuntimeInformation]::OSArchitecture,
    # Seams for tests; the defaults do the real work.
    [scriptblock] $Download = { param($Uri, $OutFile) Invoke-WebRequest -Uri $Uri -OutFile $OutFile -UseBasicParsing -ErrorAction Stop },
    [scriptblock] $GetSignature = { param($Path) Get-AuthenticodeSignature -FilePath $Path },
    [scriptblock] $InvokeMsiexec = { param($Arguments) (Start-Process -FilePath 'msiexec.exe' -ArgumentList $Arguments -Wait -PassThru).ExitCode }
)

Import-Module (Join-Path $PSScriptRoot '..\..\lib\DotfilesTools.psm1')

# Launcher: whatever resolves on PATH, else twg.exe in a known folder (a fresh terminal may not have it yet).
$launcher = $null
if (Get-Command -Name $TwgCommand -ErrorAction Ignore) {
    $launcher = $TwgCommand
} else {
    $launcher = @($MsiDir) + @($OtherDirs) |
        ForEach-Object { Join-Path $_ 'twg.exe' } |
        Where-Object { Test-Path -Path $_ } |
        Select-Object -First 1
}

if ($launcher) {
    if (-not $Upgrade) {
        Write-Status -Level Skip -Message "twg already installed ($launcher)"
        return
    }
    & $launcher upgrade
    if ($LASTEXITCODE -ne 0) { throw "twg upgrade exited $LASTEXITCODE" }
    Write-Status -Level Success -Message 'twg upgrade finished'
    return
}

$arch = switch ($Architecture) {
    { $_ -in 'X64', 'AMD64' } { 'x64' }
    'Arm64' { 'arm64' }
    default { throw "twg has no Windows MSI for architecture '$Architecture'" }
}
$msiUrl = "$BaseUrl/twg-windows-$arch.msi"

$workDir = Join-Path ([IO.Path]::GetTempPath()) "dotfiles-twg-$([guid]::NewGuid().ToString('N'))"
New-Item -ItemType Directory -Path $workDir | Out-Null
try {
    $msiPath = Join-Path $workDir "twg-windows-$arch.msi"
    try {
        & $Download $msiUrl $msiPath
    } catch {
        Write-Status -Level Skip -Message "Couldn't download $msiUrl ($($_.Exception.Message)); skipped twg"
        return
    }

    $signature = & $GetSignature $msiPath
    if ($signature.Status -ne 'Valid') { throw "twg MSI signature is $($signature.Status); not installing" }
    $publisher = [string] $signature.SignerCertificate.Subject
    if ($publisher -notmatch [regex]::Escape($ExpectedPublisher)) { throw "twg MSI is signed by '$publisher', not $ExpectedPublisher; not installing" }

    $exitCode = & $InvokeMsiexec @('/i', "`"$msiPath`"", '/qn', '/norestart')
    # 3010 = installed, restart pending (twg doesn't need one).
    if ($exitCode -notin 0, 3010) { throw "msiexec exited $exitCode installing twg" }
} finally {
    Remove-Item -Path $workDir -Recurse -Force -ErrorAction Ignore
}

if (-not (Test-Path -Path (Join-Path $MsiDir 'twg.exe'))) { throw "msiexec succeeded but twg.exe isn't in $MsiDir" }
Write-Status -Level Success -Message "twg installed ($MsiDir)"
Write-Status -Level User -Message 'twg is installed but not signed in. In a new terminal run: twg setup, then twg doctor'
