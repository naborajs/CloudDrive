<#
.SYNOPSIS
    Safely previews or removes disposable NS Cloud Drive build and test artifacts on the local machine.
.DESCRIPTION
    Cleans only known disposable items:
      1. Outdated release files/folders in dist/ (preserving -KeepVersion assets unless -IncludeCurrentDist is set)
      2. *.old locked-binary backups in repo root and %LOCALAPPDATA%\NSCloudDrive\tools\bridge\
      3. Disposable NS Cloud Drive test/build directories and scripts in %TEMP%
      4. Python __pycache__ folders inside src\web and tests\
    Never touches credentials, config, state, installed tools (rclone/cpx), or D:\CloudCache user/VFS data.
#>
[CmdletBinding()]
param(
    [switch]$DryRun,
    [switch]$Execute,
    [string]$KeepVersion = '2.1.0',
    [switch]$IncludeCurrentDist
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ($DryRun -and $Execute) {
    throw 'Specify either -DryRun or -Execute, not both.'
}
if (-not $DryRun -and -not $Execute) {
    $DryRun = $true
}

$repoRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$distDir = Join-Path $repoRoot 'dist'
$tempRoot = [System.IO.Path]::GetTempPath()

$candidates = [System.Collections.Generic.List[object]]::new()

function Add-CleanupCandidate {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Category
    )
    if (-not (Test-Path -LiteralPath $Path)) { return }
    $item = Get-Item -LiteralPath $Path -Force
    $bytes = [int64]0
    if ($item.PSIsContainer) {
        try {
            $files = @(Get-ChildItem -LiteralPath $Path -Recurse -File -Force -ErrorAction SilentlyContinue)
            foreach ($f in $files) { $bytes += [int64]$f.Length }
        } catch { }
    } else {
        $bytes = [int64]$item.Length
    }
    $candidates.Add([pscustomobject]@{
        Category = $Category
        IsDirectory = [bool]$item.PSIsContainer
        Path = $item.FullName
        Bytes = $bytes
    })
}

# 1. Stale dist/ build artifacts
if (Test-Path -LiteralPath $distDir -PathType Container) {
    $keepNames = @(
        "NSCloudDrive-v$KeepVersion-Windows-x64.zip",
        "NSCloudDrive-v$KeepVersion-Windows-x64.zip.sha256",
        "NSCloudDrive-v$KeepVersion-Linux-x64.tar.gz",
        "NSCloudDrive-v$KeepVersion-Linux-x64.tar.gz.sha256",
        'NSCloudDrive.exe',
        'NSCloudDrive.exe.sha256'
    )
    foreach ($entry in @(Get-ChildItem -LiteralPath $distDir -Force)) {
        if (-not $IncludeCurrentDist -and ($keepNames -contains $entry.Name)) {
            continue
        }
        Add-CleanupCandidate -Path $entry.FullName -Category 'dist-stale'
    }
}

# 2. *.old locked-executable backups
foreach ($oldFile in @(Get-ChildItem -LiteralPath $repoRoot -Filter '*.old' -File -Force -ErrorAction SilentlyContinue)) {
    Add-CleanupCandidate -Path $oldFile.FullName -Category 'old-backup'
}
if (-not [string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) {
    $bridgeToolsDir = Join-Path $env:LOCALAPPDATA 'NSCloudDrive\tools\bridge'
    if (Test-Path -LiteralPath $bridgeToolsDir -PathType Container) {
        foreach ($oldBridge in @(Get-ChildItem -LiteralPath $bridgeToolsDir -Filter '*.old' -File -Force -ErrorAction SilentlyContinue)) {
            Add-CleanupCandidate -Path $oldBridge.FullName -Category 'old-backup'
        }
    }
}

# 3. Disposable NS Cloud Drive test & build leftovers in %TEMP%
$tempRegex = '^(nscd_suite_|NSCloudDrive-startup-timer-|NSCloudDrive-release-|NSCloudDrive-build-|NSCloudDrive-bridge-build-|NSCloudDrive_Bridge_|NSCloudDrive_SecurityAudit_|cache_quota_test_|ci_app_|ci_loc_|ci_sim_|rclone-v[\d\.]+-ci-check|nsclouddrive-hydrogen-.*\.ps1$)'
foreach ($tmpEntry in @(Get-ChildItem -LiteralPath $tempRoot -Force -ErrorAction SilentlyContinue)) {
    if ($tmpEntry.Name -match $tempRegex) {
        Add-CleanupCandidate -Path $tmpEntry.FullName -Category 'temp-test-build'
    }
}

# 4. Python __pycache__ in src/web and tests
foreach ($pyBase in @((Join-Path $repoRoot 'src\web'), (Join-Path $repoRoot 'tests'))) {
    if (Test-Path -LiteralPath $pyBase -PathType Container) {
        foreach ($cacheDir in @(Get-ChildItem -LiteralPath $pyBase -Directory -Filter '__pycache__' -Recurse -Force -ErrorAction SilentlyContinue)) {
            Add-CleanupCandidate -Path $cacheDir.FullName -Category 'pycache'
        }
    }
}

$totalBytes = [int64]0
foreach ($c in $candidates) { $totalBytes += [int64]$c.Bytes }
$totalMb = [Math]::Round($totalBytes / 1MB, 2)

if ($DryRun) {
    Write-Output "[DRY-RUN] Found $($candidates.Count) disposable item(s) totaling $totalMb MB:"
    foreach ($c in $candidates) {
        $sizeKb = [Math]::Round($c.Bytes / 1KB, 1)
        Write-Output "  [$($c.Category)] $($c.Path) ($sizeKb KB)"
    }
    return
}

$removedCount = 0
$reclaimedBytes = [int64]0
foreach ($c in $candidates) {
    try {
        if ($c.IsDirectory) {
            Remove-Item -LiteralPath $c.Path -Recurse -Force -ErrorAction Stop
        } else {
            Remove-Item -LiteralPath $c.Path -Force -ErrorAction Stop
        }
        $removedCount++
        $reclaimedBytes += [int64]$c.Bytes
        Write-Output "[REMOVED] $($c.Path)"
    } catch {
        Write-Warning "Could not remove $($c.Path): $($_.Exception.Message)"
    }
}

$reclaimedMb = [Math]::Round($reclaimedBytes / 1MB, 2)
Write-Output "[DONE] Removed $removedCount / $($candidates.Count) item(s), reclaimed $reclaimedMb MB."
