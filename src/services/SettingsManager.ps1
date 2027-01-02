Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:SettingsDirectoryOverride = $null
$script:AccountListCache = $null
$script:AccountListCacheAt = [DateTime]::MinValue
$script:AccountListCacheTtlSec = 5

function Set-SettingsDirectoryOverride([string]$Path) {
    $script:SettingsDirectoryOverride = $Path
}

function Reset-SettingsDirectoryOverride {
    $script:SettingsDirectoryOverride = $null
}

function Get-NSCloudDriveSettingsDirectory {
    $override = Get-Variable -Name 'SettingsDirectoryOverride' -Scope Script -ValueOnly -ErrorAction SilentlyContinue
    if ($override) {
        return $override
    }
    if (Get-Command 'Get-NSCloudDriveConfigRoot' -ErrorAction SilentlyContinue) {
        return (Get-NSCloudDriveConfigRoot)
    }
    if ($env:LOCALAPPDATA) {
        return (Join-Path $env:LOCALAPPDATA 'NSCloudDrive\config')
    }
    $homeDir = if ($env:HOME) { $env:HOME } else { [System.Environment]::GetFolderPath([System.Environment+SpecialFolder]::UserProfile) }
    return (Join-Path (Join-Path $homeDir '.config') 'nsclouddrive')
}

function Get-NSCloudDriveSettingsPath {
    return (Join-Path (Get-NSCloudDriveSettingsDirectory) 'settings.json')
}

if (-not (Get-Command 'Resolve-RegistryThemeId' -ErrorAction SilentlyContinue)) {
    $script:ThemeRegistryScript = Join-Path (Join-Path (Split-Path -Parent $PSScriptRoot) 'themes') 'ThemeRegistry.ps1'
    if (Test-Path -LiteralPath $script:ThemeRegistryScript -PathType Leaf) {
        . $script:ThemeRegistryScript
    }
}

function Resolve-AppTheme([string]$ThemeName) {
    if (Get-Command 'Resolve-RegistryThemeId' -ErrorAction SilentlyContinue) {
        return (Resolve-RegistryThemeId -ThemeName $ThemeName)
    }
    if ([string]::IsNullOrWhiteSpace($ThemeName)) { return 'PureBlack' }
    $t = $ThemeName.Trim()
    if ($t -match '(?i)^pureblack$|^dark$') { return 'PureBlack' }
    if ($t -match '(?i)^translucent$|^acrylic$|^glass$') { return 'Translucent' }
    if ($t -match '(?i)^purewhite$|^light$|^white$') { return 'PureWhite' }
    if ($t -match '(?i)^graphitemonolight$|^graphite-mono-light$') { return 'GraphiteMonoLight' }
    if ($t -match '(?i)^graphitemonodark$|^graphite-mono-dark$|^graphite-mono$') { return 'GraphiteMonoDark' }
    if ($t -match '(?i)^signalemberlight$|^signal-ember-light$') { return 'SignalEmberLight' }
    if ($t -match '(?i)^signalemberdark$|^signal-ember-dark$|^signal-ember$') { return 'SignalEmberDark' }
    if ($t -match '(?i)^system$') { return 'GraphiteMonoDark' }
    return 'PureBlack'
}

