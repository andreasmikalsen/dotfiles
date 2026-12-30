[CmdletBinding()]
param(
    [switch]$WhatIf,
    [switch]$SkipToolInstall,
    [switch]$SkipLinks,
    [switch]$SkipNeovim
)

# ============================================================
# Bootstrap development environment
# ============================================================

$ErrorActionPreference = "Stop"

$repoRoot = Split-Path -Parent $MyInvocation.MyCommand.Path

if ($WhatIf) {
    Write-Host "=== Setup plan (no changes will be made) ==="
    Write-Host "Repository: $repoRoot"
    Write-Host "User environment: DOTFILES, NU_API_HOME, NU_DB_HOME, NU_OBSERVE_HOME"
    Write-Host "Private workspaces: %LOCALAPPDATA%\nu-api, nu-db, nu-observe"
    Write-Host "Font: install FiraCode Nerd Font for the current user"
    if (-not $SkipToolInstall) { Write-Host "Tools: install required WinGet, Cargo, Go, and GitHub CLI dependencies" }
    if (-not $SkipLinks) { Write-Host "Links: create junctions for Neovim, Nushell, WezTerm, Yazi, gh-dash, and spotify-player" }
    if (-not $SkipNeovim) { Write-Host "Neovim: optionally sync plugins and Mason tools" }
    Write-Host "Run without -WhatIf to apply this plan."
    return
}


# ============================================================
# Environment helpers
# ============================================================

function Refresh-Path {
    $machinePath = [Environment]::GetEnvironmentVariable("Path", "Machine")
    $userPath = [Environment]::GetEnvironmentVariable("Path", "User")

    $paths = @(
        $env:Path -split ";"
        $machinePath -split ";"
        $userPath -split ";"
    ) |
        Where-Object { $_ } |
        Select-Object -Unique

    $env:Path = $paths -join ";"
}

