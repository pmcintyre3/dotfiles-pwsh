function Get-RepoSubdir {
    <#
    .SYNOPSIS
        Download one folder (or file) from a git repository into a local folder, without cloning the whole repo.

    .DESCRIPTION
        Uses a shallow, blob-less partial fetch with sparse checkout, so only the file contents under
        RemotePath are downloaded (plus the directory listings for that one commit).
        The item is saved as <Destination>\<last segment of RemotePath>.

    .PARAMETER Repo
        'owner/repo' (GitHub) or any URL or path git accepts (https, ssh, git@host:..., local path).

    .PARAMETER RemotePath
        Folder or file path inside the repository, such as 'B' or 'src/lib'.

    .PARAMETER Destination
        Local parent folder. Relative paths are resolved against the current PowerShell location.
        Defaults to the current location.

    .PARAMETER Ref
        Branch, tag or commit SHA. Defaults to the remote's default branch.

    .PARAMETER Force
        Create Destination (and any missing parent folders) without asking.

    .EXAMPLE
        Get-RepoSubdir myUser/myRepo B C:\myFolder          # -> C:\myFolder\B\...

    .EXAMPLE
        Get-RepoSubdir myUser/myRepo src/lib ..\vendor -Ref v2.0 -Force

    .EXAMPLE
        Get-RepoSubdir https://gitlab.com/group/proj.git docs . -WhatIf
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([System.IO.FileSystemInfo])]
    param(
        [Parameter(Mandatory, Position = 0)][string]$Repo,
        [Parameter(Mandatory, Position = 1)][string]$RemotePath,
        [Parameter(Position = 2)][string]$Destination = '.',
        [string]$Ref,
        [switch]$Force
    )

    # --- Normalize inputs (no network yet) ---------------------------------------------------
    if ($Repo -match '^[\w.-]+/[\w.-]+$') { $Repo = "https://github.com/$Repo.git" }

    $RemotePath = ($RemotePath -replace '\\', '/').Trim('/') -replace '^(\./)+', ''
    if (-not $RemotePath -or $RemotePath -eq '.') { throw 'RemotePath must name a folder or file inside the repository.' }
    if ($RemotePath.Split('/') -contains '..')    { throw "RemotePath may not contain '..': $RemotePath" }

    # Resolve against PowerShell's location (not the process working directory); works for paths that don't exist yet.
    $destFull = $PSCmdlet.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Destination)
    $leaf     = $RemotePath.Split('/')[-1]
    $target   = Join-Path $destFull $leaf

    if (Test-Path -LiteralPath $destFull -PathType Leaf) { throw "Destination is a file, not a folder: $destFull" }

    # Topmost missing folder in the destination chain: one approval covers it and everything under it.
    $topMissing = $null
    for ($p = $destFull; $p -and -not (Test-Path -LiteralPath $p); $p = Split-Path -Path $p -Parent) { $topMissing = $p }

    # --- Confirmation / -WhatIf (before any download) ----------------------------------------
    if ($topMissing -and -not $Force -and -not $WhatIfPreference) {
        $what = if ($topMissing -eq $destFull) { "'$destFull'" } else { "'$topMissing' and the folders beneath it, through '$destFull'" }
        # ShouldContinue throws when it can't prompt (e.g. -NonInteractive); stop rather than carry on.
        try   { $ok = $PSCmdlet.ShouldContinue("Destination does not exist. Create ${what}?", 'Create destination folder') }
        catch { throw "Destination '$destFull' does not exist and confirmation isn't possible here. Use -Force to create it." }
        if (-not $ok) { return }
    }

    $action = "Download '$RemotePath'$(if ($Ref) { " @ $Ref" }) from $Repo"
    if ($topMissing)                                  { $action += " (creating '$topMissing')" }
    if (Test-Path -LiteralPath $target)               { $action += ' (merging into existing item; same-named files are overwritten)' }
    if (-not $PSCmdlet.ShouldProcess($target, $action)) { return }

    # --- Fetch only what we need -------------------------------------------------------------
    $tmp = Join-Path ([IO.Path]::GetTempPath()) "repo-subdir-$([guid]::NewGuid().ToString('N'))"
    try {
        function Invoke-Git { git -C $tmp @args; if ($LASTEXITCODE) { throw "git $args failed (exit $LASTEXITCODE)." } }

        git init --quiet $tmp
        if ($LASTEXITCODE) { throw 'git init failed.' }
        Invoke-Git remote add origin $Repo

        # Non-cone pattern anchored at the root: matches exactly RemotePath (file, or folder and everything under it),
        # and nothing at the repo root. Glob characters in the path are escaped.
        Invoke-Git config core.sparseCheckout true
        $pattern = '/' + ($RemotePath -replace '([\\*?\[])', '\$1')
        [IO.File]::WriteAllText((Join-Path $tmp '.git/info/sparse-checkout'), "$pattern`n")

        # Depth 1 + no blobs: downloads one commit and its trees. Works for branches, tags and commit SHAs.
        $fetchRef = if ($Ref) { $Ref } else { 'HEAD' }
        Invoke-Git fetch --quiet --no-tags --depth 1 --filter=blob:none origin $fetchRef

        # Fail fast (trees only, no blobs fetched yet) if the path isn't in that commit.
        git -C $tmp cat-file -e "FETCH_HEAD:$RemotePath" 2>$null
        if ($LASTEXITCODE) { throw "'$RemotePath' not found in $Repo$(if ($Ref) { " at $Ref" })." }

        # Checkout fetches the blobs under RemotePath in one batch.
        Invoke-Git -c core.longpaths=true -c advice.detachedHead=false checkout --quiet FETCH_HEAD

        $src = Join-Path $tmp $RemotePath
        if ($topMissing) { New-Item -ItemType Directory -Path $destFull -Force -WhatIf:$false -Confirm:$false | Out-Null }
        Copy-Item -LiteralPath $src -Destination $destFull -Recurse -Force -WhatIf:$false -Confirm:$false
        Get-Item -LiteralPath $target
    }
    finally {
        if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force -WhatIf:$false -Confirm:$false -ErrorAction SilentlyContinue }
    }
}