function Resolve-ProviderMountPoint([string]$ProviderId = 'gdrive', [string]$AccountId = '', [string]$DriveLetter = '') {
    $linuxVar = Get-Variable -Name 'IsLinux' -ValueOnly -ErrorAction SilentlyContinue
    $onLinux = if ($null -ne $linuxVar) { [bool]$linuxVar } elseif ([System.Environment]::OSVersion.Platform -eq [System.PlatformID]::Unix) { $true } else { $false }

    if ($onLinux) {
        $homeDir = if ($env:HOME) { $env:HOME } else { [System.Environment]::GetFolderPath([System.Environment+SpecialFolder]::UserProfile) }
        $mountBase = Join-Path $homeDir 'CloudDrives'
        $folderName = if ($AccountId) {
            ($AccountId -replace '[^a-zA-Z0-9_\-]', '_')
        } else {
            $ProviderId
        }
        return (Join-Path $mountBase $folderName)
    }

    $letter = if ($DriveLetter) { $DriveLetter.ToUpperInvariant().TrimEnd(':').TrimEnd('\') } else { 'G' }
    return "$letter`:\"
}

function Get-DefaultSettings {
    $linuxVar = Get-Variable -Name 'IsLinux' -ValueOnly -ErrorAction SilentlyContinue
    $onLinux = if ($null -ne $linuxVar) { [bool]$linuxVar } elseif ([System.Environment]::OSVersion.Platform -eq [System.PlatformID]::Unix) { $true } else { $false }

    $defaultCache = if ($onLinux) {
        $homeDir = if ($env:HOME) { $env:HOME } else { [System.Environment]::GetFolderPath([System.Environment+SpecialFolder]::UserProfile) }
        Join-Path $homeDir 'CloudCache'
    } else {
        'D:\CloudCache'
    }

    return [ordered]@{
        AutoStartWithWindows = $true
        AutoMountDrives = $true
        MinimizeToTrayOnClose = $true
        StartMinimized = $false
        OpenExplorerOnMount = $true
        Theme = 'Light' # Legacy default; resolves via shared src/themes/registry.json (PureWhite, PureBlack, Translucent, GraphiteMonoLight/Dark, SignalEmberLight/Dark, System)
        CacheDirectory = $defaultCache
        CacheMaxGigabytes = 20
        DiagnosticLogging = 'Normal'
        HealthCheckIntervalSec = 4
        ProviderDriveLetters = [ordered]@{
            gdrive = 'G'
            terabox = 'T'
            vps = 'V'
            proton = 'P'
            mega = 'M'
            s3 = 'S'
        }
        EnableNotifications = $true
        NotifyOnUploadStart = $true
        NotifyOnUploadComplete = $true
        NotifyOnBackgroundSync = $true
        GroupFolderUploads = $true
        NotifyOnlyFullFolder = $true
        MinNotificationFileSizeBytes = 5242880 # 5 MB default threshold
        NotificationSnoozeUntilUtc = ''
        Accounts = @()

        # Bandwidth & Network Management
        BandwidthPolicy = 'Unlimited' # 'Unlimited', 'Limited', 'MinimalBackground', 'Adaptive', 'Custom'
        BandwidthLimitPreset = '5 MB/s' # '256 KB/s', '512 KB/s', '1 MB/s', '2 MB/s', '5 MB/s', '10 MB/s', 'Custom'
        CustomUploadLimitValue = 5
        CustomUploadLimitUnit = 'MB/s' # 'MB/s', 'KB/s'
        AdaptiveSensitivity = 'Balanced' # 'Conservative', 'Balanced', 'Aggressive'
        DetectGamingTraffic = $false
        ContinueUploadingWhileMinimized = $true
        RespectLimitsInTray = $true
        KeepTransfersAliveInTray = $true

        # Post-Transfer Cache Cleanup
        PostTransferCachePolicy = 'RemoveAfterVerifiedUpload' # 'KeepCache', 'RemoveAfterVerifiedUpload', 'CustomRetention'
        PostTransferRetentionMinutes = 60
        PostTransferCachePolicyVersion = 1

        # Privacy & Anonymous Usage Telemetry (opt-out)
        AnonymousTelemetry = $true
        TelemetryIncludeAppStats = $false
        SendCrashDiagnostics = $false

        # Local Weekly Greeting & Opt-In Leaderboard (Phase 1 local-only; sharing OFF by default)
        ShowWeeklyGreetingCard = $true
        ShareLeaderboardStats = $false
        LeaderboardDisplayName = ''

        # Updates & Community
        AutoCheckUpdates = $true
        UpdateCheckIntervalHours = 4
        ShowUpdateDetailsByDefault = $true
        UpdateChannel = 'stable'
        DismissedStarPrompt = $false
        DismissedSetupChecklist = $false
        SetupChecklistCelebrated = $false

        # Mobile Companion & QR Pairing (off by default, LAN-only unless tunnel configured)
        CompanionEnabled = $false
        CompanionPort = 0
        CompanionAllowedFolders = @()
        CompanionTunnelUrl = ''
        CompanionPcName = ''
        CompanionFullAccess = $false

        # UI Presentation Order
        CardDisplayOrder = @()
    }
}

function ConvertTo-AccountCacheMaxGigabytes([object]$Value) {
    $parsed = 0
    if ([int]::TryParse([string]$Value, [ref]$parsed) -and $parsed -ge 1 -and $parsed -le 1024) {
        return $parsed
    }
    return 0
}

function Get-NSCloudDriveSettings {
    $settingsPath = Get-NSCloudDriveSettingsPath
    if (-not (Test-Path -LiteralPath $settingsPath -PathType Leaf)) {
        return (Get-DefaultSettings)
    }

    try {
        $raw = Get-Content -LiteralPath $settingsPath -Raw -ErrorAction Stop
        $json = $raw | ConvertFrom-Json
        $defaults = Get-DefaultSettings

        # Older settings exposed KeepCache as a selectable policy, so an
        # unversioned value may be an explicit user preference. Preserve it;
        # new settings use the verified-upload default above.
        $persistedCachePolicy = if ($json.PSObject.Properties['PostTransferCachePolicy'] -and -not [string]::IsNullOrEmpty($json.PostTransferCachePolicy)) { [string]$json.PostTransferCachePolicy } else { [string]$defaults.PostTransferCachePolicy }

        $accountsList = @()
        if ($json.PSObject.Properties['Accounts'] -and $json.Accounts) {
            foreach ($acc in $json.Accounts) {
                if ($acc -and $acc.PSObject.Properties['Id']) {
                    $accountsList += [ordered]@{
                        Id = [string]$acc.Id
                        ProviderId = [string]$acc.ProviderId
                        DisplayName = if ($acc.PSObject.Properties['DisplayName'] -and $acc.DisplayName) { [string]$acc.DisplayName } else { [string]$acc.Id }
                        AccountEmail = if ($acc.PSObject.Properties['AccountEmail'] -and $acc.AccountEmail) { [string]$acc.AccountEmail } else { '' }
                        DriveLetter = if ($acc.PSObject.Properties['DriveLetter'] -and $acc.DriveLetter) { [string]$acc.DriveLetter } else { '' }
                        MountRequested = if ($acc.PSObject.Properties['MountRequested'] -and $null -ne $acc.MountRequested) { [bool]$acc.MountRequested } else { $true }
                        AutoMount = if ($acc.PSObject.Properties['AutoMount'] -and $null -ne $acc.AutoMount) { [bool]$acc.AutoMount } else { $true }
                        OpenExplorerOnMount = if ($acc.PSObject.Properties['OpenExplorerOnMount'] -and $null -ne $acc.OpenExplorerOnMount) { [bool]$acc.OpenExplorerOnMount } else { $true }
                        ReadOnly = if ($acc.PSObject.Properties['ReadOnly'] -and $null -ne $acc.ReadOnly) { [bool]$acc.ReadOnly } else { $false }
                        CacheDirectory = if ($acc.PSObject.Properties['CacheDirectory'] -and $acc.CacheDirectory) { [string]$acc.CacheDirectory } else { '' }
                        CacheMaxGigabytes = if ($acc.PSObject.Properties['CacheMaxGigabytes']) { ConvertTo-AccountCacheMaxGigabytes $acc.CacheMaxGigabytes } else { 0 }
                        CustomIcon = if ($acc.PSObject.Properties['CustomIcon'] -and $acc.CustomIcon) { [string]$acc.CustomIcon } else { $null }
                        Created = if ($acc.PSObject.Properties['Created'] -and $acc.Created) { [string]$acc.Created } else { [DateTime]::UtcNow.ToString('o') }
                    }
                }
            }
        }

        $settings = [ordered]@{
            AutoStartWithWindows = if ($json.PSObject.Properties['AutoStartWithWindows'] -and $null -ne $json.AutoStartWithWindows) { [bool]$json.AutoStartWithWindows } else { $defaults.AutoStartWithWindows }
            AutoMountDrives = if ($json.PSObject.Properties['AutoMountDrives'] -and $null -ne $json.AutoMountDrives) { [bool]$json.AutoMountDrives } else { $defaults.AutoMountDrives }
            MinimizeToTrayOnClose = if ($json.PSObject.Properties['MinimizeToTrayOnClose'] -and $null -ne $json.MinimizeToTrayOnClose) { [bool]$json.MinimizeToTrayOnClose } else { $defaults.MinimizeToTrayOnClose }
            StartMinimized = if ($json.PSObject.Properties['StartMinimized'] -and $null -ne $json.StartMinimized) { [bool]$json.StartMinimized } else { $defaults.StartMinimized }
            OpenExplorerOnMount = if ($json.PSObject.Properties['OpenExplorerOnMount'] -and $null -ne $json.OpenExplorerOnMount) { [bool]$json.OpenExplorerOnMount } else { $defaults.OpenExplorerOnMount }
            Theme = if ($json.PSObject.Properties['Theme'] -and -not [string]::IsNullOrEmpty($json.Theme)) { [string]$json.Theme } else { $defaults.Theme }
            CacheDirectory = if ($json.PSObject.Properties['CacheDirectory'] -and -not [string]::IsNullOrEmpty($json.CacheDirectory)) { [string]$json.CacheDirectory } else { $defaults.CacheDirectory }
            CacheMaxGigabytes = if ($json.PSObject.Properties['CacheMaxGigabytes'] -and $null -ne $json.CacheMaxGigabytes) { [int]$json.CacheMaxGigabytes } else { $defaults.CacheMaxGigabytes }
            DiagnosticLogging = if ($json.PSObject.Properties['DiagnosticLogging'] -and -not [string]::IsNullOrEmpty($json.DiagnosticLogging)) { [string]$json.DiagnosticLogging } else { $defaults.DiagnosticLogging }
            HealthCheckIntervalSec = if ($json.PSObject.Properties['HealthCheckIntervalSec'] -and $null -ne $json.HealthCheckIntervalSec) { [int]$json.HealthCheckIntervalSec } else { $defaults.HealthCheckIntervalSec }
            ProviderDriveLetters = $(
                $pdl = [ordered]@{}
                foreach ($pk in $defaults.ProviderDriveLetters.Keys) {
                    $val = $null
                    if ($json.PSObject.Properties['ProviderDriveLetters'] -and $json.ProviderDriveLetters -and $json.ProviderDriveLetters.PSObject.Properties[$pk]) {
                        $val = [string]$json.ProviderDriveLetters.PSObject.Properties[$pk].Value
                    }
                    $pdl[$pk] = if (-not [string]::IsNullOrWhiteSpace($val)) { $val } else { [string]$defaults.ProviderDriveLetters[$pk] }
                }
                $pdl
            )
            EnableNotifications = if ($json.PSObject.Properties['EnableNotifications'] -and $null -ne $json.EnableNotifications) { [bool]$json.EnableNotifications } else { $defaults.EnableNotifications }
            NotifyOnUploadStart = if ($json.PSObject.Properties['NotifyOnUploadStart'] -and $null -ne $json.NotifyOnUploadStart) { [bool]$json.NotifyOnUploadStart } else { $defaults.NotifyOnUploadStart }
            NotifyOnUploadComplete = if ($json.PSObject.Properties['NotifyOnUploadComplete'] -and $null -ne $json.NotifyOnUploadComplete) { [bool]$json.NotifyOnUploadComplete } else { $defaults.NotifyOnUploadComplete }
            NotifyOnBackgroundSync = if ($json.PSObject.Properties['NotifyOnBackgroundSync'] -and $null -ne $json.NotifyOnBackgroundSync) { [bool]$json.NotifyOnBackgroundSync } else { $defaults.NotifyOnBackgroundSync }
            GroupFolderUploads = if ($json.PSObject.Properties['GroupFolderUploads'] -and $null -ne $json.GroupFolderUploads) { [bool]$json.GroupFolderUploads } else { $defaults.GroupFolderUploads }
            NotifyOnlyFullFolder = if ($json.PSObject.Properties['NotifyOnlyFullFolder'] -and $null -ne $json.NotifyOnlyFullFolder) { [bool]$json.NotifyOnlyFullFolder } else { $defaults.NotifyOnlyFullFolder }
            MinNotificationFileSizeBytes = if ($json.PSObject.Properties['MinNotificationFileSizeBytes'] -and $null -ne $json.MinNotificationFileSizeBytes) { [int64]$json.MinNotificationFileSizeBytes } else { $defaults.MinNotificationFileSizeBytes }
            NotificationSnoozeUntilUtc = if ($json.PSObject.Properties['NotificationSnoozeUntilUtc'] -and -not [string]::IsNullOrEmpty($json.NotificationSnoozeUntilUtc)) { [string]$json.NotificationSnoozeUntilUtc } else { $defaults.NotificationSnoozeUntilUtc }
            Accounts = $accountsList

            # Bandwidth & Network Management
            BandwidthPolicy = if ($json.PSObject.Properties['BandwidthPolicy'] -and -not [string]::IsNullOrEmpty($json.BandwidthPolicy)) { [string]$json.BandwidthPolicy } else { $defaults.BandwidthPolicy }
            BandwidthLimitPreset = if ($json.PSObject.Properties['BandwidthLimitPreset'] -and -not [string]::IsNullOrEmpty($json.BandwidthLimitPreset)) { [string]$json.BandwidthLimitPreset } else { $defaults.BandwidthLimitPreset }
            CustomUploadLimitValue = if ($json.PSObject.Properties['CustomUploadLimitValue'] -and $null -ne $json.CustomUploadLimitValue) { [int]$json.CustomUploadLimitValue } else { $defaults.CustomUploadLimitValue }
            CustomUploadLimitUnit = if ($json.PSObject.Properties['CustomUploadLimitUnit'] -and -not [string]::IsNullOrEmpty($json.CustomUploadLimitUnit)) { [string]$json.CustomUploadLimitUnit } else { $defaults.CustomUploadLimitUnit }
            AdaptiveSensitivity = if ($json.PSObject.Properties['AdaptiveSensitivity'] -and -not [string]::IsNullOrEmpty($json.AdaptiveSensitivity)) { [string]$json.AdaptiveSensitivity } else { $defaults.AdaptiveSensitivity }
            DetectGamingTraffic = if ($json.PSObject.Properties['DetectGamingTraffic'] -and $null -ne $json.DetectGamingTraffic) { [bool]$json.DetectGamingTraffic } else { $defaults.DetectGamingTraffic }
            ContinueUploadingWhileMinimized = if ($json.PSObject.Properties['ContinueUploadingWhileMinimized'] -and $null -ne $json.ContinueUploadingWhileMinimized) { [bool]$json.ContinueUploadingWhileMinimized } else { $defaults.ContinueUploadingWhileMinimized }
            RespectLimitsInTray = if ($json.PSObject.Properties['RespectLimitsInTray'] -and $null -ne $json.RespectLimitsInTray) { [bool]$json.RespectLimitsInTray } else { $defaults.RespectLimitsInTray }
            KeepTransfersAliveInTray = if ($json.PSObject.Properties['KeepTransfersAliveInTray'] -and $null -ne $json.KeepTransfersAliveInTray) { [bool]$json.KeepTransfersAliveInTray } else { $defaults.KeepTransfersAliveInTray }

            # Post-Transfer Cache Cleanup
            PostTransferCachePolicy = $persistedCachePolicy
            PostTransferRetentionMinutes = if ($json.PSObject.Properties['PostTransferRetentionMinutes'] -and $null -ne $json.PostTransferRetentionMinutes) { [int]$json.PostTransferRetentionMinutes } else { $defaults.PostTransferRetentionMinutes }
            PostTransferCachePolicyVersion = 1

            # Privacy & Anonymous Usage Telemetry (opt-out)
            AnonymousTelemetry = if ($json.PSObject.Properties['AnonymousTelemetry'] -and $null -ne $json.AnonymousTelemetry) { [bool]$json.AnonymousTelemetry } else { $defaults.AnonymousTelemetry }
            TelemetryIncludeAppStats = if ($json.PSObject.Properties['TelemetryIncludeAppStats'] -and $null -ne $json.TelemetryIncludeAppStats) { [bool]$json.TelemetryIncludeAppStats } else { $defaults.TelemetryIncludeAppStats }
            SendCrashDiagnostics = if ($json.PSObject.Properties['SendCrashDiagnostics'] -and $null -ne $json.SendCrashDiagnostics) { [bool]$json.SendCrashDiagnostics } else { $defaults.SendCrashDiagnostics }

            # Local Weekly Greeting & Opt-In Leaderboard (Phase 1 local-only; sharing OFF by default)
            ShowWeeklyGreetingCard = if ($json.PSObject.Properties['ShowWeeklyGreetingCard'] -and $null -ne $json.ShowWeeklyGreetingCard) { [bool]$json.ShowWeeklyGreetingCard } else { $defaults.ShowWeeklyGreetingCard }
            ShareLeaderboardStats = if ($json.PSObject.Properties['ShareLeaderboardStats'] -and $null -ne $json.ShareLeaderboardStats) { [bool]$json.ShareLeaderboardStats } else { $defaults.ShareLeaderboardStats }
            LeaderboardDisplayName = if ($json.PSObject.Properties['LeaderboardDisplayName'] -and $null -ne $json.LeaderboardDisplayName) { ([string]$json.LeaderboardDisplayName).Trim() } else { $defaults.LeaderboardDisplayName }

            # Updates & Community
            AutoCheckUpdates = if ($json.PSObject.Properties['AutoCheckUpdates'] -and $null -ne $json.AutoCheckUpdates) { [bool]$json.AutoCheckUpdates } else { $defaults.AutoCheckUpdates }
            UpdateCheckIntervalHours = if ($json.PSObject.Properties['UpdateCheckIntervalHours'] -and $null -ne $json.UpdateCheckIntervalHours -and (@(4, 12, 24, 168) -contains [int]$json.UpdateCheckIntervalHours)) { [int]$json.UpdateCheckIntervalHours } else { $defaults.UpdateCheckIntervalHours }
            ShowUpdateDetailsByDefault = if ($json.PSObject.Properties['ShowUpdateDetailsByDefault'] -and $null -ne $json.ShowUpdateDetailsByDefault) { [bool]$json.ShowUpdateDetailsByDefault } else { $defaults.ShowUpdateDetailsByDefault }
            UpdateChannel = if ($json.PSObject.Properties['UpdateChannel'] -and [string]$json.UpdateChannel -in @('stable', 'prerelease')) { [string]$json.UpdateChannel } else { $defaults.UpdateChannel }
            DismissedStarPrompt = if ($json.PSObject.Properties['DismissedStarPrompt'] -and $null -ne $json.DismissedStarPrompt) { [bool]$json.DismissedStarPrompt } else { $defaults.DismissedStarPrompt }
            DismissedSetupChecklist = if ($json.PSObject.Properties['DismissedSetupChecklist'] -and $null -ne $json.DismissedSetupChecklist) { [bool]$json.DismissedSetupChecklist } else { $defaults.DismissedSetupChecklist }
            SetupChecklistCelebrated = if ($json.PSObject.Properties['SetupChecklistCelebrated'] -and $null -ne $json.SetupChecklistCelebrated) { [bool]$json.SetupChecklistCelebrated } else { $defaults.SetupChecklistCelebrated }

            # Mobile Companion & QR Pairing
            CompanionEnabled = if ($json.PSObject.Properties['CompanionEnabled'] -and $null -ne $json.CompanionEnabled) { [bool]$json.CompanionEnabled } else { $defaults.CompanionEnabled }
            CompanionPort = if ($json.PSObject.Properties['CompanionPort'] -and $null -ne $json.CompanionPort -and [int]$json.CompanionPort -ge 0 -and [int]$json.CompanionPort -le 65535) { [int]$json.CompanionPort } else { $defaults.CompanionPort }
            CompanionAllowedFolders = if ($json.PSObject.Properties['CompanionAllowedFolders'] -and $json.CompanionAllowedFolders) { @($json.CompanionAllowedFolders | ForEach-Object { [string]$_ }) } else { @() }
            CompanionTunnelUrl = if ($json.PSObject.Properties['CompanionTunnelUrl'] -and -not [string]::IsNullOrEmpty($json.CompanionTunnelUrl) -and ([string]$json.CompanionTunnelUrl -match '^https?://')) { ([string]$json.CompanionTunnelUrl).Trim() } else { $defaults.CompanionTunnelUrl }
            CompanionPcName = if ($json.PSObject.Properties['CompanionPcName'] -and -not [string]::IsNullOrWhiteSpace([string]$json.CompanionPcName)) { ([string]$json.CompanionPcName).Trim() } else { $defaults.CompanionPcName }
            CompanionFullAccess = if ($json.PSObject.Properties['CompanionFullAccess'] -and $null -ne $json.CompanionFullAccess) { [bool]$json.CompanionFullAccess } else { $defaults.CompanionFullAccess }

            # UI Presentation Order
            CardDisplayOrder = if ($json.PSObject.Properties['CardDisplayOrder'] -and $json.CardDisplayOrder) { @($json.CardDisplayOrder | ForEach-Object { [string]$_ }) } else { @() }
        }
        return $settings
    } catch {
        throw "Unable to load saved settings from '$settingsPath'. The original file was preserved: $($_.Exception.Message)"
    }
}

function Set-NSCloudDriveSettings([hashtable]$Settings) {
    if (-not $Settings) { throw 'Settings hashtable cannot be null.' }

    $settingsDir = Get-NSCloudDriveSettingsDirectory
    if (-not (Test-Path -LiteralPath $settingsDir)) {
        New-Item -ItemType Directory -Path $settingsDir -Force | Out-Null
    }

    $settingsPath = Get-NSCloudDriveSettingsPath
    $json = $Settings | ConvertTo-Json -Depth 4
    $tempSuffix = [Guid]::NewGuid().ToString('N')
    $tempPath = "$settingsPath.$tempSuffix.tmp"
    $backupPath = "$settingsPath.$tempSuffix.bak"
    try {
        [System.IO.File]::WriteAllText($tempPath, $json, [System.Text.UTF8Encoding]::new($false))
        if ([System.IO.File]::Exists($settingsPath)) {
            [System.IO.File]::Replace($tempPath, $settingsPath, $backupPath)
        } else {
            [System.IO.File]::Move($tempPath, $settingsPath)
        }
    } finally {
        if ([System.IO.File]::Exists($tempPath)) {
            [System.IO.File]::Delete($tempPath)
        }
        if ([System.IO.File]::Exists($backupPath)) {
            [System.IO.File]::Delete($backupPath)
        }
    }
}

function Invoke-NSCloudDriveSettingsTransaction([scriptblock]$Operation) {
    $path = [IO.Path]::GetFullPath((Get-NSCloudDriveSettingsPath))
    if ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT) { $path = $path.ToUpperInvariant() }
    $sha = [Security.Cryptography.SHA256]::Create()
    try { $identity = [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($path))).Replace('-', '') }
    finally { $sha.Dispose() }
    $mutex = [Threading.Mutex]::new($false, "NSCloudDrive.Settings.$identity")
    $held = $false
    try {
        try { $held = $mutex.WaitOne([TimeSpan]::FromSeconds(10)) }
        catch [Threading.AbandonedMutexException] { $held = $true }
        if (-not $held) { throw 'Timed out waiting to save Cloud Drive settings.' }
        & $Operation
    } finally {
        if ($held) { $mutex.ReleaseMutex() }
        $mutex.Dispose()
    }
}

