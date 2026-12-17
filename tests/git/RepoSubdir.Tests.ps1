BeforeAll {
    . (Join-Path $PSScriptRoot '..\..\git\functions\repo-subdir.ps1')

    # A local source repo stands in for a remote, so these tests never hit the network.
    $script:source = Join-Path $TestDrive 'source'
    git init --quiet --initial-branch main $source
    $null = New-Item -ItemType Directory -Path "$source\A", "$source\B\sub", "$source\odd[name]"
    'root'  | Set-Content "$source\root.txt"
    'a'     | Set-Content "$source\A\a.txt"
    'c'     | Set-Content "$source\B\C.txt"
    'd'     | Set-Content "$source\B\D.md"
    'e'     | Set-Content "$source\B\sub\E.cpp"
    'odd'   | Set-Content -LiteralPath "$source\odd[name]\x.txt"
    git -C $source add -A
    git -C $source -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit --quiet -m one
    git -C $source -c tag.gpgsign=false tag v1
    'later' | Set-Content "$source\B\later.txt"
    git -C $source add -A
    git -C $source -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit --quiet -m two
    # Allow --filter against the local "server".
    git -C $source config uploadpack.allowFilter true
    $script:url = 'file:///' + ($source -replace '\\', '/')
}

AfterAll {
    # git marks object files read-only, which TestDrive cleanup can't delete.
    Remove-Item -LiteralPath $source -Recurse -Force -ErrorAction Ignore
}

