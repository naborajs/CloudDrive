Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot '..\src\services\SettingsManager.ps1')

Write-Output 'Testing SettingsManager...'

# Sandbox LOCALAPPDATA to isolate settings testing
$origGlobalLocalAppData = $env:LOCALAPPDATA
$globalSandboxDir = Join-Path $env:TEMP "settings_test_sandbox_$([Guid]::NewGuid().ToString('N'))"
New-Item -ItemType Directory -Path $globalSandboxDir | Out-Null
$env:LOCALAPPDATA = $globalSandboxDir

try {
    # 1. Test defaults when no settings.json exists
    $settings = Get-NSCloudDriveSettings
    if (-not $settings.AutoStartWithWindows) { throw 'Expected AutoStartWithWindows to default to true' }
    if (-not $settings.AutoMountDrives) { throw 'Expected AutoMountDrives to default to true' }
    if (-not $settings.MinimizeToTrayOnClose) { throw 'Expected MinimizeToTrayOnClose to default to true' }
    if ($settings.StartMinimized -ne $false) { throw 'Expected StartMinimized to default to false' }
    if ($settings.OpenExplorerOnMount -ne $true) { throw 'Expected OpenExplorerOnMount to default to true' }
    if ($settings.Theme -ne 'Light') { throw "Expected Theme to default to Light, got $($settings.Theme)" }
    $expectedDefaultCache = if ([Environment]::OSVersion.Platform -eq [System.PlatformID]::Unix) {
        $homeDir = if ($env:HOME) { $env:HOME } else { [Environment]::GetFolderPath([Environment+SpecialFolder]::UserProfile) }
        Join-Path $homeDir 'CloudCache'
    } else { 'D:\CloudCache' }
    if ($settings.CacheDirectory -ne $expectedDefaultCache) { throw "Expected CacheDirectory to default to $expectedDefaultCache, got $($settings.CacheDirectory)" }
    if ($settings.PostTransferCachePolicy -ne 'RemoveAfterVerifiedUpload' -or $settings.PostTransferCachePolicyVersion -ne 1) { throw 'Expected verified-upload cache cleanup as the versioned default policy' }
    if ($settings.ProviderDriveLetters.gdrive -ne 'G') { throw "Expected gdrive to default to G, got $($settings.ProviderDriveLetters.gdrive)" }
    if ($settings.ProviderDriveLetters.terabox -ne 'T') { throw "Expected terabox to default to T, got $($settings.ProviderDriveLetters.terabox)" }
    Write-Output '  [PASS] Default settings verified'

    # 2. Test saving and reloading custom settings
    $custom = [ordered]@{
        AutoStartWithWindows = $false
        AutoMountDrives = $false
        MinimizeToTrayOnClose = $false
        StartMinimized = $true
        OpenExplorerOnMount = $false
        Theme = 'Dark'
        CacheDirectory = 'D:\CloudCache\Custom'
        ProviderDriveLetters = [ordered]@{
            gdrive = 'S'
            terabox = 'X'
        }
    }
    Set-NSCloudDriveSettings $custom

    $reloaded = Get-NSCloudDriveSettings
    if ($reloaded.AutoStartWithWindows -ne $false) { throw 'Expected AutoStartWithWindows to be false' }
    if ($reloaded.AutoMountDrives -ne $false) { throw 'Expected AutoMountDrives to be false' }
    if ($reloaded.StartMinimized -ne $true) { throw 'Expected StartMinimized to be true' }
    if ($reloaded.OpenExplorerOnMount -ne $false) { throw 'Expected OpenExplorerOnMount to be false' }
    if ($reloaded.Theme -ne 'Dark') { throw 'Expected Theme to be Dark' }
    if ($reloaded.CacheDirectory -ne 'D:\CloudCache\Custom') { throw 'Expected CacheDirectory to match custom value' }
    if ($reloaded.ProviderDriveLetters.gdrive -ne 'S') { throw 'Expected gdrive to be S' }
    if ($reloaded.ProviderDriveLetters.terabox -ne 'X') { throw 'Expected terabox to be X' }
    Write-Output '  [PASS] Custom settings persistence verified'

    $settingsPath = Get-NSCloudDriveSettingsPath
    $originalSettingsJson = [System.IO.File]::ReadAllText($settingsPath)
    $legacyCacheSettings = '{"PostTransferCachePolicy":"KeepCache"}'
    [System.IO.File]::WriteAllText($settingsPath, $legacyCacheSettings, [System.Text.UTF8Encoding]::new($false))
    $legacyKeepSettings = Get-NSCloudDriveSettings
    if ($legacyKeepSettings.PostTransferCachePolicy -ne 'KeepCache') {
        throw 'An unversioned KeepCache preference was changed despite being indistinguishable from an older default'
    }
    $legacyKeepSettingsHash = @{}
    foreach ($key in $legacyKeepSettings.Keys) { $legacyKeepSettingsHash[$key] = $legacyKeepSettings[$key] }
    Set-NSCloudDriveSettings $legacyKeepSettingsHash
    $versionedKeepSettings = $legacyKeepSettingsHash
    $versionedKeepSettings.PostTransferCachePolicy = 'KeepCache'
    $versionedKeepSettings.PostTransferCachePolicyVersion = 1
    Set-NSCloudDriveSettings $versionedKeepSettings
    if ((Get-NSCloudDriveSettings).PostTransferCachePolicy -ne 'KeepCache') {
        throw 'An explicit versioned KeepCache preference was not preserved'
    }
    [System.IO.File]::WriteAllText($settingsPath, $originalSettingsJson, [System.Text.UTF8Encoding]::new($false))

    $validSettingsJson = [System.IO.File]::ReadAllText($settingsPath)
    $malformedSettingsJson = '{"Accounts": ['
    try {
        [System.IO.File]::WriteAllText($settingsPath, $malformedSettingsJson, [System.Text.UTF8Encoding]::new($false))
        $loadFailedExplicitly = $false
        try {
            [void](Get-NSCloudDriveSettings)
        } catch {
            $loadFailedExplicitly = $_.Exception.Message -match 'original file was preserved'
        }
        if (-not $loadFailedExplicitly) { throw 'Malformed settings should fail explicitly instead of returning defaults' }
        if ([System.IO.File]::ReadAllText($settingsPath) -ne $malformedSettingsJson) {
            throw 'Malformed settings were changed while reporting the load failure'
        }
    } finally {
        [System.IO.File]::WriteAllText($settingsPath, $validSettingsJson, [System.Text.UTF8Encoding]::new($false))
    }
    $writeArtifacts = @(Get-ChildItem -LiteralPath (Split-Path -Parent $settingsPath) -File |
        Where-Object { $_.Name -like 'settings.json.*.tmp' -or $_.Name -like 'settings.json.*.bak' })
    if ($writeArtifacts.Count -ne 0) { throw 'Atomic settings persistence left temporary or backup files behind' }
    Write-Output '  [PASS] Malformed settings are preserved and writes leave no temporary artifacts'

    # 3. Test Get-PreferredDriveLetter and Set-PreferredDriveLetter
    $gdriveLetter = Get-PreferredDriveLetter 'gdrive'
    if ($gdriveLetter -ne 'S') { throw "Expected S, got $gdriveLetter" }

    Set-PreferredDriveLetter 'gdrive' 'Z:'
    $updatedLetter = Get-PreferredDriveLetter 'gdrive'
    if ($updatedLetter -ne 'Z') { throw "Expected Z, got $updatedLetter" }

    # Test invalid letter throws
    $threwInvalid = $false
    try {
        Set-PreferredDriveLetter 'gdrive' 'ZZ'
    } catch {
        $threwInvalid = $true
    }
    if (-not $threwInvalid) { throw 'Expected invalid drive letter to throw' }
    Write-Output '  [PASS] Preferred drive letter get/set and validation verified'

    # 4. Test Windows Startup registry configuration only on Windows.
    if ([Environment]::OSVersion.Platform -ne [System.PlatformID]::Unix) {
        $wasEnabled = Test-WindowsStartupEnabled
        try {
            Set-WindowsStartupEnabled -Enable $true -ScriptPath 'C:\Test\NSCloudDrive.ps1'
            if (-not (Test-WindowsStartupEnabled)) {
                throw 'Expected Test-WindowsStartupEnabled to return true after enabling'
            }
            $runKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
            $val = (Get-ItemProperty -LiteralPath $runKey -Name 'NSCloudDrive').NSCloudDrive
            if ($val -notmatch 'NSCloudDrive\.ps1' -or $val -notmatch '-Minimized') {
                throw "Startup command string malformed: $val"
            }

            Set-WindowsStartupEnabled -Enable $false
            if (Test-WindowsStartupEnabled) {
                throw 'Expected Test-WindowsStartupEnabled to return false after disabling'
            }
            Write-Output '  [PASS] Windows Startup registration and cleanup verified'
        } finally {
            if ($wasEnabled) {
                Set-WindowsStartupEnabled -Enable $true
            } else {
                Set-WindowsStartupEnabled -Enable $false
            }
        }
    }

    # 5. Test Multi-Account Registry operations
    $accs = @(Get-CloudAccounts)
    if ($accs.Count -ne 0) { throw 'Expected initial accounts list to be empty in sandbox' }

    $personal = @{
        Id = 'gdrive_personal'
        ProviderId = 'gdrive'
        DisplayName = 'Personal Google Drive'
        AccountEmail = 'alice@gmail.com'
        DriveLetter = 'G'
        AutoMount = $true
    }
    [void](Add-CloudAccount $personal)

    $uiSnapshot = Get-NSCloudDriveSettings
    $uiPrevious = @{}
    foreach ($key in $uiSnapshot.Keys) {
        $uiPrevious[$key] = ConvertTo-Json -InputObject $uiSnapshot[$key] -Depth 8 -Compress
    }

    $work = @{
        Id = 'gdrive_work'
        ProviderId = 'gdrive'
        DisplayName = 'Work Google Drive'
        AccountEmail = 'alice@corp.com'
        DriveLetter = 'H'
        AutoMount = $true
    }
    [void](Add-CloudAccount $work)

    $currentAccs = @(Get-CloudAccounts)
    if ($currentAccs.Count -ne 2) { throw "Expected 2 accounts, found $($currentAccs.Count)" }

    $foundWork = Get-CloudAccount 'gdrive_work'
    if (-not $foundWork -or $foundWork.AccountEmail -ne 'alice@corp.com') {
        throw 'Failed to retrieve specific account by Id'
    }

    $allocated = Get-AllocatedDriveLetters
    if ($allocated -notcontains 'G' -or $allocated -notcontains 'H') {
        throw 'Expected allocated drive letters to contain G and H'
    }

    $nextLetter = Get-NextAvailableDriveLetter -Preferred 'G'
    if ($nextLetter -eq 'G' -or $nextLetter -eq 'H') {
        throw "Next available drive letter should not be G or H (got $nextLetter)"
    }

    $removed = Remove-CloudAccount 'gdrive_personal'
    if (-not $removed) { throw 'Expected Remove-CloudAccount to return true for existing account' }
    Set-CloudAccountMountRequested -AccountId 'gdrive_work' -Requested:$false
    $uiSnapshot.Theme = 'PureWhite'
    Set-NSCloudDriveUiSettings $uiSnapshot $uiPrevious
    $fresh = Get-NSCloudDriveSettings
    if ($fresh.Theme -ne 'PureWhite') { throw 'The changed preference was not persisted' }
    $survivor = Get-CloudAccount 'gdrive_work'
    if (-not $survivor -or $survivor.MountRequested -or -not $survivor.AutoMount) {
        throw 'A stale preference save erased the newer account or its independent disconnect intent'
    }
    Set-CloudAccountMountRequested -AccountId 'gdrive_work' -Requested:$true
    if (-not (Get-CloudAccount 'gdrive_work').MountRequested) { throw 'Connect intent was not persisted' }
    Write-Output '  [PASS] Stale preference saves preserve account changes and restart intent'
    $remaining = @(Get-CloudAccounts)
    if ($remaining.Count -ne 1 -or $remaining[0].Id -ne 'gdrive_work') {
        throw 'Expected exactly 1 remaining account (gdrive_work)'
    }
    Write-Output '  [PASS] Multi-account registry CRUD, allocation, and collision prevention verified'

} finally {
    $env:LOCALAPPDATA = $origGlobalLocalAppData
    Remove-Item -LiteralPath $globalSandboxDir -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Output 'All SettingsManager tests passed.'
