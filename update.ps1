[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [ValidateSet("Nushell", "WezTerm", "Neovim", "Git", "GitHubCLI")]
    [string[]]$Tool = @("Nushell", "WezTerm", "Neovim", "Git", "GitHubCLI"),
    [ValidateSet("user", "machine")]
    [string]$Scope
)

$ErrorActionPreference = "Stop"
$packages = [ordered]@{
    Nushell = "Nushell.Nushell"
    WezTerm = "wez.wezterm"
    Neovim = "Neovim.Neovim"
    Git = "Git.Git"
    GitHubCLI = "GitHub.cli"
}

if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
    throw "WinGet is required to review and update packages."
}

$selected = @($Tool | Select-Object -Unique)
$available = @()
$failed = @()

Write-Host "=== Checking selected WinGet packages ==="
foreach ($name in $selected) {
    $id = $packages[$name]
    Write-Host "`n--- $name ($id) ---"
    $scopeArgs = if ($Scope) { @("--scope", $Scope) } else { @() }

    # Check all installed matches, not only upgrade candidates: WinGet may
    # otherwise select a different installation when both scopes are present.
    $installed = & winget list --exact --id $id --source winget --accept-source-agreements --disable-interactivity @scopeArgs 2>&1
    $installedCode = $LASTEXITCODE
    $installedLines = @($installed | ForEach-Object { $_.ToString() })
    if (($installedLines -join "`n") -match '(?i)failed in attempting to update the source|source.*failed|unexpected error') {
        $failed += $name
        Write-Warning "Could not reliably check $name because the WinGet source failed."
        continue
    }
    $installedMatches = @($installedLines | Where-Object { $_ -match [regex]::Escape($id) })
    if ($installedMatches.Count -gt 1) {
        $installed | ForEach-Object { Write-Host $_ }
        $failed += $name
        Write-Warning "Multiple $name installations need individual review. Try -Tool $name -Scope user or -Scope machine; if still ambiguous, inspect 'winget list --exact --id $id --details'."
        continue
    }
    if ($installedCode -ne 0 -or $installedMatches.Count -eq 0) {
        $installed | ForEach-Object { Write-Host $_ }
        if ($Scope) {
            $failed += $name
            Write-Warning "No $Scope-scoped $name installation was identified. WinGet may not report the scope of every installation; inspect 'winget list --exact --id $id --details' before updating."
        }
        elseif (($installedLines -join "`n") -notmatch '(?i)no installed package found matching input criteria') {
            $failed += $name
            Write-Warning "WinGet could not check installed $name (exit code $installedCode)."
        }
        else {
            Write-Host "[SKIP] $name is not installed."
        }
        continue
    }

    $result = & winget list --exact --id $id --upgrade-available --source winget --accept-source-agreements --disable-interactivity @scopeArgs 2>&1
    $code = $LASTEXITCODE
    $result | ForEach-Object { Write-Host $_ }
    $lines = @($result | ForEach-Object { $_.ToString() })

    # WinGet can report a failed source refresh alongside an apparently
    # successful result; don't claim the preview is complete in that case.
    if (($lines -join "`n") -match '(?i)failed in attempting to update the source|source.*failed|unexpected error') {
        $failed += $name
        Write-Warning "Could not reliably check $name because the WinGet source failed."
        continue
    }

    $matches = @($lines | Where-Object { $_ -match [regex]::Escape($id) })
    if ($code -eq 0 -and $matches.Count -eq 1) {
        $available += $name
    }
    elseif ($matches.Count -gt 1) {
        $failed += $name
        Write-Warning "Multiple $name updates need individual review. Rerun with -Tool $name -Scope user or -Scope machine."
    }
    elseif ($code -ne 0 -and ($lines -join "`n") -notmatch '(?i)no installed package found matching input criteria') {
        $failed += $name
        Write-Warning "WinGet could not check $name (exit code $code)."
    }
}

if ($available.Count -eq 0) {
    if ($failed.Count -gt 0) { throw "Unable to check: $($failed -join ', ')." }
    Write-Host "`nNo updates found for the selected tools."
    return
}

Write-Host "`nUpdates found for: $($available -join ', ')"
if ($WhatIfPreference) {
    foreach ($name in $available) {
        [void]$PSCmdlet.ShouldProcess($packages[$name], "Upgrade with WinGet")
    }
}
else {
    $answer = Read-Host "Upgrade these packages? (y/N)"
    if ($answer -notin @("y", "Y")) {
        Write-Host "No packages upgraded."
        if ($failed.Count -gt 0) { throw "Unable to check: $($failed -join ', ')." }
        return
    }

    foreach ($name in $available) {
        $id = $packages[$name]
        if ($PSCmdlet.ShouldProcess($id, "Upgrade with WinGet")) {
            Write-Host "`n[UPDATE] $name ($id)"
            & winget upgrade --exact --id $id --source winget --accept-package-agreements --accept-source-agreements --disable-interactivity @scopeArgs
            if ($LASTEXITCODE -ne 0) {
                $failed += $name
                Write-Warning "Failed to update $name (exit code $LASTEXITCODE)."
            }
        }
    }
}

if ($failed.Count -gt 0) { throw "Unable to check or update: $($failed -join ', ')." }
if ($WhatIfPreference) {
    Write-Host "`nPreview complete. No packages were upgraded."
}
else {
    Write-Host "`nDone. Restart terminals after upgrading Nushell or WezTerm."
}