Describe 'Get-RepoSubdir' {
    BeforeEach {
        $script:work = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $null = New-Item -ItemType Directory -Path $work
        Push-Location $work
    }
    AfterEach { Pop-Location }

    It 'saves the folder under the destination, keeping its name and nothing else' {
        $item = Get-RepoSubdir $url B $work
        $item.FullName | Should -Be (Join-Path $work 'B')
        (Get-ChildItem $work -Recurse -File).FullName | Sort-Object |
            Should -Be (@('B\C.txt', 'B\D.md', 'B\later.txt', 'B\sub\E.cpp') | ForEach-Object { Join-Path $work $_ } | Sort-Object)
    }

    It 'resolves a relative destination against the current PowerShell location' {
        $null = New-Item -ItemType Directory -Path "$work\rel"
        Get-RepoSubdir $url B .\rel | Out-Null
        Test-Path "$work\rel\B\C.txt" | Should -BeTrue
    }

    It 'defaults the destination to the current location' {
        Get-RepoSubdir $url A | Out-Null
        Test-Path "$work\A\a.txt" | Should -BeTrue
    }

    It 'keeps only the last segment of a nested path, and accepts backslashes' {
        Get-RepoSubdir $url '.\B\sub' . | Out-Null
        Test-Path "$work\sub\E.cpp" | Should -BeTrue
        Test-Path "$work\B" | Should -BeFalse
    }

    It 'downloads a single file' {
        (Get-RepoSubdir $url B/D.md .).FullName | Should -Be (Join-Path $work 'D.md')
    }

    It 'handles glob characters in the path' {
        Get-RepoSubdir $url 'odd[name]' . | Out-Null
        Test-Path -LiteralPath "$work\odd[name]\x.txt" | Should -BeTrue
    }

    It 'honors -Ref (tag)' {
        Get-RepoSubdir $url B . -Ref v1 | Out-Null
        Test-Path "$work\B\C.txt" | Should -BeTrue
        Test-Path "$work\B\later.txt" | Should -BeFalse
    }

    It 'merges into an existing folder without nesting it' {
        Get-RepoSubdir $url B . | Out-Null
        'mine' | Set-Content "$work\B\mine.txt"
        Get-RepoSubdir $url B . | Out-Null
        Test-Path "$work\B\B" | Should -BeFalse
        Test-Path "$work\B\mine.txt" | Should -BeTrue
    }

    It 'refuses, changing nothing, when a file sits where the folder would go' {
        'precious' | Set-Content "$work\B"
        { Get-RepoSubdir $url B . } | Should -Throw '*Nothing was copied*existing file*'
        Get-Content "$work\B" | Should -Be 'precious'
    }

    It 'refuses, changing nothing, when a nested file and folder would collide' {
        $null = New-Item -ItemType Directory -Path "$work\B"
        'precious' | Set-Content "$work\B\sub"
        { Get-RepoSubdir $url B . } | Should -Throw '*\B\sub (existing file)*'
        Get-Content "$work\B\sub" | Should -Be 'precious'
        Test-Path "$work\B\C.txt" | Should -BeFalse
    }

    It 'reads a local repo given as a relative path (<_>)' -ForEach @('./repo', '.\repo', '../here/repo') {
        # Runs from $work\here, with the repo at $work\here\repo; the download lands in $work\out.
        $null = New-Item -ItemType Directory -Path "$work\here", "$work\out"
        Copy-Item -LiteralPath $source -Destination "$work\here\repo" -Recurse
        Push-Location "$work\here"
        try {
            $out = Get-RepoSubdir $_ B ..\out 2>&1
            Test-Path "$work\out\B\C.txt" | Should -BeTrue
            "$out" | Should -Not -BeLike '*filtering not recognized*'
        }
        finally {
            Pop-Location
            Remove-Item -LiteralPath "$work\here\repo" -Recurse -Force
        }
    }

    It 'throws, instead of reporting success, when a destination file is locked' {
        $null = New-Item -ItemType Directory -Path "$work\B"
        'old' | Set-Content "$work\B\C.txt"
        $lock = [IO.File]::Open("$work\B\C.txt", 'Open', 'Read', 'None')
        try   { { Get-RepoSubdir $url B . } | Should -Throw '*Copy to*failed; it may be partly updated*' }
        finally { $lock.Dispose() }
        Get-Content "$work\B\C.txt" | Should -Be 'old'
    }

    It 'creates a missing nested destination with -Force' {
        Get-RepoSubdir $url B .\x\y\z -Force | Out-Null
        Test-Path "$work\x\y\z\B\C.txt" | Should -BeTrue
    }

    It 'asks (rather than creating) a missing destination without -Force' {
        # A non-interactive child shell turns the confirmation prompt into an error, so the test never blocks.
        $fn = Join-Path $PSScriptRoot '..\..\git\functions\repo-subdir.ps1'
        $out = pwsh -NoProfile -NonInteractive -Command ". '$fn'; Set-Location '$work'; Get-RepoSubdir '$url' B .\x\y\z" 2>&1

        "$out" | Should -BeLike '*Use -Force to create it*'
        Test-Path "$work\x" | Should -BeFalse
    }

    It 'changes nothing under -WhatIf' {
        Get-RepoSubdir $url B .\x\y -WhatIf
        Get-ChildItem $work | Should -BeNullOrEmpty
    }

    It 'throws before downloading files when the path does not exist' {
        { Get-RepoSubdir $url NoSuch . } | Should -Throw "*'NoSuch' not found*"
        Get-ChildItem $work | Should -BeNullOrEmpty
    }

    It 'rejects .. and an empty path' {
        { Get-RepoSubdir $url '../B' . } | Should -Throw "*may not contain '..'*"
        { Get-RepoSubdir $url '.' . } | Should -Throw '*must name a folder or file*'
    }

    It 'leaves no temporary folders behind' {
        $before = @(Get-ChildItem ([IO.Path]::GetTempPath()) -Filter 'repo-subdir-*').Count
        Get-RepoSubdir $url B . | Out-Null
        try { Get-RepoSubdir $url NoSuch . } catch { $null = $_ }
        @(Get-ChildItem ([IO.Path]::GetTempPath()) -Filter 'repo-subdir-*').Count | Should -Be $before
    }
}
