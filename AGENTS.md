# AGENTS.md

Guidance for AI coding agents working in this repo.

## What this is

Windows / PowerShell 7 dotfiles, organized like haacked/dotfiles (topic folders). Each machine clones to
`~\.dotfiles`; `$PROFILE` is a stub that dot-sources `powershell/profile.ps1`.

## Conventions

- A topic is any top-level folder except `script`, `lib`, `bin`, `tests`, and dot-folders. Topics opt in
  only through well-known files: `install.ps1`, `local.ps1`, `links.psd1`, `env.ps1`, `path.ps1`,
  `functions/*.ps1`, `aliases.ps1`, `completion.ps1`.
- Programs with no winget/Scoop package go in `standalone/<program>/install.ps1` (same installer rules; `-Upgrade`
  optional). `standalone/install.ps1` runs them and skips names output by the gitignored `standalone.local.ps1`.
  Only top-level folders are topics, so nested programs get no `path.ps1`/`functions` loading.
- `local.ps1` (optional, per topic) creates that topic's machine-local files and runs before linking,
  with `-TokenMap`; topics without it get generic `*.template` copying. It must never overwrite.
- Link entries may set `RequireParent = $true` (skip when the app isn't installed). Copy links record
  hashes in `.state/` so edits made outside the repo are never overwritten silently. Copied app files
  need a `-text` line in `.gitattributes` so line-ending conversion doesn't look like an edit.
- Git config values use forward slashes or `~/` (backslashes are escapes in git config).
- `links.psd1` entries may set `Optional = $true` (silent until the source exists in the repo).
- App-written JSON settings are merged with `Merge-JsonSettings` (managed keys win, others kept), not linked or copied.
- Topic installers may declare `-Upgrade` (gets `dot -Upgrade`) and `-MachineOnly` (run by
  `script/elevated.ps1` for `dot -Elevated`). A `-MachineOnly` run may be a different user account, so it
  must never touch HKCU, `$HOME`, or per-user installs.
- Never call winget/scoop/choco/code directly from tests; mock the wrappers in
  `packages/package-tools.ps1` or pass a fake command (`vscode/install.ps1 -CodeCommand`). Registry
  tests use Pester's `TestRegistry:` drive.
- Profile load order: `powershell/profile.local.ps1` → `*/env.ps1` → `*/path.ps1` → `*/functions/*.ps1`
  → `*/aliases.ps1` → `*/completion.ps1`. Within a stage, topics load alphabetically.
- `env.ps1` only sets defaults with `??=`; machine values belong in the gitignored `profile.local.ps1`.
- Profile files never install, hit the network, or prompt. Guard every external tool with `Test-Path` /
  `Get-Command`, and use `-ErrorAction Ignore` for expected misses.
- Shared helpers live in `lib/DotfilesTools/`. Public functions must be added to the
  `Export-ModuleMember` list in `lib/DotfilesTools.psm1`.
- Installers must be idempotent, work without admin, report via `Write-Status`, and throw on failure
  (after trying everything) so `script/install.ps1` records it.
- Never commit `*.local.*` files, `dotfiles.local.psd1`, `gitconfig.local`, backups, or secrets.
  Secrets come from `op read` at call time.
- `install.ps1` at the root must stay Windows PowerShell 5.1 compatible.

## Testing

`./script/test.ps1` runs PSScriptAnalyzer and Pester. Tests must never touch the real `$PROFILE`, `$HOME`,
or machine settings: use `TestDrive`, `Copy-DotfilesRepo` / `Invoke-ProfileProbe` from
`tests/TestHelpers.ps1`, bootstrap's `-TokenMap`, and mocks.
