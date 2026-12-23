Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Write-Output 'Testing In-App Update Checker & Verified Updater...'

$repoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'src\services\SettingsManager.ps1')
. (Join-Path $repoRoot 'src\services\UpdateCheckerService.ps1')

$passed = 0
function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) {
        throw "ASSERT FAILED: $Message"
    }
    $script:passed++
    Write-Output "  [PASS] $Message"
}

$tmpRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('nscd_upd_test_' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
$cfgDir = Join-Path $tmpRoot 'config'
$stateDir = Join-Path $tmpRoot 'state'
$stageRoot = Join-Path $tmpRoot 'stage'
$installDir = Join-Path $tmpRoot 'install'
[void](New-Item -ItemType Directory -Path $cfgDir -Force)
[void](New-Item -ItemType Directory -Path $stateDir -Force)
[void](New-Item -ItemType Directory -Path $installDir -Force)

$origEnvDisable = $env:NSCD_NO_UPDATE_CHECK
try {
    $env:NSCD_NO_UPDATE_CHECK = $null
    Set-SettingsDirectoryOverride -Path $cfgDir

    # 1. Default settings
    $defaults = Get-DefaultSettings
    Assert-True ($defaults.Contains('AutoCheckUpdates') -and $defaults.AutoCheckUpdates -eq $true) 'AutoCheckUpdates defaults to true'
    Assert-True ($defaults.Contains('DismissedStarPrompt') -and $defaults.DismissedStarPrompt -eq $false) 'DismissedStarPrompt defaults to false'

    # 2. Version comparisons
    Assert-True ((Compare-AppVersions -CandidateVersion 'v2.1.4' -CurrentVersion '2.1.3') -gt 0) 'v2.1.4 > 2.1.3'
    Assert-True ((Compare-AppVersions -CandidateVersion '2.1.3' -CurrentVersion '2.1.3') -eq 0) '2.1.3 == 2.1.3'
    Assert-True ((Compare-AppVersions -CandidateVersion '2.1.2' -CurrentVersion '2.1.3') -lt 0) '2.1.2 < 2.1.3'
    Assert-True ((Compare-AppVersions -CandidateVersion '2.2.0' -CurrentVersion '2.2.0-beta.1') -gt 0) 'stable outranks prerelease'

    # 3. Trusted URL enforcement
    Assert-True (Test-TrustedUpdateUrl 'https://api.github.com/repos/naborajs/CloudDrive/releases/latest') 'Allows api.github.com HTTPS'
    Assert-True (Test-TrustedUpdateUrl 'https://github.com/naborajs/CloudDrive/releases/download/v2.1.4/NSCloudDrive-v2.1.4-Windows-x64.zip') 'Allows github.com HTTPS'
    Assert-True (Test-TrustedUpdateUrl 'https://objects.githubusercontent.com/some/asset.zip') 'Allows objects.githubusercontent.com HTTPS'
    Assert-True (-not (Test-TrustedUpdateUrl 'http://github.com/naborajs/CloudDrive/releases/latest')) 'Blocks plain HTTP URL'
    Assert-True (-not (Test-TrustedUpdateUrl 'https://evil.example.com/NSCloudDrive.zip')) 'Blocks untrusted host URL'

    # 4. Env override & disabled setting
    $disabledSettings = @{ AutoCheckUpdates = $false }
    Assert-True (-not (Test-UpdateCheckEnabled -Settings $disabledSettings)) 'Disabled when AutoCheckUpdates is false'
    $env:NSCD_NO_UPDATE_CHECK = '1'
    Assert-True (-not (Test-UpdateCheckEnabled -Settings @{ AutoCheckUpdates = $true })) 'NSCD_NO_UPDATE_CHECK=1 overrides enabled setting'
    $env:NSCD_NO_UPDATE_CHECK = $null

    # 5. Update check detects newer release and persists state + respects 12h cooldown
    $calls = 0
    $mockTransport = {
        param($url)
        $script:calls++
        return @{
            tag_name = 'v2.2.0'
            html_url = 'https://github.com/naborajs/CloudDrive/releases/tag/v2.2.0'
            draft = $false
            prerelease = $false
            body = 'Release v2.2.0 test notes'
            assets = @(
                @{
                    name = 'NSCloudDrive-v2.2.0-Windows-x64.zip'
                    browser_download_url = 'https://github.com/naborajs/CloudDrive/releases/download/v2.2.0/NSCloudDrive-v2.2.0-Windows-x64.zip'
                },
                @{
                    name = 'NSCloudDrive-v2.2.0-Windows-x64.zip.sha256'
                    browser_download_url = 'https://github.com/naborajs/CloudDrive/releases/download/v2.2.0/NSCloudDrive-v2.2.0-Windows-x64.zip.sha256'
                }
            )
        } | ConvertTo-Json -Depth 5
    }
    $r1 = Invoke-ReleaseUpdateCheck -Settings @{ AutoCheckUpdates = $true } -CurrentVersion '2.1.3' -Platform 'windows' -StateDirectoryOverride $stateDir -Transport $mockTransport
    Assert-True ($r1.Checked -and $r1.UpdateAvailable -and $r1.LatestVersion -eq '2.2.0') 'Detects v2.2.0 update over v2.1.3'
    Assert-True ($r1.Sha256Url -like '*.sha256') 'Captures matching .sha256 sidecar URL'
    Assert-True ($calls -eq 1) 'First check invoked transport once'

    $r2 = Invoke-ReleaseUpdateCheck -Settings @{ AutoCheckUpdates = $true } -CurrentVersion '2.1.3' -Platform 'windows' -StateDirectoryOverride $stateDir -Transport $mockTransport
    Assert-True ((-not $r2.Checked) -and $r2.Reason -eq 'cooldown' -and $calls -eq 1) 'Second check respects 12h cooldown'

    $cached = Get-CachedUpdateStatus -CurrentVersion '2.1.3' -StateDirectoryOverride $stateDir
    Assert-True ($cached.HasData -and $cached.UpdateAvailable -and $cached.LatestVersion -eq '2.2.0') 'Cached state reports available update'

    # 6. Offline check fails gracefully
    $offline = Invoke-ReleaseUpdateCheck -Force -CurrentVersion '2.1.3' -StateDirectoryOverride $stateDir -Transport { throw 'offline' }
    Assert-True ((-not $offline.Checked) -and $offline.Reason -eq 'network_error') 'Offline failure returns cleanly without throwing'

    # 7. SHA-256 verification & Zip-Slip rejection
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $fakePayloadDir = Join-Path $tmpRoot 'fake-payload'
    [void](New-Item -ItemType Directory -Path $fakePayloadDir -Force)
    [System.IO.File]::WriteAllText((Join-Path $fakePayloadDir 'NSCloudDrive.exe'), 'FAKE-EXE-CONTENT', [System.Text.Encoding]::ASCII)
    [System.IO.File]::WriteAllText((Join-Path $fakePayloadDir 'version.txt'), '2.2.0', [System.Text.Encoding]::ASCII)
    $goodZip = Join-Path $tmpRoot 'good.zip'
    [System.IO.Compression.ZipFile]::CreateFromDirectory($fakePayloadDir, $goodZip)
    $goodHash = (Get-FileHash -LiteralPath $goodZip -Algorithm SHA256).Hash.ToLowerInvariant()
    $badShaFile = Join-Path $tmpRoot 'bad.sha256'
    [System.IO.File]::WriteAllText($badShaFile, (('0' * 64) + ' *good.zip'), [System.Text.Encoding]::ASCII)
    $goodShaFile = Join-Path $tmpRoot 'good.sha256'
    [System.IO.File]::WriteAllText($goodShaFile, ($goodHash + ' *good.zip'), [System.Text.Encoding]::ASCII)

    $mismatchRes = Install-VerifiedWindowsUpdate `
        -Version '2.2.0' `
        -AssetUrl 'https://github.com/naborajs/CloudDrive/releases/download/v2.2.0/NSCloudDrive-v2.2.0-Windows-x64.zip' `
        -Sha256Url 'https://github.com/naborajs/CloudDrive/releases/download/v2.2.0/NSCloudDrive-v2.2.0-Windows-x64.zip.sha256' `
        -InstallDirectory $installDir `
        -StagingRootOverride $stageRoot `
        -SkipRelaunch `
        -DownloadTransport {
            param($u, $outPath)
            if ($u -like '*.sha256') { Copy-Item -LiteralPath $badShaFile -Destination $outPath -Force }
            else { Copy-Item -LiteralPath $goodZip -Destination $outPath -Force }
        }
    Assert-True ((-not $mismatchRes.Ok) -and $mismatchRes.Reason -eq 'sha256_mismatch') 'Rejects mismatched SHA-256 checksum'

    $untrustedRes = Install-VerifiedWindowsUpdate `
        -Version '2.2.0' `
        -AssetUrl 'https://evil.example.com/pkg.zip' `
        -Sha256Url 'https://evil.example.com/pkg.zip.sha256' `
        -InstallDirectory $installDir `
        -StagingRootOverride $stageRoot `
        -SkipRelaunch
    Assert-True ((-not $untrustedRes.Ok) -and $untrustedRes.Reason -eq 'untrusted_asset_url') 'Rejects untrusted download host'

    Assert-True (-not (Test-ZipEntrySafe -EntryFullName '..\evil.exe' -DestinationRoot $installDir)) 'Blocks Zip-Slip relative traversal'
    Assert-True (-not (Test-ZipEntrySafe -EntryFullName 'C:\Windows\evil.exe' -DestinationRoot $installDir)) 'Blocks Zip-Slip absolute Windows path'
    Assert-True (Test-ZipEntrySafe -EntryFullName 'src\NSCloudDrive.ps1' -DestinationRoot $installDir) 'Allows safe relative zip entry'

    $okRes = Install-VerifiedWindowsUpdate `
        -Version '2.2.0' `
        -AssetUrl 'https://github.com/naborajs/CloudDrive/releases/download/v2.2.0/NSCloudDrive-v2.2.0-Windows-x64.zip' `
        -Sha256Url 'https://github.com/naborajs/CloudDrive/releases/download/v2.2.0/NSCloudDrive-v2.2.0-Windows-x64.zip.sha256' `
        -InstallDirectory $installDir `
        -StagingRootOverride $stageRoot `
        -SkipRelaunch `
        -DownloadTransport {
            param($u, $outPath)
            if ($u -like '*.sha256') { Copy-Item -LiteralPath $goodShaFile -Destination $outPath -Force }
            else { Copy-Item -LiteralPath $goodZip -Destination $outPath -Force }
        }
    Assert-True ($okRes.Ok -and (Test-Path -LiteralPath $okRes.UpdaterScript -PathType Leaf) -and (Test-Path -LiteralPath $okRes.ManifestPath -PathType Leaf)) 'Stages verified update and generates apply-update.ps1 + apply-update.json'

    # Apply the generated updater script via Start-Process with quoted -File path (handles spaces cleanly)
    $spaceStageRoot = Join-Path $tmpRoot 'stage with spaces'
    $spaceInstallDir = Join-Path $tmpRoot 'install with spaces'
    $spaceRes = Install-VerifiedWindowsUpdate `
        -Version '2.2.0' `
        -AssetUrl 'https://github.com/naborajs/CloudDrive/releases/download/v2.2.0/NSCloudDrive-v2.2.0-Windows-x64.zip' `
        -Sha256Url 'https://github.com/naborajs/CloudDrive/releases/download/v2.2.0/NSCloudDrive-v2.2.0-Windows-x64.zip.sha256' `
        -InstallDirectory $spaceInstallDir `
        -StagingRootOverride $spaceStageRoot `
        -SkipRelaunch `
        -DownloadTransport {
            param($u, $outPath)
            if ($u -like '*.sha256') { Copy-Item -LiteralPath $goodShaFile -Destination $outPath -Force }
            else { Copy-Item -LiteralPath $goodZip -Destination $outPath -Force }
        }
    $quotedArg = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + ([string]$spaceRes.UpdaterScript).Replace('"', '\"') + '"'
    $proc = Start-Process -FilePath 'powershell.exe' -ArgumentList $quotedArg -WindowStyle Hidden -Wait -PassThru
    Assert-True ($proc.ExitCode -eq 0 -and (Test-Path -LiteralPath (Join-Path $spaceInstallDir 'NSCloudDrive.exe') -PathType Leaf)) 'Quoted Start-Process applies update cleanly when paths contain spaces'
    Assert-True ((Get-Content -LiteralPath (Join-Path $spaceInstallDir 'version.txt') -Raw).Trim() -eq '2.2.0') 'Updated file content matches staged archive'

    # 8. Structural checks on UI, daemon, and 7-bit ASCII rule
    $uiPath = Join-Path $repoRoot 'src\NSCloudDrive.ps1'
    $uiContent = Get-Content -LiteralPath $uiPath -Raw
    Assert-True ($uiContent -match 'optAutoUpdateChk' -and $uiContent -match 'updateBanner' -and $uiContent -match 'starBarActionBtn') 'UI contains update banner, auto-update setting, and subtle Star on GitHub controls'
    $bytes = [System.IO.File]::ReadAllBytes($uiPath)
    $nonAscii = @($bytes | Where-Object { $_ -gt 127 }).Count
    Assert-True ($nonAscii -eq 0) 'src/NSCloudDrive.ps1 remains 100% 7-bit ASCII'

    $progContent = Get-Content -LiteralPath (Join-Path $repoRoot 'src\launcher\Program.cs') -Raw
    Assert-True ($progContent -match 'class UpdateCheckerClient' -and $progContent -match 'Star on GitHub') 'Program.cs contains UpdateCheckerClient and tray Star menu item'

    Write-Output "  [PASS] Update checker suite passed ($passed assertions)."
} finally {
    $env:NSCD_NO_UPDATE_CHECK = $origEnvDisable
    Reset-SettingsDirectoryOverride
    if (Test-Path -LiteralPath $tmpRoot) {
        Remove-Item -LiteralPath $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}