function Update-NSCloudDrivePreferences([hashtable]$Changes) {
    Invoke-NSCloudDriveSettingsTransaction {
        $current = Get-NSCloudDriveSettings
        foreach ($key in $Changes.Keys) {
            if ($key -eq 'Accounts') { throw 'Use account operations to change saved accounts.' }
            $current[$key] = $Changes[$key]
        }
        Set-NSCloudDriveSettings $current
    }
}

function Set-NSCloudDriveUiSettings([hashtable]$Settings, [hashtable]$PreviousValues) {
    $changes = @{}
    foreach ($key in $Settings.Keys) {
        if ($key -eq 'Accounts') { continue }
        $value = ConvertTo-Json -InputObject $Settings[$key] -Depth 8 -Compress
        if (-not $PreviousValues.ContainsKey($key) -or $PreviousValues[$key] -cne $value) {
            $changes[$key] = $value
        }
    }
    if ($changes.Count -eq 0) { return }
    $patch = @{}
    foreach ($key in $changes.Keys) { $patch[$key] = $Settings[$key] }
    Update-NSCloudDrivePreferences $patch
    foreach ($key in $changes.Keys) { $PreviousValues[$key] = $changes[$key] }
}

function Set-CloudAccountMountRequested([string]$AccountId, [bool]$Requested) {
    Invoke-NSCloudDriveSettingsTransaction {
        $settings = Get-NSCloudDriveSettings
        $account = $settings.Accounts | Where-Object { $_.Id -eq $AccountId } | Select-Object -First 1
        if (-not $account) { throw 'The saved account could not be found.' }
        if ($account.MountRequested -eq $Requested) { return }
        $account.MountRequested = $Requested
        Set-NSCloudDriveSettings $settings
        Clear-AccountListCache
    }
}

