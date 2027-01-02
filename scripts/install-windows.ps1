<#
.SYNOPSIS
    NS Cloud Drive one-command Windows installer (Windows 10 / 11 / 12).
.DESCRIPTION
    Detects your Windows release, build number, and CPU architecture, downloads
    the matching NS Cloud Drive release bundle from GitHub Releases, verifies
    its SHA-256 checksum when published, extracts to %LOCALAPPDATA%\NSCloudDrive\app,
    and optionally creates a Start Menu shortcut and launches the app.
.EXAMPLE
    irm https://raw.githubusercontent.com/naborajs/CloudDrive/main/scripts/install-windows.ps1 | iex
#>
[CmdletBinding()]
param(
    [string]$InstallDir = '',
    [switch]$DryRun,
    [switch]$NoLaunch,
    [switch]$NoShortcut
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Ensure TLS 1.2 for Windows PowerShell 5.1 HTTPS requests
try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
} catch { }

function Get-WindowsSystemProfile {
    $regPath = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    $build = [Environment]::OSVersion.Version.Build
    $productName = 'Windows'
    $displayVersion = ''
    try {
        if (Test-Path -LiteralPath $regPath) {
            $cv = Get-ItemProperty -LiteralPath $regPath -ErrorAction Stop
            if ($cv.PSObject.Properties['CurrentBuild'] -and $cv.CurrentBuild) {
                $parsed = 0
                if ([int]::TryParse([string]$cv.CurrentBuild, [ref]$parsed)) { $build = $parsed }
            }
            if ($cv.PSObject.Properties['ProductName'] -and $cv.ProductName) {
                $productName = [string]$cv.ProductName
            }
            if ($cv.PSObject.Properties['DisplayVersion'] -and $cv.DisplayVersion) {
                $displayVersion = [string]$cv.DisplayVersion
            }
        }
    } catch { }

    $family = if ($productName -match 'Windows 12' -or $build -ge 27500) {
        'Windows 12'
    } elseif ($build -ge 22000) {
        'Windows 11'
    } elseif ($build -ge 10240) {
        'Windows 10'
    } else {
        'Windows (Legacy)'
    }

    $archRaw = [string]$env:PROCESSOR_ARCHITEW6432
    if ([string]::IsNullOrWhiteSpace($archRaw)) { $archRaw = [string]$env:PROCESSOR_ARCHITECTURE }
    $arch = switch -Regex ($archRaw) {
        'ARM64' { 'arm64' }
        'AMD64|X64' { 'x64' }
        default { 'x64' }
    }

    return [pscustomobject]@{
        Family = $family
        Build = $build
        DisplayVersion = $displayVersion
        Arch = $arch
        IsSupported = ($build -ge 10240)
    }
}

function Test-ToolInstalled {
    param([string]$CommandName, [string[]]$ExtraPaths = @())
    if (Get-Command $CommandName -ErrorAction SilentlyContinue) { return $true }
    foreach ($p in $ExtraPaths) {
        if ($p -and (Test-Path -LiteralPath $p)) { return $true }
    }
    return $false
}

function Select-WindowsReleaseAsset {
    param([object[]]$Assets, [string]$Arch)
    if (-not $Assets -or $Assets.Count -eq 0) { return $null }

    # Prefer architecture-specific Windows ZIP, then generic Windows x64 ZIP (emulated cleanly on Windows 11/12 ARM64)
    $patterns = @(
        "(?i)windows.*$Arch.*\.zip$",
        '(?i)windows.*x64.*\.zip$',
        '(?i)windows.*\.zip$',
        '(?i)NSCloudDrive.*\.zip$'
    )
    foreach ($pat in $patterns) {
        foreach ($a in $Assets) {
            if ($a.name -match $pat -and $a.name -notmatch '(?i)\.sha256$') {
                return $a
            }
        }
    }
    return $null
}

function Select-ChecksumAsset {
    param([object[]]$Assets, [string]$TargetName)
    if (-not $Assets -or [string]::IsNullOrWhiteSpace($TargetName)) { return $null }
    $exact = "$TargetName.sha256"
    foreach ($a in $Assets) {
        if ([string]$a.name -eq $exact) { return $a }
    }
    return $null
}

