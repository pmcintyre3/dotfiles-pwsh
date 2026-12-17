#Requires -Version 7.4
<#
.SYNOPSIS
    standalone topic installer: run standalone\<program>\install.ps1 for every program that has no winget
    or Scoop package and is installed from its publisher instead. One failure doesn't stop the rest.
    -Upgrade is passed only to program installers that declare an Upgrade parameter.
    standalone.local.ps1 (gitignored; created from its .template by bootstrap) outputs the folder names this
    machine skips. Skip the whole folder with ExcludeTopics = @('standalone') in dotfiles.local.psd1.
#>
[CmdletBinding()]
param(
    [string] $ProgramsRoot = $PSScriptRoot,
    [string] $LocalPath = (Join-Path $PSScriptRoot 'standalone.local.ps1'),
    [switch] $Upgrade
)

Import-Module (Join-Path $PSScriptRoot '..\lib\DotfilesTools.psm1')

$excluded = @()
if (Test-Path -Path $LocalPath) {
    try {
        $excluded = @(& $LocalPath)
    } catch {
        throw "Invalid local program list '$LocalPath': $($_.Exception.Message)"
    }
}
$excluded = @($excluded | ForEach-Object { "$_".Trim() } | Where-Object { $_ })

$programs = @(
    Get-ChildItem -Path $ProgramsRoot -Directory |
        Where-Object { Test-Path -Path (Join-Path $_.FullName 'install.ps1') } |
        Sort-Object -Property Name
)

# A name that matches nothing is almost always a typo, and would otherwise skip nothing without a word.
foreach ($name in $excluded | Where-Object { $_ -notin $programs.Name }) {
    Write-Status -Level User -Message "standalone.local.ps1 lists '$name', but there is no standalone\$name\install.ps1"
}

if (-not $programs) {
    Write-Status -Level Skip -Message 'No standalone programs'
    return
}

$failed = 0
foreach ($program in $programs) {
    if ($program.Name -in $excluded) {
        Write-Status -Level Skip -Message "$($program.Name): excluded by standalone.local.ps1"
        continue
    }

    $installer = Join-Path $program.FullName 'install.ps1'
    $installerParams = @{}
    if ($Upgrade -and (Get-Command -Name $installer).Parameters.ContainsKey('Upgrade')) { $installerParams.Upgrade = $true }

    try {
        & $installer @installerParams | Out-Host
    } catch {
        $failed++
        Write-Status -Level Fail -Message "$($program.Name): $($_.Exception.Message)"
    }
}

if ($failed) { throw "$failed standalone program(s) failed" }