function Get-PreferredDriveLetter([string]$ProviderId) {
    $settings = Get-NSCloudDriveSettings
    if ($settings.ProviderDriveLetters -and $settings.ProviderDriveLetters[$ProviderId]) {
        return [string]$settings.ProviderDriveLetters[$ProviderId]
    }
    if ($ProviderId -eq 'gdrive') { return 'G' }
    if ($ProviderId -eq 'terabox') { return 'T' }
    if ($ProviderId -eq 'vps') { return 'V' }
    if ($ProviderId -eq 'proton') { return 'P' }
    if ($ProviderId -eq 'mega') { return 'M' }
    if ($ProviderId -eq 's3') { return 'S' }
    return 'Z'
}

function Set-PreferredDriveLetter([string]$ProviderId, [string]$Letter) {
    Invoke-NSCloudDriveSettingsTransaction {
        $cleanLetter = $Letter.ToUpperInvariant().TrimEnd(':').TrimEnd('\')
        if ($cleanLetter.Length -ne 1 -or $cleanLetter -notmatch '^[A-Z]$') {
            throw "Invalid drive letter: $Letter"
        }

        $settings = Get-NSCloudDriveSettings
        if (-not $settings.ProviderDriveLetters) {
            $settings.ProviderDriveLetters = [ordered]@{}
        }
        $settings.ProviderDriveLetters[$ProviderId] = $cleanLetter
        Set-NSCloudDriveSettings $settings
    }
}

function Get-CloudAccounts {
    # Short-circuit cache: settings.json is read from disk on every call, so
    # cache the normalized account list for a short TTL to avoid repeated
    # file reads during UI refresh ticks. Invalidated by Clear-AccountListCache
    # after any account mutation.
    $now = [DateTime]::UtcNow
    $cached = Get-Variable -Name 'AccountListCache' -Scope Script -ValueOnly -ErrorAction SilentlyContinue
    $cachedAt = Get-Variable -Name 'AccountListCacheAt' -Scope Script -ValueOnly -ErrorAction SilentlyContinue
    $cachedTtl = Get-Variable -Name 'AccountListCacheTtlSec' -Scope Script -ValueOnly -ErrorAction SilentlyContinue
    $maxTtl = if ($cachedTtl) { [double]$cachedTtl } else { 5.0 }
    if ($cached -and $cachedAt -and ($now - $cachedAt).TotalSeconds -lt $maxTtl) {
        return $cached
    }

    $settings = Get-NSCloudDriveSettings
    $list = @()
    if ($settings.Accounts -and $settings.Accounts.Count -gt 0) {
        foreach ($acc in $settings.Accounts) {
            $item = [ordered]@{
                Id = [string]$acc.Id
                ProviderId = [string]$acc.ProviderId
                DisplayName = [string]$acc.DisplayName
                AccountEmail = [string]$acc.AccountEmail
                DriveLetter = [string]$acc.DriveLetter
                MountRequested = [bool]$acc.MountRequested
                AutoMount = if ($null -ne $acc.AutoMount) { [bool]$acc.AutoMount } else { $true }
                OpenExplorerOnMount = if ($acc.Contains('OpenExplorerOnMount') -and $null -ne $acc.OpenExplorerOnMount) { [bool]$acc.OpenExplorerOnMount } else { $true }
                ReadOnly = if ($acc.Contains('ReadOnly') -and $null -ne $acc.ReadOnly) { [bool]$acc.ReadOnly } else { $false }
                CacheDirectory = if ($acc.Contains('CacheDirectory') -and $acc.CacheDirectory) { [string]$acc.CacheDirectory } else { '' }
                CacheMaxGigabytes = if ($acc.Contains('CacheMaxGigabytes')) { ConvertTo-AccountCacheMaxGigabytes $acc.CacheMaxGigabytes } else { 0 }
                CustomIcon = if ($acc.Contains('CustomIcon') -and $acc.CustomIcon) { [string]$acc.CustomIcon } else { $null }
                Created = if ($acc.Created) { [string]$acc.Created } else { [DateTime]::UtcNow.ToString('o') }
            }
            $list += $item
        }
    }
    if ($list.Count -eq 0) {
        $script:AccountListCache = @()
        $script:AccountListCacheAt = $now
        return
    }
    $script:AccountListCache = $list
    $script:AccountListCacheAt = $now
    return $list
}

# Cached account list to avoid re-reading settings.json from disk on every
# timer tick. Invalidated after account mutations and refreshed on a short
# TTL so UI-visible changes appear within a few seconds. Lives in script
# scope so both SettingsManager and NSCloudDrive (which dot-sources this
# file) share the same cache.
$script:AccountListCache = $null
$script:AccountListCacheAt = [DateTime]::MinValue
$script:AccountListCacheTtlSec = 5

function Get-CachedCloudAccounts {
    $now = [DateTime]::UtcNow
    if ($script:AccountListCache -and
        ($now - $script:AccountListCacheAt).TotalSeconds -lt $script:AccountListCacheTtlSec) {
        return $script:AccountListCache
    }
    try {
        $script:AccountListCache = @(Get-CloudAccounts)
    } catch {
        $script:AccountListCache = @()
    }
    $script:AccountListCacheAt = $now
    return $script:AccountListCache
}

function Clear-AccountListCache {
    $script:AccountListCache = $null
    $script:AccountListCacheAt = [DateTime]::MinValue
}

function Get-CloudAccount([string]$AccountId) {
    if (-not $AccountId) { return $null }
    $accounts = @(Get-CloudAccounts)
    foreach ($a in $accounts) {
        if ($a.Id -eq $AccountId) {
            return $a
        }
    }
    return $null
}

function Test-CloudAccountPersisted([string]$AccountId) {
    if ([string]::IsNullOrWhiteSpace($AccountId)) { return $false }
    return ($null -ne (Get-CloudAccount -AccountId $AccountId))
}

function Test-CloudAccountDriveLetterAvailable([string]$DriveLetter, [string]$ExcludeAccountId = '') {
    $linuxVar = Get-Variable -Name 'IsLinux' -ValueOnly -ErrorAction SilentlyContinue
    $onLinux = if ($null -ne $linuxVar) { [bool]$linuxVar } elseif ([System.Environment]::OSVersion.Platform -eq [System.PlatformID]::Unix) { $true } else { $false }
    if ($onLinux -and [string]::IsNullOrWhiteSpace($DriveLetter)) {
        return $true
    }

    $letter = ([string]$DriveLetter).ToUpperInvariant().TrimEnd(':').TrimEnd('\')
    if ($letter -notmatch '^[A-Z]$') { throw 'Choose a single valid drive letter before saving this account.' }
    foreach ($savedAccount in @(Get-CloudAccounts)) {
        if (-not [string]::IsNullOrWhiteSpace($ExcludeAccountId) -and [string]$savedAccount.Id -eq $ExcludeAccountId) { continue }
        $savedLetter = ([string]$savedAccount.DriveLetter).ToUpperInvariant().TrimEnd(':').TrimEnd('\')
        if ($savedLetter -eq $letter) {
            throw "Drive letter $letter`: is already assigned to '$($savedAccount.DisplayName)'. Choose a different letter."
        }
    }
    return $true
}

function Add-CloudAccount([hashtable]$Account) {
    Invoke-NSCloudDriveSettingsTransaction {
        if (-not $Account -or -not $Account.ContainsKey('Id') -or -not $Account.Id) {
            throw 'Account with valid Id is required.'
        }

        $settings = Get-NSCloudDriveSettings
        if (@($settings.Accounts | Where-Object { [string]$_.Id -eq [string]$Account.Id }).Count -gt 0) {
            throw "An account with Id '$($Account.Id)' is already saved. Existing account was left unchanged."
        }
        $accounts = @($settings.Accounts)

        $linuxVar = Get-Variable -Name 'IsLinux' -ValueOnly -ErrorAction SilentlyContinue
        $onLinux = if ($null -ne $linuxVar) { [bool]$linuxVar } elseif ([System.Environment]::OSVersion.Platform -eq [System.PlatformID]::Unix) { $true } else { $false }

        $cleanLetter = if ($Account.ContainsKey('DriveLetter') -and $Account.DriveLetter) {
            [string]$Account.DriveLetter.ToUpperInvariant().TrimEnd(':').TrimEnd('\')
        } else {
            ''
        }
        if (-not ($onLinux -and [string]::IsNullOrWhiteSpace($cleanLetter))) {
            Clear-AccountListCache
            Test-CloudAccountDriveLetterAvailable -DriveLetter $cleanLetter | Out-Null
        }

        $item = [ordered]@{
            Id = [string]$Account.Id
            ProviderId = [string]$Account.ProviderId
            DisplayName = if ($Account.ContainsKey('DisplayName') -and $Account.DisplayName) { [string]$Account.DisplayName } else { [string]$Account.Id }
            AccountEmail = if ($Account.ContainsKey('AccountEmail') -and $Account.AccountEmail) { [string]$Account.AccountEmail } else { '' }
            DriveLetter = $cleanLetter
            MountRequested = if ($Account.ContainsKey('MountRequested')) { [bool]$Account.MountRequested } else { $true }
            AutoMount = if ($Account.ContainsKey('AutoMount') -and $null -ne $Account.AutoMount) { [bool]$Account.AutoMount } else { $true }
            OpenExplorerOnMount = if ($Account.ContainsKey('OpenExplorerOnMount') -and $null -ne $Account.OpenExplorerOnMount) { [bool]$Account.OpenExplorerOnMount } else { $true }
            ReadOnly = if ($Account.ContainsKey('ReadOnly') -and $null -ne $Account.ReadOnly) { [bool]$Account.ReadOnly } else { $false }
            CacheDirectory = if ($Account.ContainsKey('CacheDirectory') -and $Account.CacheDirectory) { [string]$Account.CacheDirectory } else { '' }
            CacheMaxGigabytes = if ($Account.ContainsKey('CacheMaxGigabytes')) { ConvertTo-AccountCacheMaxGigabytes $Account.CacheMaxGigabytes } else { 0 }
            CustomIcon = if ($Account.ContainsKey('CustomIcon') -and $Account.CustomIcon) { [string]$Account.CustomIcon } else { $null }
            Created = if ($Account.ContainsKey('Created') -and $Account.Created) { [string]$Account.Created } else { [DateTime]::UtcNow.ToString('o') }
        }

        $accounts += $item
        $settings.Accounts = $accounts
        Set-NSCloudDriveSettings $settings
        Clear-AccountListCache
        return $item
    }
}

function Update-CloudAccount([hashtable]$Account) {
    Invoke-NSCloudDriveSettingsTransaction {
        if (-not $Account -or -not $Account.ContainsKey('Id') -or -not $Account.Id) {
            throw 'Account with valid Id is required for update.'
        }
        $targetId = [string]$Account.Id
        Clear-AccountListCache
        $existing = Get-CloudAccount $targetId
        if (-not $existing) {
            throw "Account with Id '$targetId' does not exist."
        }

        $linuxVar = Get-Variable -Name 'IsLinux' -ValueOnly -ErrorAction SilentlyContinue
        $onLinux = if ($null -ne $linuxVar) { [bool]$linuxVar } elseif ([System.Environment]::OSVersion.Platform -eq [System.PlatformID]::Unix) { $true } else { $false }

        $cleanLetter = if ($Account.ContainsKey('DriveLetter') -and $Account.DriveLetter) {
            [string]$Account.DriveLetter.ToUpperInvariant().TrimEnd(':').TrimEnd('\')
        } else {
            $existing.DriveLetter
        }
        if (-not ($onLinux -and [string]::IsNullOrWhiteSpace($cleanLetter))) {
            Test-CloudAccountDriveLetterAvailable -DriveLetter $cleanLetter -ExcludeAccountId $targetId | Out-Null
        }

        # Merge properties while preserving account Id, ProviderId, and Created
        $merged = [ordered]@{
            Id = $existing.Id
            ProviderId = $existing.ProviderId
            DisplayName = if ($Account.ContainsKey('DisplayName') -and $Account.DisplayName) { [string]$Account.DisplayName } else { $existing.DisplayName }
            AccountEmail = if ($Account.ContainsKey('AccountEmail') -and $null -ne $Account.AccountEmail) { [string]$Account.AccountEmail } else { $existing.AccountEmail }
            DriveLetter = $cleanLetter
            MountRequested = if ($Account.ContainsKey('MountRequested')) { [bool]$Account.MountRequested } else { [bool]$existing.MountRequested }
            AutoMount = if ($Account.ContainsKey('AutoMount') -and $null -ne $Account.AutoMount) { [bool]$Account.AutoMount } else { $existing.AutoMount }
            OpenExplorerOnMount = if ($Account.ContainsKey('OpenExplorerOnMount') -and $null -ne $Account.OpenExplorerOnMount) { [bool]$Account.OpenExplorerOnMount } elseif ($existing.Contains('OpenExplorerOnMount')) { [bool]$existing.OpenExplorerOnMount } else { $true }
            ReadOnly = if ($Account.ContainsKey('ReadOnly') -and $null -ne $Account.ReadOnly) { [bool]$Account.ReadOnly } elseif ($existing.Contains('ReadOnly')) { [bool]$existing.ReadOnly } else { $false }
            CacheDirectory = if ($Account.ContainsKey('CacheDirectory') -and $Account.CacheDirectory) { [string]$Account.CacheDirectory } elseif ($existing.Contains('CacheDirectory')) { [string]$existing.CacheDirectory } else { '' }
            CacheMaxGigabytes = if ($Account.ContainsKey('CacheMaxGigabytes')) { ConvertTo-AccountCacheMaxGigabytes $Account.CacheMaxGigabytes } elseif ($existing.Contains('CacheMaxGigabytes')) { [int]$existing.CacheMaxGigabytes } else { 0 }
            CustomIcon = if ($Account.ContainsKey('CustomIcon') -and $Account.CustomIcon) { [string]$Account.CustomIcon } elseif ($existing.Contains('CustomIcon')) { $existing.CustomIcon } else { $null }
            Created = $existing.Created
        }

        $settings = Get-NSCloudDriveSettings
        $newAccounts = @()
        foreach ($a in $settings.Accounts) {
            if ($a.Id -eq $targetId) {
                $newAccounts += $merged
            } else {
                $newAccounts += $a
            }
        }
        $settings.Accounts = $newAccounts
        Set-NSCloudDriveSettings $settings
        Clear-AccountListCache
        return $merged
    }
}

function Remove-CloudAccount([string]$AccountId) {
    Invoke-NSCloudDriveSettingsTransaction {
        if (-not $AccountId) { return $false }
        $settings = Get-NSCloudDriveSettings
        $accounts = @()
        $found = $false
        if ($settings.Accounts) {
            foreach ($a in $settings.Accounts) {
                if ($a.Id -eq $AccountId) {
                    $found = $true
                } else {
                    $accounts += $a
                }
            }
        }
        if ($found) {
            $settings.Accounts = $accounts
            Set-NSCloudDriveSettings $settings
            Clear-AccountListCache
        }
        return $found
    }
}

function Remove-SeededPlaceholderAccounts {
    Invoke-NSCloudDriveSettingsTransaction {
        $settings = Get-NSCloudDriveSettings
        $cleaned = @()
        $changed = $false
        if ($settings.Accounts) {
            foreach ($a in $settings.Accounts) {
                $isPlaceholder = ($a.Id -like 'test_*')
                if ($isPlaceholder) {
                    $changed = $true
                } else {
                    $cleaned += $a
                }
            }
        }
        if ($changed) {
            $settings.Accounts = $cleaned
            Set-NSCloudDriveSettings $settings
            Clear-AccountListCache
        }
        return $cleaned
    }
}

function Get-AllocatedDriveLetters {
    $accounts = @(Get-CloudAccounts)
    $letters = @()
    foreach ($acc in $accounts) {
        if ($acc.DriveLetter) {
            $clean = [string]$acc.DriveLetter.ToUpperInvariant().TrimEnd(':').TrimEnd('\')
            if ($clean.Length -eq 1 -and $clean -match '^[A-Z]$' -and -not ($letters -contains $clean)) {
                $letters += $clean
            }
        }
    }
    if ($letters.Count -eq 0) {
        return @()
    }
    return ,$letters
}

function Get-NextAvailableDriveLetter([string]$Preferred = 'G') {
    $occupied = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    try {
        foreach ($d in [System.IO.DriveInfo]::GetDrives()) {
            [void]$occupied.Add($d.Name.Substring(0, 1).ToUpperInvariant())
        }
    } catch { }

    $allocated = Get-AllocatedDriveLetters
    foreach ($a in $allocated) {
        if (-not [string]::IsNullOrWhiteSpace($a)) {
            [void]$occupied.Add($a.Substring(0, 1).ToUpperInvariant())
        }
    }

    $cleanPref = $Preferred.Trim().TrimEnd(':').TrimEnd('\').ToUpperInvariant()
    if ($cleanPref.Length -eq 1 -and $cleanPref -match '^[A-Z]$' -and -not $occupied.Contains($cleanPref)) {
        return $cleanPref
    }

    $candidates = @('G','H','I','J','K','L','M','N','O','P','Q','R','S','T','U','V','W','X','Y','Z','E','F')
    foreach ($cand in $candidates) {
        if (-not $occupied.Contains($cand)) {
            return $cand
        }
    }

    return 'Z'
}

function Test-WindowsStartupEnabled {
    $runKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
    if (Test-Path -LiteralPath $runKey) {
        $props = Get-ItemProperty -LiteralPath $runKey -ErrorAction SilentlyContinue
        if ($props -and $props.PSObject.Properties.Name -contains 'NSCloudDrive') {
            $val = $props.NSCloudDrive
            return (-not [string]::IsNullOrEmpty([string]$val))
        }
    }
    return $false
}

function Set-WindowsStartupEnabled([bool]$Enable, [string]$ScriptPath = '', [string]$ExecutablePath = '') {
    $runKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
    if (-not (Test-Path -LiteralPath $runKey)) {
        New-Item -Path $runKey -Force | Out-Null
    }

    if ($Enable) {
        $settings = Get-NSCloudDriveSettings
        $minParam = if ($settings -and $settings.StartMinimized) { ' -Minimized' } else { '' }

        if (-not [string]::IsNullOrEmpty($ScriptPath)) {
            $targetScript = [System.IO.Path]::GetFullPath($ScriptPath)
            $psExe = if (Test-Path -LiteralPath (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe')) {
                Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
            } else {
                'powershell.exe'
            }
            $commandValue = "`"$psExe`" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -STA -File `"$targetScript`"$minParam"
        } else {
            $rootExe = if (-not [string]::IsNullOrEmpty($ExecutablePath)) {
                $ExecutablePath
            } else {
                Join-Path $PSScriptRoot '..\..\NSCloudDrive.exe'
            }
            if (Test-Path -LiteralPath $rootExe -PathType Leaf) {
                $fullExe = [System.IO.Path]::GetFullPath($rootExe)
                $commandValue = "`"$fullExe`"$minParam"
            } else {
                $targetScript = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\NSCloudDrive.ps1'))
                $psExe = if (Test-Path -LiteralPath (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe')) {
                    Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
                } else {
                    'powershell.exe'
                }
                $commandValue = "`"$psExe`" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -STA -File `"$targetScript`"$minParam"
            }
        }
        Set-ItemProperty -LiteralPath $runKey -Name 'NSCloudDrive' -Value $commandValue -Type String
    } else {
        Remove-ItemProperty -LiteralPath $runKey -Name 'NSCloudDrive' -ErrorAction SilentlyContinue
    }
}


function Test-NotificationsSnoozed([hashtable]$Settings = $null) {
    if (-not $Settings) { $Settings = Get-NSCloudDriveSettings }
    if (-not $Settings -or -not $Settings.EnableNotifications) { return $true }
    if ($Settings.NotificationSnoozeUntilUtc) {
        $parsed = [DateTime]::MinValue
        if ([DateTime]::TryParse($Settings.NotificationSnoozeUntilUtc, [ref]$parsed)) {
            if ([DateTime]::UtcNow -lt $parsed.ToUniversalTime()) {
                return $true
            }
        }
    }
    return $false
}

function Set-NotificationSnooze([int]$Minutes, [hashtable]$Settings = $null) {
    if (-not $Settings) { $Settings = Get-NSCloudDriveSettings }
    if ($Minutes -le 0) {
        $Settings.NotificationSnoozeUntilUtc = ''
    } else {
        $Settings.NotificationSnoozeUntilUtc = [DateTime]::UtcNow.AddMinutes($Minutes).ToString('o')
    }
    Update-NSCloudDrivePreferences @{ NotificationSnoozeUntilUtc = $Settings.NotificationSnoozeUntilUtc }
    return $Settings
}

function Get-EffectiveBandwidthLimitRate([hashtable]$Settings = $null) {
    if (-not $Settings) { $Settings = Get-NSCloudDriveSettings }
    $policy = if ($Settings.BandwidthPolicy) { [string]$Settings.BandwidthPolicy } else { 'Unlimited' }

    if ($policy -eq 'Unlimited') {
        return 'off'
    }
    if ($policy -eq 'MinimalBackground') {
        return '256k'
    }

    $formatCustom = {
        $val = if ($Settings.CustomUploadLimitValue) { [int]$Settings.CustomUploadLimitValue } else { 5 }
        if ($val -le 0) { $val = 1 }
        $unit = if ($Settings.CustomUploadLimitUnit) { [string]$Settings.CustomUploadLimitUnit } else { 'MB/s' }
        if ($unit -eq 'KB/s' -or $unit -eq 'k') {
            return "${val}k"
        }
        return "${val}M"
    }

    if ($policy -eq 'Limited') {
        $preset = if ($Settings.Contains('BandwidthLimitPreset') -and $Settings.BandwidthLimitPreset) { [string]$Settings.BandwidthLimitPreset } else { '5 MB/s' }
        switch ($preset) {
            '256 KB/s' { return '256k' }
            '512 KB/s' { return '512k' }
            '1 MB/s'   { return '1M' }
            '2 MB/s'   { return '2M' }
            '5 MB/s'   { return '5M' }
            '10 MB/s'  { return '10M' }
            'Custom'   { return (& $formatCustom) }
            default    {
                if ($preset -match '^(\d+)\s*KB/s$') { return "$($Matches[1])k" }
                if ($preset -match '^(\d+)\s*MB/s$') { return "$($Matches[1])M" }
                return '5M'
            }
        }
    }
    if ($policy -eq 'Custom') {
        return (& $formatCustom)
    }
    # Adaptive mode default initial rate
    return 'off'
}