Write-Host ''
Write-Host '=== NS Cloud Drive - Windows Installer ===' -ForegroundColor Cyan

$sys = Get-WindowsSystemProfile
$verLabel = if ($sys.DisplayVersion) { " $($sys.DisplayVersion)" } else { '' }
Write-Host ("Detected: {0}{1} (Build {2}, {3})" -f $sys.Family, $verLabel, $sys.Build, $sys.Arch) -ForegroundColor Gray

if (-not $sys.IsSupported) {
    throw "Unsupported Windows build ($($sys.Build)). NS Cloud Drive requires Windows 10 (build 10240+), Windows 11, or Windows 12."
}
if ($sys.Arch -eq 'arm64') {
    Write-Host 'Note: Windows ARM64 detected; selecting arm64 asset if available, or x64 via Windows emulation.' -ForegroundColor Yellow
}

$targetDir = if ([string]::IsNullOrWhiteSpace($InstallDir)) {
    $localApp = if ($env:LOCALAPPDATA) { $env:LOCALAPPDATA } else { [Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData) }
    Join-Path (Join-Path $localApp 'NSCloudDrive') 'app'
} else {
    $InstallDir
}

$headers = @{
    Accept = 'application/vnd.github+json'
    'User-Agent' = 'ns-clouddrive-windows-installer'
}

Write-Host 'Checking latest GitHub Release...' -ForegroundColor Gray
$release = Invoke-RestMethod -Uri 'https://api.github.com/repos/naborajs/CloudDrive/releases/latest' -Headers $headers -TimeoutSec 20
$tag = [string]$release.tag_name
$assets = @($release.assets)
$zipAsset = Select-WindowsReleaseAsset -Assets $assets -Arch $sys.Arch
if (-not $zipAsset) {
    throw "Could not find a downloadable Windows ZIP asset in release $tag."
}
$shaAsset = Select-ChecksumAsset -Assets $assets -TargetName ([string]$zipAsset.name)

$sizeMb = if ($zipAsset.PSObject.Properties['size'] -and [int64]$zipAsset.size -gt 0) {
    [Math]::Round([int64]$zipAsset.size / 1MB, 2)
} else { 0 }

Write-Host ("Release : {0}" -f $tag) -ForegroundColor Green
Write-Host ("Package : {0} ({1} MB)" -f $zipAsset.name, $sizeMb) -ForegroundColor Green
Write-Host ("Target  : {0}" -f $targetDir) -ForegroundColor Gray
Write-Host ("SHA-256 : {0}" -f $(if ($shaAsset) { "Will verify via $($shaAsset.name)" } else { 'No separate .sha256 asset published' })) -ForegroundColor Gray

# Check optional prerequisites (never silently install drivers without user consent)
$hasRclone = Test-ToolInstalled -CommandName 'rclone' -ExtraPaths @(
    "$env:ProgramFiles\rclone\rclone.exe",
    "$env:LOCALAPPDATA\NSCloudDrive\bin\rclone.exe"
)
$hasWinFsp = Test-ToolInstalled -CommandName 'winfsp' -ExtraPaths @(
    "${env:ProgramFiles(x86)}\WinFsp\bin\winfsp-x64.dll",
    "$env:ProgramFiles\WinFsp\bin\winfsp-x64.dll"
)
if (-not $hasRclone) {
    Write-Host 'Tip: rclone not detected yet. Install anytime with: winget install Rclone.Rclone' -ForegroundColor Yellow
}
if (-not $hasWinFsp) {
    Write-Host 'Tip: WinFsp not detected yet. Install anytime with: winget install WinFsp.WinFsp' -ForegroundColor Yellow
}

if ($DryRun) {
    Write-Host '[DryRun] Verified release & OS compatibility. Zero files written.' -ForegroundColor Cyan
    return
}