function Ensure-UserPathEntry {
    param([string]$Path)

    $userPath = [Environment]::GetEnvironmentVariable("Path", "User")
    $entries = @($userPath -split ";" | Where-Object { $_ })

    $exists = $entries | Where-Object {
        $_.TrimEnd("\") -ieq $Path.TrimEnd("\")
    }

    if ($exists) {
        return
    }

    $newPath = (@($entries) + $Path) -join ";"

    [Environment]::SetEnvironmentVariable(
        "Path",
        $newPath,
        "User"
    )

    Refresh-Path
}


# ============================================================
# WinGet
# ============================================================

function Test-WingetPackage {
    param([string]$Id)

    $result = winget list --exact --id $Id 2>$null
    $null -ne ($result | Select-String -SimpleMatch $Id)
}

function Ensure-WingetPackage {
    param(
        [string]$Id,
        [string]$Name = $Id,
        [string[]]$Arguments = @()
    )

    if (Test-WingetPackage $Id) {
        Write-Host "[OK] $Name already installed."
        return
    }

    Write-Host "[INSTALL] $Name..."

    $wingetArgs = @(
        "install"
        "--exact"
        "--id", $Id
        "--accept-package-agreements"
        "--accept-source-agreements"
    ) + $Arguments

    & winget @wingetArgs

    if ($LASTEXITCODE -ne 0) {
        throw "Failed to install $Name."
    }

    Refresh-Path
}

function Test-NushellVersion {
    param([string]$Path)

    try {
        $output = & $Path --version 2>$null
        if ($LASTEXITCODE -ne 0) { return $null }
        $parsed = $null
        if ([version]::TryParse(([string]$output).Trim(), [ref]$parsed)) {
            return $parsed
        }
    }
    catch { }

    return $null
}

function Ensure-NushellVersion {
    $minimum = [version]"0.117.0"
    $userNu = Join-Path $env:LOCALAPPDATA "Programs\nu\bin\nu.exe"
    $pathCommand = Get-Command nu.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    $pathNu = if ($pathCommand) { $pathCommand.Source } else { $null }
    $selectedNu = if (Test-Path -LiteralPath $userNu) { $userNu } else { $pathNu }

    if (-not $selectedNu) {
        throw "Nushell was not found. Install Nushell $minimum or newer, then rerun setup."
    }

    $installed = Test-NushellVersion $selectedNu
    if ($null -eq $installed) {
        throw "Could not determine the Nushell version at '$selectedNu'. Fix the installation, then rerun setup."
    }

    Write-Host "[CHECK] WezTerm Nushell: $selectedNu ($installed)"
    if ($pathNu -and $pathNu -ine $selectedNu) {
        $pathVersion = Test-NushellVersion $pathNu
        Write-Host "[CHECK] PATH Nushell: $pathNu ($pathVersion)"
        if ($null -eq $pathVersion -or $pathVersion -lt $minimum) {
            Write-Warning "Other terminal profiles may launch an outdated Nushell from PATH. Point them to '$selectedNu'."
        }
    }

    if ($installed -lt $minimum) {
        throw "WezTerm would launch Nushell $installed at '$selectedNu', but this config requires $minimum or newer. Run .\update.ps1 to review and upgrade Nushell, then rerun setup. Check both user and machine installations if WinGet reports multiple matches."
    }

    Write-Host "[OK] Nushell meets the minimum version requirement ($minimum)."
}


# ============================================================
# MSVC Build Tools
# ============================================================

function Test-MsvcBuildTools {
    $vswhere = Join-Path `
        ${env:ProgramFiles(x86)} `
        "Microsoft Visual Studio\Installer\vswhere.exe"

    if (-not (Test-Path $vswhere)) {
        return $false
    }

    $installation = & $vswhere `
        -latest `
        -products * `
        -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 `
        -property installationPath

    return -not [string]::IsNullOrWhiteSpace(
        ($installation | Select-Object -First 1)
    )
}

function Ensure-MsvcBuildTools {
    if (Test-MsvcBuildTools) {
        Write-Host "[OK] MSVC C++ Build Tools already installed."
        return
    }

    Write-Host "[INSTALL] Visual Studio C++ Build Tools..."

    $vswhere = Join-Path `
        ${env:ProgramFiles(x86)} `
        "Microsoft Visual Studio\Installer\vswhere.exe"

    $setup = Join-Path `
        ${env:ProgramFiles(x86)} `
        "Microsoft Visual Studio\Installer\setup.exe"

    # Check whether Build Tools itself already exists but lacks C++.
    $buildToolsPath = $null

    if (Test-Path $vswhere) {
        $buildToolsPath = & $vswhere `
            -latest `
            -products Microsoft.VisualStudio.Product.BuildTools `
            -property installationPath
    }

    if ($buildToolsPath -and (Test-Path $setup)) {
        # Modify an existing Build Tools installation.
        & $setup modify `
            --installPath $buildToolsPath `
            --add Microsoft.VisualStudio.Workload.VCTools `
            --includeRecommended `
            --passive `
            --norestart

        if ($LASTEXITCODE -notin @(0, 3010)) {
            throw "Failed to add the MSVC C++ workload."
        }
    }
    else {
        # Install Build Tools and the C++ workload.
        winget install `
            --exact `
            --id Microsoft.VisualStudio.2022.BuildTools `
            --accept-package-agreements `
            --accept-source-agreements `
            --override "--passive --wait --norestart --add Microsoft.VisualStudio.Workload.VCTools --includeRecommended"

        if ($LASTEXITCODE -ne 0) {
            throw "Visual Studio C++ Build Tools installation failed."
        }
    }

    if (-not (Test-MsvcBuildTools)) {
        throw "MSVC C++ Build Tools could not be detected after installation."
    }

    Write-Host "[OK] MSVC C++ Build Tools installed."
}

# ============================================================
# Rust / Cargo
# ============================================================

function Ensure-Cargo {
    if (Get-Command cargo -ErrorAction SilentlyContinue) {
        Write-Host "[OK] Cargo already installed."
        return
    }

    Write-Host "[INSTALL] Rust/Cargo..."

    Ensure-WingetPackage "Rustlang.Rustup" "Rustup"

    $cargoBin = Join-Path $env:USERPROFILE ".cargo\bin"
    Ensure-UserPathEntry $cargoBin

    Refresh-Path

    if (-not (Get-Command rustup -ErrorAction SilentlyContinue)) {
        throw "Rustup installation failed."
    }

    rustup default stable

    if ($LASTEXITCODE -ne 0) {
        throw "Failed to install the stable Rust toolchain."
    }

    Refresh-Path

    if (-not (Get-Command cargo -ErrorAction SilentlyContinue)) {
        throw "Cargo installation failed."
    }
}

function Ensure-CargoPackage {
    param(
        [string]$Package,
        [string]$Command = $Package,
        [string]$GitUrl
    )

    if (Get-Command $Command -ErrorAction SilentlyContinue) {
        Write-Host "[OK] $Package already installed."
        return
    }

    Ensure-MsvcBuildTools
    Ensure-Cargo

    Write-Host "[INSTALL] $Package..."

    if ($GitUrl) {
        cargo install --git $GitUrl --locked $Package
    }
    else {
        cargo install $Package
    }

    if ($LASTEXITCODE -ne 0) {
        throw "Failed to install Cargo package '$Package'."
    }

    Refresh-Path
}

function Ensure-Rainfrog {
    if (Get-Command rainfrog -ErrorAction SilentlyContinue) {
        return
    }

    $version = "0.4.5"

    $url = "https://github.com/achristmascarl/rainfrog/releases/download/v$version/rainfrog-v$version-x86_64-pc-windows-msvc.tar.gz"

    $tempDir = Join-Path $env:TEMP "rainfrog-install"
    $archive = Join-Path $tempDir "rainfrog.tar.gz"
    $cargoBin = Join-Path $env:USERPROFILE ".cargo\bin"

    Write-Host "Installing Rainfrog $version..."

    New-Item -ItemType Directory -Force -Path $tempDir | Out-Null
    New-Item -ItemType Directory -Force -Path $cargoBin | Out-Null

    Invoke-WebRequest `
        -Uri $url `
        -OutFile $archive

    tar -xzf $archive -C $tempDir

    $exe = Get-ChildItem `
        -Path $tempDir `
        -Filter "rainfrog.exe" `
        -Recurse |
        Select-Object -First 1

    if (-not $exe) {
        throw "rainfrog.exe was not found in the downloaded archive."
    }

    Copy-Item `
        $exe.FullName `
        (Join-Path $cargoBin "rainfrog.exe") `
        -Force

    Remove-Item $tempDir -Recurse -Force

    Refresh-Path

    if (-not (Get-Command rainfrog -ErrorAction SilentlyContinue)) {
        throw "Rainfrog was installed but could not be found on PATH."
    }

    Write-Host "Rainfrog installed."
}

# ============================================================
# GitHub CLI extensions
# ============================================================

function Ensure-GhExtension {
    param([string]$Name)

    if (-not (Get-Command gh -ErrorAction SilentlyContinue)) {
        throw "GitHub CLI is not installed."
    }

    if (gh extension list | Select-String -SimpleMatch $Name) {
        Write-Host "[OK] gh extension '$Name' already installed."
        return
    }

    Write-Host "[INSTALL] gh extension '$Name'..."

    gh extension install $Name

    if ($LASTEXITCODE -ne 0) {
        throw "Failed to install gh extension '$Name'."
    }
}


# ============================================================
# diffnav
# ============================================================

function Ensure-Diffnav {
    if (-not (Get-Command go -ErrorAction SilentlyContinue)) {
        throw "Go is not installed."
    }

    if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
        throw "Git is not installed."
    }

    $goBin = if ($env:GOBIN) {
        $env:GOBIN
    }
    else {
        Join-Path (go env GOPATH).Trim() "bin"
    }

    Ensure-UserPathEntry $goBin

    $exe = Join-Path $goBin "diffnav.exe"

    if (Test-Path $exe) {
        Write-Host "[OK] diffnav already installed."
        return
    }

    $installPath = Join-Path $env:TEMP "diffnav"

    if (Test-Path $installPath) {
        Remove-Item $installPath -Recurse -Force
    }

    Write-Host "[INSTALL] diffnav..."

    git clone https://github.com/dlvhdr/diffnav.git $installPath

    if ($LASTEXITCODE -ne 0) {
        throw "Failed to clone diffnav."
    }

    Push-Location $installPath

    try {
        go install .

        if ($LASTEXITCODE -ne 0) {
            throw "Failed to install diffnav."
        }
    }
    finally {
        Pop-Location

        if (Test-Path $installPath) {
            Remove-Item $installPath -Recurse -Force
        }
    }

    Refresh-Path
}

# ============================================================
# Git configuration
# ============================================================

function Ensure-GitAlias {
    param(
        [string]$Name,
        [string]$Command
    )

    $current = git config --global --get "alias.$Name" 2>$null

    if ($current -eq $Command) {
        Write-Host "[OK] Git alias '$Name' already configured."
        return
    }

    Write-Host "[CONFIG] git $Name -> $Command"
    git config --global "alias.$Name" $Command
}


# ============================================================
# Junctions
# ============================================================

function Create-Junction {
    param(
        [string]$Target,
        [string]$Source
    )

    $sourceFull = [IO.Path]::GetFullPath($Source)

    $item = Get-Item `
        -LiteralPath $Target `
        -Force `
        -ErrorAction SilentlyContinue

    if ($item) {
        $isLink = $item.Attributes -band [IO.FileAttributes]::ReparsePoint

        if ($isLink -and $item.Target) {
            $existingTarget = [IO.Path]::GetFullPath(
                [string]$item.Target
            )

            if (
                $existingTarget.TrimEnd("\") -ieq
                $sourceFull.TrimEnd("\")
            ) {
                Write-Host "[OK] Junction already exists:"
                Write-Host "  $Target -> $Source"
                return
            }
        }

        Write-Host ""
        Write-Host "$Target already exists."

        $answer = Read-Host "Back up '$Target' and recreate the junction? (y/N)"

        if ($answer -notin @("y", "Y")) {
            Write-Warning "Skipped configuration junction '$Target'; it does not point to '$Source'."
            return
        }

        $backup = "$Target.backup-$(Get-Date -Format 'yyyyMMddHHmmss')"
        Move-Item -LiteralPath $Target -Destination $backup
        Write-Host "[BACKUP] Existing target moved to: $backup"
    }

    $parent = Split-Path -Parent $Target

    if (-not (Test-Path $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }

    New-Item `
        -ItemType Junction `
        -Path $Target `
        -Target $Source |
        Out-Null

    Write-Host "[OK] Created junction:"
    Write-Host "  $Target -> $Source"
}

# ============================================================
# Neovim
# ============================================================

function Initialize-Neovim {
    if (-not (Get-Command nvim -ErrorAction SilentlyContinue)) {
        throw "Neovim is not installed."
    }

    Write-Host "[SETUP] Installing Neovim plugins..."

    nvim --headless `
        "+Lazy! sync" `
        "+qa"

    if ($LASTEXITCODE -ne 0) {
        throw "Neovim plugin installation failed."
    }

    Write-Host "[SETUP] Installing Mason tools..."

    nvim --headless `
        "+MasonToolsInstallSync" `
        "+qa"

    if ($LASTEXITCODE -ne 0) {
        throw "Mason tool installation failed."
    }
}

# ============================================================
# Environment
# ============================================================

# Detect an existing incompatible executable before running the long installer.
# On a new machine the post-install check below handles a missing executable.
$userNuCandidate = Join-Path $env:LOCALAPPDATA "Programs\nu\bin\nu.exe"
if ((Test-Path -LiteralPath $userNuCandidate) -or (Get-Command nu.exe -CommandType Application -ErrorAction SilentlyContinue)) {
    Ensure-NushellVersion
}
elseif ($SkipToolInstall) {
    throw "Nushell was not found and -SkipToolInstall was specified. Install Nushell 0.117.0 or newer, then rerun setup."
}

$env:DOTFILES = $repoRoot

[Environment]::SetEnvironmentVariable(
    "DOTFILES",
    $repoRoot,
    "User"
)

# ============================================================
# Setup nu-api
# ============================================================

$apiHome = Join-Path $env:LOCALAPPDATA "nu-api"

$env:NU_API_HOME = $apiHome

[Environment]::SetEnvironmentVariable(
    "NU_API_HOME",
    $apiHome,
    "User"
)

New-Item `
    -ItemType Directory `
    -Force `
    -Path $apiHome |
    Out-Null

New-Item `
    -ItemType Directory `
    -Force `
    -Path (Join-Path $apiHome "collections") |
    Out-Null

New-Item `
    -ItemType Directory `
    -Force `
    -Path (Join-Path $apiHome "state\tokens") |
    Out-Null

# ============================================================
# Setup nu-db
# ============================================================

$dbHome = Join-Path $env:LOCALAPPDATA "nu-db"
$env:NU_DB_HOME = $dbHome
[Environment]::SetEnvironmentVariable("NU_DB_HOME", $dbHome, "User")

New-Item -ItemType Directory -Force -Path $dbHome | Out-Null
New-Item -ItemType Directory -Force -Path (Join-Path $dbHome "databases") | Out-Null

# ===========================================================
# Setup nu-obs
# ===========================================================

$observeHome = Join-Path $env:LOCALAPPDATA "nu-observe"
$env:NU_OBSERVE_HOME = $observeHome
[Environment]::SetEnvironmentVariable("NU_OBSERVE_HOME", $observeHome, "User")
New-Item -ItemType Directory -Force -Path (Join-Path $observeHome "environments") | Out-Null
New-Item -ItemType Directory -Force -Path (Join-Path $observeHome "dashboards") | Out-Null
New-Item -ItemType Directory -Force -Path (Join-Path $observeHome "queries") | Out-Null

# ============================================================
# Install dependencies
# ============================================================

if (-not $SkipToolInstall) {
    Write-Host ""
    Write-Host "=== Installing dependencies ==="
    Write-Host ""

# Core
Ensure-WingetPackage "Git.Git" "Git"
Ensure-WingetPackage "Neovim.Neovim" "Neovim"
Ensure-WingetPackage "Nushell.Nushell" "Nushell" @("--scope", "machine")
Ensure-WingetPackage "GitHub.cli" "GitHub CLI"
Ensure-WingetPackage "dandavison.delta" "Delta"
Ensure-WingetPackage "wez.wezterm" "WezTerm"
Ensure-WingetPackage "GoLang.Go" "Go"
Ensure-WingetPackage "JesseDuffield.lazygit" "Lazygit"
Ensure-WingetPackage "BurntSushi.ripgrep.MSVC" "ripgrep"
Ensure-WingetPackage "sharkdp.fd" "fd"
Ensure-WingetPackage "junegunn.fzf" "fzf"
Ensure-WingetPackage "ajeetdsouza.zoxide" "zoxide"
Ensure-WingetPackage "eza-community.eza" "eza"
Ensure-WingetPackage "sxyazi.yazi" "Yazi"

# Yazi preview dependencies
Ensure-WingetPackage "Gyan.FFmpeg" "FFmpeg"
Ensure-WingetPackage "7zip.7zip" "7-Zip"
Ensure-WingetPackage "jqlang.jq" "jq"
Ensure-WingetPackage "oschwartz10612.Poppler" "Poppler"
Ensure-WingetPackage "ImageMagick.ImageMagick" "ImageMagick"

# Setup YAZI_FILE_ONE
$gitExe = (Get-Command git -ErrorAction Stop).Source
$gitRoot = Split-Path (Split-Path $gitExe -Parent) -Parent
$yaziFile = Join-Path $gitRoot "usr\bin\file.exe"

if (Test-Path $yaziFile) {
    $env:YAZI_FILE_ONE = $yaziFile
    [Environment]::SetEnvironmentVariable(
        "YAZI_FILE_ONE",
        $yaziFile,
        "User"
    )
}


Refresh-Path

# Rust / C++ toolchain
Ensure-MsvcBuildTools
Ensure-Cargo

# Cargo tools
Ensure-CargoPackage "tree-sitter-cli" "tree-sitter"
Ensure-CargoPackage "gh-review" "gh-review"
Ensure-CargoPackage "bottom" "bottom"
Ensure-CargoPackage "tetro-tui" "tetro-tui"
Ensure-CargoPackage "jwt-cli" "jwt-cli"
Ensure-CargoPackage "aztui" -GitUrl "https://github.com/andreasmikalsen/aztui"
Ensure-Rainfrog

# Custom spotify player
$spotifyPlayerDir = Join-Path $env:LOCALAPPDATA "spotify-player-custom"

if (-not (Test-Path (Join-Path $spotifyPlayerDir ".git"))) {
    gh repo clone "andreasmikalsen/spotify_player" $spotifyPlayerDir
} else {
    git -C $spotifyPlayerDir fetch origin
    git -C $spotifyPlayerDir checkout custom
    git -C $spotifyPlayerDir pull --ff-only origin custom
}

cargo install --path (Join-Path $spotifyPlayerDir "spotify_player") --locked --force

# GitHub
Ensure-GhExtension "dlvhdr/gh-dash"

# Go tools
Ensure-Diffnav

# Git configuration
Ensure-GitAlias "c" "checkout"

    Write-Host ""
    Write-Host "=== Finished installing dependencies ==="
}
else {
    Write-Host "[SKIP] Dependency installation skipped."
}

function Test-ConfigJunction {
    param([string]$Target, [string]$Source)

    $item = Get-Item -LiteralPath $Target -Force -ErrorAction SilentlyContinue
    if (-not $item -or -not ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -or -not $item.Target) {
        Write-Warning "Configuration path '$Target' is not linked to '$Source'."
        return
    }

    $actual = [IO.Path]::GetFullPath([string]$item.Target).TrimEnd('\')
    $expected = [IO.Path]::GetFullPath($Source).TrimEnd('\')
    if ($actual -ine $expected) {
        Write-Warning "Configuration path '$Target' points to '$actual', not '$expected'."
    }
    else {
        Write-Host "[OK] Configuration link: $Target -> $expected"
    }
}

# Check even when tool installation is skipped: an old executable can prevent
# the entire Nushell config, including the terminal rendering workaround, loading.
Ensure-NushellVersion


# ============================================================
# Junctions
# ============================================================

$nvimSource    = Join-Path $repoRoot "nvim"
$nuSource      = Join-Path $repoRoot "nushell"
$ghDashSource  = Join-Path $repoRoot "gh-dash"
$weztermSource = Join-Path $repoRoot "wezterm"
$yaziSource    = Join-Path $repoRoot "yazi"
$spotifySource = Join-Path $repoRoot "spotify-player"

$nvimTarget    = Join-Path $env:LOCALAPPDATA "nvim"
$nuTarget      = Join-Path $env:APPDATA "nushell"
$ghDashTarget  = Join-Path $env:USERPROFILE ".config\gh-dash"
$weztermTarget = Join-Path $env:USERPROFILE ".config\wezterm"
$yaziTarget    = Join-Path $env:APPDATA "yazi\config"
$spotifyTarget = Join-Path $env:USERPROFILE ".config\spotify-player"

if (-not $SkipLinks) {
    Write-Host ""
    Write-Host "=== Setting up junctions ==="
    Write-Host ""

    Create-Junction $nvimTarget $nvimSource
    Create-Junction $nuTarget $nuSource
    Create-Junction $ghDashTarget $ghDashSource
    Create-Junction $weztermTarget $weztermSource
    Create-Junction $yaziTarget $yaziSource
    Create-Junction $spotifyTarget $spotifySource

    Write-Host ""
    Write-Host "=== Finished setting up junctions ==="
}
else {
    Write-Host "[SKIP] Junction setup skipped."
}

Test-ConfigJunction $nuTarget $nuSource
Test-ConfigJunction $weztermTarget $weztermSource
if ($env:XDG_CONFIG_HOME) {
    Write-Warning "XDG_CONFIG_HOME is set to '$env:XDG_CONFIG_HOME'; Nushell or WezTerm may use configuration outside the standard junctions. Verify the active config paths."
}


# ============================================================
# Neovim
# ============================================================

if (-not $SkipNeovim) {
    Write-Host ""
    Write-Host "=== Initializing Neovim ==="
    Write-Host ""

    $title = "Initialize Neovim"
    $message = "Do you want to initialize Neovim?"

    $yes = New-Object System.Management.Automation.Host.ChoiceDescription "&Yes", "Initialize Neovim"
    $no  = New-Object System.Management.Automation.Host.ChoiceDescription "&No", "Skip Neovim initialization"

    $options = [System.Management.Automation.Host.ChoiceDescription[]]($yes, $no)

    $result = $Host.UI.PromptForChoice($title, $message, $options, 1)

    if ($result -eq 0) {
        Initialize-Neovim
    }
    else {
        Write-Host "Skipping Neovim initialization."
    }
}
else {
    Write-Host "[SKIP] Neovim initialization skipped."
}

Write-Host ""
Write-Host "=== Setup complete ==="
Write-Host ""
