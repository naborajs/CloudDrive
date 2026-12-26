<#
.SYNOPSIS
    Packages NS Cloud Drive for GitHub Release distribution (Windows & Linux).
.DESCRIPTION
    Creates clean, production-ready release distributions in dist/:
      1. Windows: NSCloudDrive-v<Version>-Windows-x64.zip (+ .sha256 checksum)
         and standalone NSCloudDrive.exe (+ .sha256 checksum)
         - NSCloudDrive.exe (built from current src/launcher for <Version>)
         - NSCloudDrive.exe.sha256 (matching built executable)
         - NSCloudDrive.TeraBoxBridge.exe (+ .sha256 checksum, built-in TeraBox WebDAV bridge)
         - src/, assets/, docs/, config/, lib/, README.md, LICENSE
      2. Linux VPS: NSCloudDrive-v<Version>-Linux-x64.tar.gz (+ .sha256 checksum)
         - scripts/nsclouddrive (bash launcher)
         - scripts/install-linux.sh (one-click Ubuntu/Debian installer)
         - scripts/systemd/nsclouddrive.service (systemd unit file)
         - src/ (cli, models, services, providers)
         - assets/, docs/, config/, README.md, LICENSE
#>
param(
    [string]$Version = '2.2.11'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$normalizedVersion = $Version.Trim().TrimStart('v', 'V')
if ([string]::IsNullOrWhiteSpace($normalizedVersion)) {
    throw 'Version must not be empty.'
}
if ($normalizedVersion -match '[\\/:*?"<>|\s]') {
    throw "Invalid version '$Version' for release artifact naming."
}
$numericCore = ($normalizedVersion -split '[-+]', 2)[0]
if ($numericCore -notmatch '^\d+(\.\d+){0,3}$') {
    throw "Invalid version format '$Version'. Expected numeric release prefix (e.g. 2.1.3 or 2.1.3.0)."
}

function Copy-StagedDirectory {
    param(
        [Parameter(Mandatory = $true)][string]$SourceDir,
        [Parameter(Mandatory = $true)][string]$DestinationDir
    )

    $excludedDirNames = @('.git', 'bin', 'obj', 'cache', 'logs', 'credentials', 'dist', 'build', 'scratch', '__pycache__')
    $excludedFilePatterns = @('rclone.conf', 'rclone.exe', 'rclone.build.json', '.env', '.env.*', '*.cookie', '*.cookies', '*.session', '*.token', '*.log', '*.old', '*.tmp', '*.pyc')

    if (-not (Test-Path -LiteralPath $DestinationDir -PathType Container)) {
        New-Item -ItemType Directory -Path $DestinationDir -Force | Out-Null
    }

    $entries = @(Get-ChildItem -LiteralPath $SourceDir -Force)
    foreach ($entry in $entries) {
        if ($entry.PSIsContainer) {
            $skipDir = $false
            foreach ($dirName in $excludedDirNames) {
                if ([string]::Equals($entry.Name, $dirName, [System.StringComparison]::OrdinalIgnoreCase)) {
                    $skipDir = $true
                    break
                }
            }
            if ($skipDir) { continue }

            $childDest = Join-Path $DestinationDir $entry.Name
            Copy-StagedDirectory -SourceDir $entry.FullName -DestinationDir $childDest
        } else {
            $skipFile = $false
            foreach ($pattern in $excludedFilePatterns) {
                if ($entry.Name -like $pattern) {
                    $skipFile = $true
                    break
                }
            }
            if ($skipFile) { continue }

            Copy-Item -LiteralPath $entry.FullName -Destination (Join-Path $DestinationDir $entry.Name) -Force
        }
    }
}

function Write-Sha256File {
    param(
        [Parameter(Mandatory = $true)][string]$FilePath,
        [Parameter(Mandatory = $true)][string]$ArtifactName,
        [Parameter(Mandatory = $true)][string]$ChecksumPath
    )

    $hash = (Get-FileHash -LiteralPath $FilePath -Algorithm SHA256).Hash
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($ChecksumPath, "$hash *$ArtifactName`n", $utf8NoBom)
    return $hash
}

function ConvertTo-LinuxShellLf {
    param(
        [Parameter(Mandatory = $true)][string]$StageDir
    )

    if (-not (Test-Path -LiteralPath $StageDir -PathType Container)) {
        return
    }

    # Windows working trees may check out CRLF; normalize staged Linux shell entry points to LF (UTF-8 no BOM) before tar.
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    $stagedFiles = @(Get-ChildItem -LiteralPath $StageDir -Recurse -File)
    foreach ($file in $stagedFiles) {
        $isShellScript = [string]::Equals($file.Extension, '.sh', [System.StringComparison]::OrdinalIgnoreCase)
        $isNamedEntry = (
            [string]::Equals($file.Name, 'nsclouddrive', [System.StringComparison]::OrdinalIgnoreCase) -or
            [string]::Equals($file.Name, 'nsclouddrive-app', [System.StringComparison]::OrdinalIgnoreCase)
        )
        if (-not ($isShellScript -or $isNamedEntry)) {
            continue
        }

        $content = [System.IO.File]::ReadAllText($file.FullName, $utf8NoBom)
        $normalized = $content.Replace("`r`n", "`n").Replace("`r", "`n")
        [System.IO.File]::WriteAllText($file.FullName, $normalized, $utf8NoBom)
    }
}

$repoRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$distDir = Join-Path $repoRoot 'dist'

$winPkgName = "NSCloudDrive-v$normalizedVersion-Windows-x64"
$winZipFile = Join-Path $distDir "$winPkgName.zip"
$winZipChecksumFile = Join-Path $distDir "$winPkgName.zip.sha256"

$linuxPkgName = "NSCloudDrive-v$normalizedVersion-Linux-x64"
$linuxTarFile = Join-Path $distDir "$linuxPkgName.tar.gz"
$linuxTarChecksumFile = Join-Path $distDir "$linuxPkgName.tar.gz.sha256"

$distExeFile = Join-Path $distDir 'NSCloudDrive.exe'
$distExeChecksumFile = Join-Path $distDir 'NSCloudDrive.exe.sha256'

Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host "       NS Cloud Drive Unified Release Packager            " -ForegroundColor White
Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host "Version: $normalizedVersion"
Write-Host "Targets: Windows x64 (.zip) & Linux x64 (.tar.gz)" -ForegroundColor Yellow

# Ensure dist directory exists without deleting unrelated existing outputs
New-Item -ItemType Directory -Path $distDir -Force | Out-Null

# Stage in an isolated temporary directory so repo root and unrelated dist files remain untouched
$stageRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("NSCloudDrive-release-$normalizedVersion-" + [Guid]::NewGuid().ToString('N'))
$winStageDir = Join-Path $stageRoot $winPkgName
$linuxStageDir = Join-Path $stageRoot $linuxPkgName
$stagedExePath = Join-Path $winStageDir 'NSCloudDrive.exe'
$stagedExeChecksumPath = Join-Path $winStageDir 'NSCloudDrive.exe.sha256'
$tempWinZipFile = Join-Path $stageRoot "$winPkgName.zip"
$tempLinuxTarFile = Join-Path $stageRoot "$linuxPkgName.tar.gz"

try {
    New-Item -ItemType Directory -Path $winStageDir -Force | Out-Null
    New-Item -ItemType Directory -Path $linuxStageDir -Force | Out-Null

    # --------------------------------------------------------------------------
    # 1. WINDOWS PACKAGE
    # --------------------------------------------------------------------------
    Write-Host "`n[1/2] Building Windows Release Package ($winPkgName)..." -ForegroundColor Cyan

    Write-Host "Building version-matched Windows executable from current source..." -ForegroundColor Yellow
    $null = & (Join-Path $PSScriptRoot 'Build-Executable.ps1') -Version $normalizedVersion -OutputPath $stagedExePath -NoShellIntegration
    if (-not (Test-Path -LiteralPath $stagedExePath -PathType Leaf)) {
        throw "Launcher build did not produce expected executable at $stagedExePath"
    }

    $exeHash = Write-Sha256File -FilePath $stagedExePath -ArtifactName 'NSCloudDrive.exe' -ChecksumPath $stagedExeChecksumPath

    $stagedBridgeExePath = Join-Path $winStageDir 'NSCloudDrive.TeraBoxBridge.exe'
    $stagedBridgeChecksumPath = Join-Path $winStageDir 'NSCloudDrive.TeraBoxBridge.exe.sha256'
    if (-not (Test-Path -LiteralPath $stagedBridgeExePath -PathType Leaf)) {
        throw "Launcher build did not produce expected TeraBox bridge executable at $stagedBridgeExePath"
    }
    $null = Write-Sha256File -FilePath $stagedBridgeExePath -ArtifactName 'NSCloudDrive.TeraBoxBridge.exe' -ChecksumPath $stagedBridgeChecksumPath

    Copy-Item -LiteralPath (Join-Path $repoRoot 'README.md') -Destination (Join-Path $winStageDir 'README.md') -Force
    Copy-Item -LiteralPath (Join-Path $repoRoot 'LICENSE') -Destination (Join-Path $winStageDir 'LICENSE') -Force
    if (Test-Path -LiteralPath (Join-Path $repoRoot 'CONTRIBUTING.md') -PathType Leaf) {
        Copy-Item -LiteralPath (Join-Path $repoRoot 'CONTRIBUTING.md') -Destination (Join-Path $winStageDir 'CONTRIBUTING.md') -Force
    }
    if (Test-Path -LiteralPath (Join-Path $repoRoot 'NSCloudDrive.cmd') -PathType Leaf) {
        Copy-Item -LiteralPath (Join-Path $repoRoot 'NSCloudDrive.cmd') -Destination (Join-Path $winStageDir 'NSCloudDrive.cmd') -Force
    }

    foreach ($dirName in @('src', 'scripts', 'assets', 'docs', 'lib', 'config')) {
        $sourceSubDir = Join-Path $repoRoot $dirName
        if (Test-Path -LiteralPath $sourceSubDir -PathType Container) {
            Copy-StagedDirectory -SourceDir $sourceSubDir -DestinationDir (Join-Path $winStageDir $dirName)
        }
    }

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [System.IO.Compression.ZipFile]::CreateFromDirectory($winStageDir, $tempWinZipFile, [System.IO.Compression.CompressionLevel]::Optimal, $false)

    Copy-Item -LiteralPath $stagedExePath -Destination $distExeFile -Force
    $null = Write-Sha256File -FilePath $distExeFile -ArtifactName 'NSCloudDrive.exe' -ChecksumPath $distExeChecksumFile

    Copy-Item -LiteralPath $tempWinZipFile -Destination $winZipFile -Force
    $winZipHash = Write-Sha256File -FilePath $winZipFile -ArtifactName "$winPkgName.zip" -ChecksumPath $winZipChecksumFile

    Write-Host "  [OK] Windows executable emitted: $distExeFile (SHA-256: $exeHash)" -ForegroundColor Green
    Write-Host "  [OK] Windows archive created: $winZipFile" -ForegroundColor Green
    Write-Host "       Size: $([Math]::Round((Get-Item -LiteralPath $winZipFile).Length / 1MB, 2)) MB | SHA-256: $winZipHash"

    # --------------------------------------------------------------------------
    # 2. LINUX VPS PACKAGE
    # --------------------------------------------------------------------------
    Write-Host "`n[2/2] Building Linux VPS Package ($linuxPkgName)..." -ForegroundColor Cyan

    Copy-Item -LiteralPath (Join-Path $repoRoot 'README.md') -Destination (Join-Path $linuxStageDir 'README.md') -Force
    Copy-Item -LiteralPath (Join-Path $repoRoot 'LICENSE') -Destination (Join-Path $linuxStageDir 'LICENSE') -Force
    if (Test-Path -LiteralPath (Join-Path $repoRoot 'CONTRIBUTING.md') -PathType Leaf) {
        Copy-Item -LiteralPath (Join-Path $repoRoot 'CONTRIBUTING.md') -Destination (Join-Path $linuxStageDir 'CONTRIBUTING.md') -Force
    }

    foreach ($dirName in @('src', 'scripts', 'assets', 'docs', 'config')) {
        $sourceSubDir = Join-Path $repoRoot $dirName
        if (Test-Path -LiteralPath $sourceSubDir -PathType Container) {
            Copy-StagedDirectory -SourceDir $sourceSubDir -DestinationDir (Join-Path $linuxStageDir $dirName)
        }
    }

    ConvertTo-LinuxShellLf -StageDir $linuxStageDir

    # Create tar.gz using native tar utility from stageRoot using relative paths
    $tarCmd = Get-Command 'tar.exe', 'tar' -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $tarCmd) {
        throw "tar utility not found; cannot create $linuxTarFile."
    }

    Push-Location $stageRoot
    try {
        & $tarCmd.Source -czf "$linuxPkgName.tar.gz" $linuxPkgName
        if ($LASTEXITCODE -ne 0) {
            throw "tar failed with exit code $LASTEXITCODE while creating $tempLinuxTarFile."
        }
    } finally {
        Pop-Location
    }

    if (-not (Test-Path -LiteralPath $tempLinuxTarFile -PathType Leaf)) {
        throw "Expected Linux archive was not created at $tempLinuxTarFile."
    }

    Copy-Item -LiteralPath $tempLinuxTarFile -Destination $linuxTarFile -Force
    $linuxTarHash = Write-Sha256File -FilePath $linuxTarFile -ArtifactName "$linuxPkgName.tar.gz" -ChecksumPath $linuxTarChecksumFile

    Write-Host "  [OK] Linux archive created: $linuxTarFile" -ForegroundColor Green
    Write-Host "       Size: $([Math]::Round((Get-Item -LiteralPath $linuxTarFile).Length / 1MB, 2)) MB | SHA-256: $linuxTarHash"
} finally {
    if (Test-Path -LiteralPath $stageRoot) {
        Remove-Item -LiteralPath $stageRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Write-Host "`n==========================================================" -ForegroundColor Cyan
Write-Host "         UNIFIED RELEASE DISTRIBUTION READY               " -ForegroundColor Green
Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host "Launcher Binary:  $distExeFile" -ForegroundColor White
Write-Host "Launcher Checksum:$distExeChecksumFile" -ForegroundColor White
Write-Host "Windows Release:  $winZipFile" -ForegroundColor White
Write-Host "Windows Checksum: $winZipChecksumFile" -ForegroundColor White
Write-Host "Linux Release:    $linuxTarFile" -ForegroundColor White
Write-Host "Linux Checksum:   $linuxTarChecksumFile" -ForegroundColor White
Write-Host "Dist Directory:   $distDir" -ForegroundColor White