$tmpRoot = Join-Path ([IO.Path]::GetTempPath()) ("nscd-install-" + [Guid]::NewGuid().ToString('N'))
$zipPath = Join-Path $tmpRoot ([string]$zipAsset.name)
$stageDir = Join-Path $tmpRoot 'extract'
New-Item -ItemType Directory -Path $stageDir -Force | Out-Null

try {
    Write-Host "Downloading $($zipAsset.name)..." -ForegroundColor Cyan
    Invoke-WebRequest -Uri ([string]$zipAsset.browser_download_url) -OutFile $zipPath -UseBasicParsing -TimeoutSec 180

    if ($shaAsset) {
        Write-Host 'Verifying SHA-256 checksum...' -ForegroundColor Gray
        $shaText = (Invoke-WebRequest -Uri ([string]$shaAsset.browser_download_url) -UseBasicParsing -TimeoutSec 30).Content
        $expected = ([regex]::Match([string]$shaText, '\b[0-9a-fA-F]{64}\b')).Value.ToLowerInvariant()
        if (-not $expected) {
            throw "Published checksum file $($shaAsset.name) did not contain a valid SHA-256 hash."
        }
        $actual = (Get-FileHash -LiteralPath $zipPath -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($actual -ne $expected) {
            throw "SHA-256 checksum mismatch! Expected $expected, got $actual. Aborting install."
        }
        Write-Host ("Checksum OK ({0}...)" -f $actual.Substring(0, 12)) -ForegroundColor Green
    }

    Write-Host 'Extracting package...' -ForegroundColor Cyan
    Expand-Archive -LiteralPath $zipPath -DestinationPath $stageDir -Force

    # Handle single top-level wrapper folder inside release zip cleanly
    $topEntries = @(Get-ChildItem -LiteralPath $stageDir -Force)
    $copyFrom = if ($topEntries.Count -eq 1 -and $topEntries[0].PSIsContainer) {
        $topEntries[0].FullName
    } else {
        $stageDir
    }

    if (-not (Test-Path -LiteralPath $targetDir)) {
        New-Item -ItemType Directory -Path $targetDir -Force | Out-Null
    }
    Copy-Item -Path (Join-Path $copyFrom '*') -Destination $targetDir -Recurse -Force

    $exePath = Join-Path $targetDir 'NSCloudDrive.exe'
    if (-not (Test-Path -LiteralPath $exePath -PathType Leaf)) {
        $found = Get-ChildItem -LiteralPath $targetDir -Filter 'NSCloudDrive.exe' -Recurse -File | Select-Object -First 1
        if ($found) { $exePath = $found.FullName }
    }

    if (-not $NoShortcut -and (Test-Path -LiteralPath $exePath -PathType Leaf)) {
        try {
            $startMenuDir = [Environment]::GetFolderPath([Environment+SpecialFolder]::Programs)
            $shortcutPath = Join-Path $startMenuDir 'NS Cloud Drive.lnk'
            $wsh = New-Object -ComObject WScript.Shell
            $lnk = $wsh.CreateShortcut($shortcutPath)
            $lnk.TargetPath = $exePath
            $lnk.WorkingDirectory = (Split-Path -Parent $exePath)
            $lnk.Description = 'NS Cloud Drive - Native local drives for every cloud'
            $lnk.Save()
            Write-Host "Shortcut created: $shortcutPath" -ForegroundColor Gray
        } catch {
            Write-Host "Note: Could not create Start Menu shortcut ($($_.Exception.Message))." -ForegroundColor Yellow
        }
    }

    Write-Host ''
    Write-Host "Installed NS Cloud Drive $tag successfully!" -ForegroundColor Green
    Write-Host "Location: $targetDir" -ForegroundColor Gray

    if (-not $NoLaunch -and (Test-Path -LiteralPath $exePath -PathType Leaf)) {
        Write-Host 'Launching NS Cloud Drive...' -ForegroundColor Cyan
        Start-Process -FilePath $exePath -WorkingDirectory (Split-Path -Parent $exePath)
    }
} finally {
    if (Test-Path -LiteralPath $tmpRoot) {
        Remove-Item -LiteralPath $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}
