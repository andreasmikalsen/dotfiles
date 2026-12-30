# Windows Dotfiles

Personal Windows development environment centered on Nushell, Neovim, and WezTerm.

## Included configuration

- Nushell with API, database, Podman, and observability command modules.
- Neovim with lazy.nvim, Mason, LSP, formatting, Git, and database tooling.
- WezTerm, a native Nushell prompt, Yazi, gh-dash, and spotify-player.
- A bundled FiraCode Nerd Font, installed by setup for the current user.

## Requirements

- Windows 10 or 11 with PowerShell 5.1 and WinGet.
- Nushell 0.117.0 or newer for the native prompt. Older versions cannot load its repaint command.
- Internet access for package and plugin installation.
- Run from a normal user PowerShell session. The Nushell package requests machine scope and may prompt for elevation.
- Go is installed automatically by setup. Do not install it separately unless you prefer to manage it yourself.

Optional commands are required only for their related Nushell modules:

- PostgreSQL: `psql`
- Redis: `redis-cli`
- Azure PostgreSQL token authentication: `az`
- Container commands: Podman

## Installation

Clone this repository, then preview the exact setup plan:

```powershell
.\setup.ps1 -WhatIf
```

Apply the setup:

```powershell
.\setup.ps1
```

The script installs command-line tools, sets user environment variables, creates private workspaces, installs the bundled font, and creates configuration junctions. It asks before replacing an existing configuration directory and moves the existing directory to a timestamped backup beside the target. It checks the Nushell executable WezTerm will choose and stops if it is older than 0.117.0; it also checks the Nushell and WezTerm junctions and warns if either is missing or points elsewhere.

Run only selected parts when updating an existing machine:

```powershell
.\setup.ps1 -SkipToolInstall
.\setup.ps1 -SkipLinks
.\setup.ps1 -SkipNeovim
```

Restart the terminal after setup so persistent user environment variables are available everywhere. Set your terminal profile to launch `nu` if desired.

If an older machine-wide Nushell takes precedence on PATH after a user-scoped upgrade, configure the terminal profile to launch `%LOCALAPPDATA%\Programs\nu\bin\nu.exe` directly. WezTerm prefers this user-scoped installation when it exists. You can check the version inside the new shell with `version | get version`.

## Nushell prompt

The prompt displays the current directory and Git branch, followed by counts such as `↑2` for commits ahead of the upstream, `↓1` for commits behind, `~3` for tracked files with changes, and `?2` for untracked files or directories. `[no upstream]` means the branch has no tracking branch, so unpushed commits cannot be counted; `[upstream gone]` means its configured upstream is missing. Ahead/behind compares with the last fetched upstream state; the prompt does not fetch automatically. The prompt symbol turns red after a failed command. Commands taking at least 500 ms show their duration on the right.

Git status runs in a background job, then automatically updates the prompt when it finishes without interrupting typing. A previous check is cancelled when a new command begins or the directory changes, keeping stale results from replacing the current prompt. Git status is refreshed after commands; changes made in another application appear after the next command. Automatic repaint requires Nushell 0.117.0 or newer.

## Managed locations

The repository remains the source of truth. Setup creates junctions from application config locations to these directories:

- `%LOCALAPPDATA%\nvim` -> `nvim`
- `%APPDATA%\nushell` -> `nushell`
- `%USERPROFILE%\.config\wezterm` -> `wezterm`
- `%APPDATA%\yazi\config` -> `yazi`
- `%USERPROFILE%\.config\gh-dash` -> `gh-dash`
- `%USERPROFILE%\.config\spotify-player` -> `spotify-player`

Private operational data is intentionally not junctioned or committed:

- `%LOCALAPPDATA%\nu-api`
- `%LOCALAPPDATA%\nu-db`
- `%LOCALAPPDATA%\nu-observe`

Use `api collection init <name>` and `db init <name>` to create private configuration. See `doc/NU_API_COMMANDS.md` and `doc/NU_DB_COMMANDS.md` for the command references.

## Credentials

Keep credentials out of this repository. The API and database modules support environment-variable and interactive-prompt secret providers. OAuth access-token cache files are encrypted with Windows DPAPI for the current Windows user.

Postman imports redact conventionally sensitive environment values and auth fields into `NU_API_IMPORT_*` environment-variable references by default. Set those environment variables after importing. Use `api import postman-env --include-secrets` only when you explicitly accept storing imported values as plaintext in the private workspace.

## Validation

Run the local validation suite after changing configuration:

```powershell
.\scripts\validate.ps1
```

It parses the PowerShell and Nushell modules, checks the native prompt and Git status behavior, verifies a local DPAPI round trip, checks database default-environment selection, and validates installed WezTerm and Neovim configurations. It prefers the user-scoped Nushell installation; pass `-NuExecutable <path>` to choose another 0.117+ binary.

## Updating and recovery

Pull changes and rerun `setup.ps1`; existing matching junctions and installed tools are left in place. If setup reports an outdated Nushell, review and upgrade it with the updater below, then rerun setup. Fully restart WezTerm after changing its config or Nushell installation.

Use the updater to review available WinGet updates for Nushell, WezTerm, Neovim, Git, and GitHub CLI. It asks before upgrading:

```powershell
.\update.ps1
.\update.ps1 -WhatIf
.\update.ps1 -Tool Nushell,WezTerm
.\update.ps1 -Tool Nushell -Scope user
```

If WinGet finds multiple installations of a tool, the updater asks you to resolve them individually using `-Scope user` or `-Scope machine`. Some installers are registered under the same scope even when their executable paths differ; if scope filtering remains ambiguous, inspect `winget list --exact --id Nushell.Nushell --details` and manage those installations individually. Ensure the executable selected by WezTerm is at least Nushell 0.117.0. The updater does not manage Cargo tools, GitHub extensions, or the custom Spotify Player build.

To stop managing one application, remove only its junction and restore or create a real config directory at that location. Do not delete the repository or private workspaces unless you intend to remove their configuration and data.
