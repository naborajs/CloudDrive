param(
    [switch]$Minimized,
    [switch]$FromLauncher,
    [switch]$DaemonControlled
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

Add-Type -MemberDefinition '[DllImport("psapi.dll")] public static extern int EmptyWorkingSet(IntPtr hwProc); [DllImport("user32.dll")] public static extern bool DestroyIcon(IntPtr hIcon); [DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam); [DllImport("shell32.dll", SetLastError = true)] public static extern void SetCurrentProcessExplicitAppUserModelID([MarshalAs(UnmanagedType.LPWStr)] string AppID);' -Name 'Win32' -Namespace 'NSCloudDrive' -ErrorAction SilentlyContinue

if (-not ([System.Management.Automation.PSTypeName]'NSCloudDrive.VfsLivenessHelper').Type) {
    try {
        Add-Type -TypeDefinition @"
using System;
using System.IO;
using System.Net;
using System.Text;
using System.Threading;

namespace NSCloudDrive
{
    public static class VfsLivenessHelper
    {
        public static void TouchDirectoryAsync(string dirPath)
        {
            if (string.IsNullOrEmpty(dirPath)) return;
            ThreadPool.QueueUserWorkItem(_ =>
            {
                try
                {
                    if (Directory.Exists(dirPath))
                    {
                        Directory.GetFileSystemEntries(dirPath);
                    }
                }
                catch { }
            });
        }

        public static void RefreshVfsAsync(int rcPort, string dir = "")
        {
            if (rcPort <= 0) return;
            ThreadPool.QueueUserWorkItem(_ =>
            {
                try
                {
                    StringBuilder query = new StringBuilder("http://127.0.0.1:");
                    query.Append(rcPort).Append("/vfs/refresh?recursive=true&_async=true");
                    if (!string.IsNullOrEmpty(dir))
                    {
                        query.Append("&dir=").Append(Uri.EscapeDataString(dir));
                    }
                    HttpWebRequest req = (HttpWebRequest)WebRequest.Create(query.ToString());
                    req.Method = "POST";
                    req.Timeout = 3000;
                    req.ReadWriteTimeout = 3000;
                    using (WebResponse resp = req.GetResponse()) { }
                }
                catch { }
            });
        }
    }
}
"@ -ErrorAction SilentlyContinue
    } catch { }
}

if (-not ([System.Management.Automation.PSTypeName]'NSCloudDrive.WindowRestoreHelper').Type) {
    try {
        Add-Type -TypeDefinition @"
using System;
using System.Threading;

namespace NSCloudDrive
{
    public static class WindowRestoreHelper
    {
        private static RegisteredWaitHandle _waitHandle;

        public static void StartListening(EventWaitHandle restoreEvent, SynchronizationContext syncContext, Action onRestore)
        {
            if (restoreEvent == null || onRestore == null) return;
            if (syncContext == null)
            {
                syncContext = SynchronizationContext.Current;
                if (syncContext == null)
                {
                    try
                    {
                        syncContext = new System.Windows.Threading.DispatcherSynchronizationContext(System.Windows.Threading.Dispatcher.CurrentDispatcher);
                        SynchronizationContext.SetSynchronizationContext(syncContext);
                    }
                    catch { }
                }
            }
            if (syncContext == null) return;
            StopListening();

            _waitHandle = ThreadPool.RegisterWaitForSingleObject(
                restoreEvent,
                (state, timedOut) =>
                {
                    if (!timedOut)
                    {
                        syncContext.Post(_ =>
                        {
                            try { onRestore(); } catch { }
                        }, null);
                    }
                },
                null,
                -1,
                false
            );
        }

        public static void StopListening()
        {
            try
            {
                if (_waitHandle != null)
                {
                    _waitHandle.Unregister(null);
                    _waitHandle = null;
                }
            }
            catch { }
        }
    }
}
"@ -ErrorAction SilentlyContinue
    } catch { }
}

try {
    [NSCloudDrive.Win32]::SetCurrentProcessExplicitAppUserModelID('NSCloud.NSCloudDrive')
    $aumidKey = 'HKCU:\Software\Classes\AppUserModelId\NSCloud.NSCloudDrive'
    if (-not (Test-Path -LiteralPath $aumidKey)) {
        New-Item -Path $aumidKey -Force | Out-Null
    }
    $icoPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'assets\logos\clouddrive.ico'
    Set-ItemProperty -Path $aumidKey -Name 'DisplayName' -Value 'NS Cloud Drive' -Type String -Force
    if (Test-Path -LiteralPath $icoPath) {
        Set-ItemProperty -Path $aumidKey -Name 'IconUri' -Value $icoPath -Type String -Force
    }
    Set-ItemProperty -Path $aumidKey -Name 'IconBackgroundColor' -Value '0' -Type String -Force
} catch { }

$script:SharedBrushConverter = [System.Windows.Media.BrushConverter]::new()
$script:CachedBrushes = @{}
function Get-CachedBrush([string]$Color) {
    if ([string]::IsNullOrWhiteSpace($Color)) { return [System.Windows.Media.Brushes]::Transparent }
    if ($script:CachedBrushes.ContainsKey($Color)) {
        return $script:CachedBrushes[$Color]
    }
    $brush = $script:SharedBrushConverter.ConvertFromString($Color)
    try {
        if ($brush -and $brush.CanFreeze) { $brush.Freeze() }
    } catch { }
    $script:CachedBrushes[$Color] = $brush
    return $brush
}

function Invoke-MemoryTrim {
    param([switch]$CollectGC)
    try {
        if ($CollectGC) {
            [System.GC]::Collect(2, [System.GCCollectionMode]::Optimized, $true, $true)
            [System.GC]::WaitForPendingFinalizers()
        }
        $p = [System.Diagnostics.Process]::GetCurrentProcess()
        [NSCloudDrive.Win32]::EmptyWorkingSet($p.Handle) | Out-Null
    } catch { }
}

. (Join-Path $PSScriptRoot 'models\ConnectionState.ps1')
. (Join-Path $PSScriptRoot 'providers\TeraBoxProvider.ps1')
. (Join-Path $PSScriptRoot 'providers\GoogleDriveProvider.ps1')
. (Join-Path $PSScriptRoot 'providers\VpsProvider.ps1')
. (Join-Path $PSScriptRoot 'providers\ProtonDriveProvider.ps1')
. (Join-Path $PSScriptRoot 'providers\MegaProvider.ps1')
. (Join-Path $PSScriptRoot 'providers\S3Provider.ps1')
. (Join-Path $PSScriptRoot 'themes\ThemeRegistry.ps1')
. (Join-Path $PSScriptRoot 'services\SettingsManager.ps1')
. (Join-Path $PSScriptRoot 'services\UpdateCheckerService.ps1')
. (Join-Path $PSScriptRoot 'services\HabitProgressService.ps1')
. (Join-Path $PSScriptRoot 'services\MilestonesAndRecapService.ps1')
. (Join-Path $PSScriptRoot 'services\UsageLedgerService.ps1')
. (Join-Path $PSScriptRoot 'services\IssueReporterService.ps1')
. (Join-Path $PSScriptRoot 'services\CompanionPairingService.ps1')
. (Join-Path $PSScriptRoot 'services\VirtualDriveManager.ps1')
. (Join-Path $PSScriptRoot 'services\CloudTransferManager.ps1')
. (Join-Path $PSScriptRoot 'services\CacheManager.ps1')
. (Join-Path $PSScriptRoot 'services\AdaptiveBandwidthManager.ps1')
. (Join-Path $PSScriptRoot 'services\BackgroundOperationManager.ps1')
. (Join-Path $PSScriptRoot 'services\CacheUiOperationManager.ps1')
. (Join-Path $PSScriptRoot 'services\StagedCacheCleanupWorker.ps1')
. (Join-Path $PSScriptRoot 'services\ExplorerIntegration.ps1')
. (Join-Path $PSScriptRoot 'services\AgentTransferBridge.ps1')
. (Join-Path $PSScriptRoot 'services\AgentWebhookServer.ps1')
. (Join-Path $PSScriptRoot 'ui\EmbeddedBrowserWindow.ps1')
. (Join-Path $PSScriptRoot 'ui\ProviderConnectionWindow.ps1')

$script:Settings = Get-NSCloudDriveSettings
$script:UiSettingsPreviousValues = @{}
foreach ($settingKey in $script:Settings.Keys) {
    $script:UiSettingsPreviousValues[$settingKey] = ConvertTo-Json -InputObject $script:Settings[$settingKey] -Depth 8 -Compress
}
if (-not $PSBoundParameters.ContainsKey('Minimized')) {
    $Minimized = [switch]$false
}
if (-not $PSBoundParameters.ContainsKey('DaemonControlled')) {
    $DaemonControlled = [switch]$false
}
$script:DaemonControlledMode = [bool]$DaemonControlled
$script:AppRunningLive = ($MyInvocation.InvocationName -ne '.')
$script:PendingAutoExitAfterBatch = $false
$script:CacheDirectory = if ($script:Settings.CacheDirectory) { $script:Settings.CacheDirectory } else { 'D:\CloudCache' }
$script:GDriveLetter = Get-PreferredDriveLetter 'gdrive'
$script:TeraBoxLetter = Get-PreferredDriveLetter 'terabox'
$script:ActiveFolderTransfers = @{}
$script:NotifiedCompletedUploads = @{}
$script:TransferQueueStateUnavailable = $false
$script:TransferEventHistory = [System.Collections.Generic.List[hashtable]]::new()
$script:NotifiedEventKeys = [hashtable]::Synchronized(@{})
$script:LastNotifiedPath = ''

function Get-SafeItemProperty([object]$Item, [string]$Property, [object]$DefaultValue = $null) {
    if ($null -eq $Item -or [string]::IsNullOrWhiteSpace($Property)) { return $DefaultValue }
    if ($Item -is [System.Collections.IDictionary]) {
        if ($Item.Contains($Property)) {
            $val = $Item[$Property]
            if ($null -ne $val) { return $val }
        }
        return $DefaultValue
    }
    if ($Item.PSObject -and $Item.PSObject.Properties) {
        $p = $Item.PSObject.Properties[$Property]
        if ($null -ne $p -and $null -ne $p.Value) {
            return $p.Value
        }
    }
    return $DefaultValue
}

function Get-TransferHistoryFilePath {
    $dir = Join-Path $env:LOCALAPPDATA 'NSCloudDrive'
    if (-not (Test-Path -LiteralPath $dir)) {
        try { [void][System.IO.Directory]::CreateDirectory($dir) } catch { }
    }
    return (Join-Path $dir 'transfer-history.json')
}

function Add-TransferNotificationEvent {
    [CmdletBinding()]
    param(
        [string]$JobId = '',
        [string]$BatchId = '',
        [string]$BatchName = '',
        [string]$FileName = '',
        [string]$DriveLetter = '',
        [string]$ProviderName = '',
        [int64]$FileSizeBytes = 0L,
        [int64]$BytesTransferred = 0L,
        [string]$Status = 'Queued',
        [string]$Error = '',
        [string]$VerificationType = '',
        [string]$RemoteHash = ''
    )

    $timestamp = [DateTime]::UtcNow.ToString('o')
    $evt = [ordered]@{
        EventId = [Guid]::NewGuid().ToString('N')
        TimestampUtc = $timestamp
        JobId = $JobId
        BatchId = $BatchId
        BatchName = $BatchName
        FileName = $FileName
        DriveLetter = $DriveLetter
        ProviderName = $ProviderName
        FileSizeBytes = $FileSizeBytes
        BytesTransferred = $BytesTransferred
        Status = $Status
        Error = $Error
        VerificationType = $VerificationType
        RemoteHash = $RemoteHash
    }

    $script:TransferEventHistory.Insert(0, $evt)
    while ($script:TransferEventHistory.Count -gt 100) {
        $script:TransferEventHistory.RemoveAt($script:TransferEventHistory.Count - 1)
    }

    $targetFile = Get-TransferHistoryFilePath
    $tmpFile = "$targetFile.$([Guid]::NewGuid().ToString('N')).tmp"
    try {
        $arr = [System.Collections.Generic.List[hashtable]]::new()
        foreach ($item in @($script:TransferEventHistory)) {
            $arr.Add($item)
        }
        $json = $arr | ConvertTo-Json -Depth 5
        [System.IO.File]::WriteAllText($tmpFile, $json, [System.Text.Encoding]::UTF8)
        if (Test-Path -LiteralPath $targetFile) {
            try {
                [System.IO.File]::Replace($tmpFile, $targetFile, $null)
            } catch {
                Move-Item -LiteralPath $tmpFile -Destination $targetFile -Force
            }
        } else {
            [System.IO.File]::Move($tmpFile, $targetFile)
        }
    } catch {
    } finally {
        if ($tmpFile -and (Test-Path -LiteralPath $tmpFile)) {
            try { Remove-Item -LiteralPath $tmpFile -Force -ErrorAction SilentlyContinue } catch { }
        }
    }
}

function Load-TransferNotificationHistory {
    [CmdletBinding()]
    param()

    $targetFile = Get-TransferHistoryFilePath
    if (-not (Test-Path -LiteralPath $targetFile -PathType Leaf)) {
        return
    }

    try {
        $raw = Get-Content -LiteralPath $targetFile -Raw -Encoding UTF8
        if ([string]::IsNullOrWhiteSpace($raw)) { return }
        $items = $raw | ConvertFrom-Json
        if (-not $items) { return }

        $script:TransferEventHistory.Clear()
        foreach ($item in @($items)) {
            if ($null -eq $item) { continue }
            $h = [ordered]@{
                EventId = if ($item.PSObject.Properties['EventId']) { [string]$item.EventId } else { [Guid]::NewGuid().ToString('N') }
                TimestampUtc = if ($item.PSObject.Properties['TimestampUtc']) { [string]$item.TimestampUtc } else { [DateTime]::UtcNow.ToString('o') }
                JobId = if ($item.PSObject.Properties['JobId']) { [string]$item.JobId } else { '' }
                BatchId = if ($item.PSObject.Properties['BatchId']) { [string]$item.BatchId } else { '' }
                BatchName = if ($item.PSObject.Properties['BatchName']) { [string]$item.BatchName } else { '' }
                FileName = if ($item.PSObject.Properties['FileName']) { [string]$item.FileName } else { '' }
                DriveLetter = if ($item.PSObject.Properties['DriveLetter']) { [string]$item.DriveLetter } else { '' }
                ProviderName = if ($item.PSObject.Properties['ProviderName']) { [string]$item.ProviderName } else { '' }
                FileSizeBytes = if ($item.PSObject.Properties['FileSizeBytes']) { [int64]$item.FileSizeBytes } else { 0L }
                BytesTransferred = if ($item.PSObject.Properties['BytesTransferred']) { [int64]$item.BytesTransferred } else { 0L }
                Status = if ($item.PSObject.Properties['Status']) { [string]$item.Status } else { 'Queued' }
                Error = if ($item.PSObject.Properties['Error']) { [string]$item.Error } else { '' }
                VerificationType = if ($item.PSObject.Properties['VerificationType']) { [string]$item.VerificationType } else { '' }
                RemoteHash = if ($item.PSObject.Properties['RemoteHash']) { [string]$item.RemoteHash } else { '' }
            }
            $script:TransferEventHistory.Add($h)
            if ($script:TransferEventHistory.Count -ge 100) { break }
        }
    } catch { }
}

function Test-AndSetNotifiedEventKey([string]$Key, [double]$WindowMinutes = 15.0) {
    if ([string]::IsNullOrWhiteSpace($Key)) { return $false }
    $nowUtc = [DateTime]::UtcNow
    if ($script:NotifiedEventKeys.ContainsKey($Key)) {
        $lastTime = [DateTime]$script:NotifiedEventKeys[$Key]
        if (($nowUtc - $lastTime).TotalMinutes -lt $WindowMinutes) {
            return $false
        }
    }
    $script:NotifiedEventKeys[$Key] = $nowUtc
    if ($script:NotifiedEventKeys.Count -gt 150) {
        $staleKeys = @($script:NotifiedEventKeys.Keys | Where-Object { ($nowUtc - [DateTime]$script:NotifiedEventKeys[$_]).TotalMinutes -ge ($WindowMinutes * 2) })
        foreach ($sk in $staleKeys) { [void]$script:NotifiedEventKeys.Remove($sk) }
    }
    return $true
}

function Resume-CloudTransferQueueItem([string]$QueueOrJobId) {
    if ([string]::IsNullOrWhiteSpace($QueueOrJobId)) { return $false }
    $found = $false
    $blocked = $false
    if (Get-Command Get-CloudTransferQueue -ErrorAction SilentlyContinue) {
        if ($null -ne $script:CloudTransferQueue) {
            foreach ($item in @($script:CloudTransferQueue)) {
                if ($item -is [System.Collections.IDictionary]) {
                    if (($item.ContainsKey('QueueId') -and $item['QueueId'] -eq $QueueOrJobId) -or ($item.ContainsKey('JobId') -and $item['JobId'] -eq $QueueOrJobId)) {
                        $status = if ($item.ContainsKey('Status')) { [string]$item['Status'] } else { '' }
                        # A verified completion is terminal. Resuming it would re-upload
                        # bytes that are already confirmed on the provider.
                        if ($status -in @('Completed and remotely confirmed', 'Completed')) {
                            $blocked = $true
                            continue
                        }
                        $jobOperation = Get-CloudTransferJobOperation -Job $item
                        if (-not $jobOperation.IsValid) {
                            $item['StatusBeforeReconciliation'] = $status
                            $item['Status'] = 'Needs reconciliation: operation unresolved'
                            $item['ReconciliationStatus'] = 'Required'
                            $item['LastError'] = [string]$jobOperation.Reason
                            $item['WorkerPid'] = 0
                            $item['JobId'] = ''
                            $blocked = $true
                            $found = $true
                            continue
                        }
                        $item['Status'] = 'Queued'
                        $item['ReconciliationStatus'] = 'None'
                        $item['StatusBeforeReconciliation'] = ''
                        $item['RetryCount'] = 0
                        $item['VerificationRetryCount'] = 0
                        $item['NextRetryUtc'] = $null
                        $item['LastError'] = ''
                        $item['WorkerPid'] = 0
                        $item['WorkerLeaseUtc'] = $null
                        $item['JobId'] = ''
                        $found = $true
                    }
                }
            }
            if (($found -or $blocked) -and (Get-Command Save-DurableTransferQueue -ErrorAction SilentlyContinue)) {
                Save-DurableTransferQueue | Out-Null
            }
        }
        if (-not $found -and (Get-Command Get-TransferQueueFilePath -ErrorAction SilentlyContinue)) {
            $qFile = Get-TransferQueueFilePath
            if (Test-Path -LiteralPath $qFile) {
                try {
                    $raw = Get-Content -LiteralPath $qFile -Raw -Encoding UTF8 | ConvertFrom-Json
                    if ($raw -and $raw.Jobs) {
                        $modified = $false
                        foreach ($job in $raw.Jobs) {
                            $jId = if ($job.PSObject.Properties['JobId']) { [string]$job.JobId } else { '' }
                            $qId = if ($job.PSObject.Properties['QueueId']) { [string]$job.QueueId } else { '' }
                            if ($jId -eq $QueueOrJobId -or $qId -eq $QueueOrJobId) {
                                $rawStatus = if ($job.PSObject.Properties['Status'] -and $job.Status) { [string]$job.Status } else { '' }
                                if ($rawStatus -in @('Completed and remotely confirmed', 'Completed')) {
                                    $blocked = $true
                                    continue
                                }
                                $rawOperation = Get-CloudTransferJobOperation -Job $job
                                if (-not $rawOperation.IsValid) {
                                    $job.StatusBeforeReconciliation = $rawStatus
                                    $job.Status = 'Needs reconciliation: operation unresolved'
                                    $job.ReconciliationStatus = 'Required'
                                    $job.LastError = [string]$rawOperation.Reason
                                    $job.WorkerPid = 0
                                    $job.JobId = ''
                                    $blocked = $true
                                    $modified = $true
                                    continue
                                }
                                $job.Status = 'Queued'
                                $job.ReconciliationStatus = 'None'
                                $job.StatusBeforeReconciliation = ''
                                $job.RetryCount = 0
                                $job.VerificationRetryCount = 0
                                $job.NextRetryUtc = $null
                                $job.LastError = ''
                                $job.WorkerPid = 0
                                $job.WorkerLeaseUtc = $null
                                $job.JobId = ''
                                $modified = $true
                            }
                        }
                        if ($modified) {
                            $tmpFile = "$qFile.$([Guid]::NewGuid().ToString('N')).tmp"
                            $json = $raw | ConvertTo-Json -Depth 10
                            [System.IO.File]::WriteAllText($tmpFile, $json, [System.Text.Encoding]::UTF8)
                            try {
                                [System.IO.File]::Replace($tmpFile, $qFile, $null)
                            } catch {
                                Move-Item -LiteralPath $tmpFile -Destination $qFile -Force
                            }
                            if (Get-Command Load-DurableTransferQueue -ErrorAction SilentlyContinue) {
                                Load-DurableTransferQueue | Out-Null
                            }
                            $found = $true
                        }
                    }
                } catch { }
            }
        }
    }
    if ($blocked -and (Get-Command Write-NSCloudLog -ErrorAction SilentlyContinue)) {
        try {
            Write-NSCloudLog -Severity 'Info' -Operation 'transfer-resume-blocked' `
                -Message "Resume was refused for '$QueueOrJobId': the job is already verified or its operation cannot be resolved without guessing."
        } catch { }
    }
    return ($found -and -not $blocked)
}
$script:IsExiting = $false
$script:UiExitCompleted = $false
$script:AppMutex = $null
$script:RestoreEvent = $null
$script:LastFullUpdate = [DateTime]::UtcNow
$script:IsConnecting = $false
$script:CurrentView = 'Disks'
# Per-account reconnect throttle: accountId/providerId -> [DateTime] next-allowed reconnect attempt
$script:ReconnectNextAllowed = @{}
# Per-account consecutive failure count for exponential backoff
$script:ReconnectFailCount = @{}
# Tracks when the watchdog was last executed (prevents it running every 1-second tick)
$script:LastWatchdogRun = [DateTime]::MinValue
# Deduplication key for startup failure log entries (log each distinct error once)
$script:LastLoggedAutoMountErrorText = ''
$script:LastNotifiedPendingFingerprint = ''
$script:LastInactivityCacheCheck = [DateTime]::MinValue
$script:ProviderStatusWorker = $null
$script:ProviderStatusSnapshot = $null
$script:LastProviderStatusCheck = [DateTime]::MinValue
$script:StartupCacheRecoveryWorker = $null
$script:InactivityCacheEvictionWorker = $null
$script:SelectedStagedCacheLinkWorker = $null
$script:LastSelectedStagedCacheLinkAttemptUtc = [DateTime]::MinValue
$script:OptionsCacheCleanupWorker = $null
$script:OptionsCacheCleanupButton = $null
$script:OptionsCacheCleanupSummary = ''
$script:CacheStatisticsWorker = $null
$script:CacheStatisticsSnapshot = $null
$script:CacheStatisticsLastCompletedUtc = [DateTime]::MinValue
$script:StartupAutoMountWorker = $null
$script:StartupAutoMountTimer = $null
$script:StartupAutoMountError = $null
$script:DriveDisconnectWorkers = @{}
$script:AccountCardsSignature = ''
$script:AnalyticsStorageRecords = @()
$script:BitmapImageCache = @{}
$script:OptionsInfoIcons = [System.Collections.Generic.List[System.Windows.Controls.Border]]::new()
$script:OptionsToolTips = [System.Collections.Generic.List[System.Windows.Controls.ToolTip]]::new()
$script:ReconnectWorker = $null
$script:ReconnectWorkerAccountId = ''
$script:ReconnectWorkerProgress = $null
$script:AccountMountStates = @{}
$script:PendingManualMountAccountIds = [System.Collections.Generic.Queue[string]]::new()
$script:ManualMountRequests = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
# Legacy (no saved account) provider-card mounts run off the UI thread. One
# worker per provider prevents duplicate mounts; states drive the status pill.
$script:LegacyMountWorkers = @{}
$script:LegacyMountStates = @{}
$script:StartupAutoMountPending = [bool]$script:Settings.AutoMountDrives
$script:StartupAutoMountProgress = [hashtable]::Synchronized(@{
    AccountStages = [hashtable]::Synchronized(@{})
    Stage = 'Waiting for startup dispatcher'
    ProviderId = ''
    DriveLetter = ''
    AccountId = ''
    StartedAt = if ($script:Settings.AutoMountDrives) { [DateTime]::UtcNow } else { $null }
    StageStartedAt = if ($script:Settings.AutoMountDrives) { [DateTime]::UtcNow } else { $null }
})
$script:LastStartupAutoMountLogKey = ''

# Enforce single instance when launched as standalone application
if ($MyInvocation.InvocationName -ne '.') {
    $isNewInstance = $false
    if ($FromLauncher -or [System.Diagnostics.Process]::GetCurrentProcess().ProcessName -eq 'NSCloudDrive') {
        # Already guarded by native launcher mutex
        $isNewInstance = $true
    } else {
        try {
            $script:AppMutex = [System.Threading.Mutex]::new($true, 'Local\NSCloudDrive_AppMutex', [ref]$isNewInstance)
        } catch [System.Threading.AbandonedMutexException] {
            $isNewInstance = $true
        } catch {
            $isNewInstance = $true
        }
    }

    if (-not $isNewInstance) {
        Write-Host 'NS Cloud Drive is already running. Restoring window to foreground...'
        try {
            $openDaemonEvent = [System.Threading.EventWaitHandle]::OpenExisting('Local\NSCloudDrive_DaemonOpenUi_Event')
            if (-not $Minimized) { $openDaemonEvent.Set() | Out-Null }
            $openDaemonEvent.Dispose()
        } catch {
            try {
                $existingEvent = [System.Threading.EventWaitHandle]::OpenExisting('Local\NSCloudDrive_RestoreWindow_Event')
                $existingEvent.Set() | Out-Null
                $existingEvent.Dispose()
            } catch { }
        }

        try {
            $wshell = New-Object -ComObject WScript.Shell
            $wshell.AppActivate('NS Cloud Drive') | Out-Null
        } catch { }

        exit 0
    }

    try {
        $script:RestoreEvent = [System.Threading.EventWaitHandle]::new($false, [System.Threading.EventResetMode]::AutoReset, 'Local\NSCloudDrive_RestoreWindow_Event')
    } catch { }
}

function New-Label([string]$Text, [int]$Size = 13, [string]$Color = '#F2F3F5', [bool]$Bold = $false) {
    $label = [System.Windows.Controls.TextBlock]::new()
    $label.Text = $Text
    $label.FontSize = $Size
    $label.Foreground = Get-CachedBrush $Color
    if ($Bold) { $label.FontWeight = [System.Windows.FontWeights]::SemiBold }
    $label.TextWrapping = 'Wrap'
    return $label
}

function Test-HasActiveTransferBatchJobs {
    try {
        if (-not (Get-Command 'Get-CloudTransferQueue' -ErrorAction SilentlyContinue)) {
            return $false
        }
        $qRes = Get-CloudTransferQueue
        $items = if ($qRes -is [array] -and $qRes.Count -gt 0 -and $qRes[0] -is [array]) {
            @($qRes[0])
        } elseif ($null -ne $qRes) {
            @($qRes)
        } else {
            @()
        }
        foreach ($item in $items) {
            if ($null -eq $item -or $item -isnot [System.Collections.IDictionary]) { continue }
            $st = if ($item.Contains('Status')) { [string]$item['Status'] } else { '' }
            if ($st -in @('Queued', 'Uploading', 'Staging', 'Staged', 'Waiting for network/provider', 'Upload pending remote confirmation', 'Awaiting remote confirmation', 'Verifying remote file')) {
                return $true
            }
        }
    } catch { }
    return $false
}

function Stop-NSUiBackgroundWorkersAndPool {
    try { Stop-AnalyticsCollection } catch { }
    try {
        $bwSettings = Get-CachedAdaptiveBandwidthSettings
        if ($bwSettings -and [string]$bwSettings.BandwidthPolicy -eq 'Adaptive' -and $script:AdaptiveBandwidthState -and $script:AdaptiveBandwidthState.CurrentAppliedRate -ne 'off') {
            $null = Set-AllVirtualDrivesBandwidthLimit -Rate 'off'
            $script:AdaptiveBandwidthState.CurrentAppliedRate = 'off'
        }
    } catch { }
    try {
        if ($script:LogsLoadTimer) {
            $script:LogsLoadTimer.Stop()
            $script:LogsLoadTimer = $null
        }
    } catch { }

    $ops = [System.Collections.Generic.List[object]]::new()
    foreach ($varName in @(
        'StartupAutoMountWorker',
        'ProviderStatusWorker',
        'ReconnectWorker',
        'StartupCacheRecoveryWorker',
        'InactivityCacheEvictionWorker',
        'CacheStatisticsWorker',
        'PendingVfsRecoveryScanWorker',
        'SelectedStagedCacheLinkWorker',
        'TransferRemoteCheckWorker',
        'OptionsCacheCleanupWorker',
        'LogsLoadOperation',
        'AnalyticsStorageWorker',
        'AnalyticsPendingUploadWorker',
        'StagedCacheCleanupWorker'
    )) {
        $v = Get-Variable -Name $varName -Scope Script -ValueOnly -ErrorAction SilentlyContinue
        if ($null -ne $v) {
            [void]$ops.Add($v)
            Set-Variable -Name $varName -Scope Script -Value $null
        }
    }
    if ($script:LegacyMountWorkers) {
        foreach ($k in @($script:LegacyMountWorkers.Keys)) {
            if ($null -ne $script:LegacyMountWorkers[$k]) {
                [void]$ops.Add($script:LegacyMountWorkers[$k])
            }
        }
        $script:LegacyMountWorkers.Clear()
    }
    if ($script:DriveDisconnectWorkers) {
        foreach ($k in @($script:DriveDisconnectWorkers.Keys)) {
            $req = $script:DriveDisconnectWorkers[$k]
            if ($req -and $req.PSObject.Properties['Operation'] -and $null -ne $req.Operation) {
                [void]$ops.Add($req.Operation)
            }
        }
        $script:DriveDisconnectWorkers.Clear()
    }

    $pendingStop = [System.Collections.Generic.List[object]]::new()
    foreach ($op in $ops) {
        try {
            if ($op -and $op.PSObject.Properties['PowerShell'] -and $op.PowerShell) {
                if (-not (Test-NSBackgroundOperationCompleted $op)) {
                    [void]$op.PowerShell.BeginStop($null, $null)
                    [void]$pendingStop.Add($op)
                } else {
                    try { $op.PowerShell.Dispose() } catch { }
                }
            }
        } catch { }
    }

    if ($pendingStop.Count -gt 0) {
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        while ($sw.ElapsedMilliseconds -lt 500) {
            $anyAlive = $false
            foreach ($op in $pendingStop) {
                if (-not (Test-NSBackgroundOperationCompleted $op)) {
                    $anyAlive = $true
                    break
                }
            }
            if (-not $anyAlive) { break }
            [System.Threading.Thread]::Sleep(20)
        }
    }

    $allStopped = $true
    foreach ($op in $pendingStop) {
        if (Test-NSBackgroundOperationCompleted $op) {
            try { $op.PowerShell.Dispose() } catch { }
        } else {
            $allStopped = $false
        }
    }

    if ($allStopped) {
        if (Get-Command 'Close-NSBackgroundRunspacePool' -ErrorAction SilentlyContinue) {
            try { Close-NSBackgroundRunspacePool } catch { }
        }
    } else {
        try {
            if ($null -ne $script:NSBackgroundRunspacePool) {
                [void]$script:NSBackgroundRunspacePool.BeginClose($null, $null)
            }
        } catch { }
    }
}

function Invoke-DaemonControlledUiExit {
    if ($script:UiExitCompleted) { return }
    $script:UiExitCompleted = $true
    $script:IsExiting = $true
    $script:PendingAutoExitAfterBatch = $false
    try { if ($timer) { $timer.Stop() } } catch { }
    try {
        if ($script:StartupAutoMountTimer) {
            $script:StartupAutoMountTimer.Stop()
            $script:StartupAutoMountTimer = $null
        }
    } catch { }
    Stop-NSUiBackgroundWorkersAndPool
    try {
        if ($notifyIcon) {
            $notifyIcon.Visible = $false
            $notifyIcon.Dispose()
        }
    } catch { }
    try { Dispose-AppNotifyIcon } catch { }
    if (([System.Management.Automation.PSTypeName]'NSCloudDrive.WindowRestoreHelper').Type) {
        try { [NSCloudDrive.WindowRestoreHelper]::StopListening() } catch { }
    }
    if ($script:RestoreEvent) {
        try { $script:RestoreEvent.Dispose() } catch { }
        $script:RestoreEvent = $null
    }
    Invoke-MemoryTrim -CollectGC
    try {
        if ([System.Windows.Application]::Current) {
            [System.Windows.Application]::Current.Shutdown(0)
        } else {
            $window.Close()
        }
    } catch {
        try { $window.Close() } catch { }
    }
}

function Show-AndRestoreMainWindow {
    if ($script:IsExiting) { return }
    $script:PendingAutoExitAfterBatch = $false
    $window.Show()
    $window.WindowState = [System.Windows.WindowState]::Normal
    $window.Topmost = $true
    $window.Topmost = $false
    $window.Activate() | Out-Null
    $window.Focus() | Out-Null
    try {
        $wshell = New-Object -ComObject WScript.Shell
        $wshell.AppActivate('NS Cloud Drive') | Out-Null
    } catch { }
    if ($timer) {
        $timer.Interval = [TimeSpan]::FromSeconds(1)
    }
    Update-AllUIState
}

function New-OptionsInfoIcon([string]$ExplanationText, [string]$Title = '') {
    $btn = [System.Windows.Controls.Border]::new()
    $btn.Width = 16
    $btn.Height = 16
    $btn.CornerRadius = [System.Windows.CornerRadius]::new(8)
    $btn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
    $btn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBorder)
    $btn.BorderThickness = [System.Windows.Thickness]::new(1)
    $btn.Margin = [System.Windows.Thickness]::new(6, 0, 0, 0)
    $btn.Cursor = [System.Windows.Input.Cursors]::Hand
    $btn.VerticalAlignment = [System.Windows.VerticalAlignment]::Center

    $iconText = [System.Windows.Controls.TextBlock]::new()
    $iconText.Text = 'i'
    $iconText.FontFamily = 'Segoe UI'
    $iconText.FontSize = 10
    $iconText.FontWeight = [System.Windows.FontWeights]::SemiBold
    $iconText.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextSecondary)
    $iconText.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Center
    $iconText.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
    $btn.Child = $iconText

    $tip = [System.Windows.Controls.ToolTip]::new()
    $tip.MaxWidth = 360
    $tip.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBg)
    $tip.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBorder)
    $tip.BorderThickness = [System.Windows.Thickness]::new(1)
    $tip.Padding = [System.Windows.Thickness]::new(10, 8, 10, 8)

    $tipStack = [System.Windows.Controls.StackPanel]::new()
    if (-not [string]::IsNullOrEmpty($Title)) {
        $tipTitle = [System.Windows.Controls.TextBlock]::new()
        $tipTitle.Text = $Title
        $tipTitle.FontWeight = [System.Windows.FontWeights]::Bold
        $tipTitle.FontSize = 11
        $tipTitle.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
        $tipTitle.Margin = [System.Windows.Thickness]::new(0, 0, 0, 4)
        $tipTitle.TextWrapping = [System.Windows.TextWrapping]::Wrap
        $tipStack.Children.Add($tipTitle) | Out-Null
    }

    $tipBody = [System.Windows.Controls.TextBlock]::new()
    $tipBody.Text = $ExplanationText
    $tipBody.FontSize = 11
    $tipBody.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextSecondary)
    $tipBody.TextWrapping = [System.Windows.TextWrapping]::Wrap
    $tipStack.Children.Add($tipBody) | Out-Null

    $tip.Content = $tipStack
    $btn.ToolTip = $tip

    [System.Windows.Controls.ToolTipService]::SetInitialShowDelay($btn, 50)
    [System.Windows.Controls.ToolTipService]::SetShowDuration($btn, 60000)
    [System.Windows.Controls.ToolTipService]::SetBetweenShowDelay($btn, 0)

    $btn.Add_MouseDown({
        param($s, $e)
        if ($btn.ToolTip -is [System.Windows.Controls.ToolTip]) {
            $btn.ToolTip.IsOpen = -not $btn.ToolTip.IsOpen
        }
    })

    if ($null -ne $script:OptionsInfoIcons) {
        $script:OptionsInfoIcons.Add($btn)
    }
    if ($null -ne $script:OptionsToolTips) {
        $script:OptionsToolTips.Add($tip)
    }

    return $btn
}

function Set-ControlDetailedToolTip($Control, [string]$ExplanationText, [string]$Title = '') {
    if (-not $Control) { return }
    $tip = [System.Windows.Controls.ToolTip]::new()
    $tip.MaxWidth = 360
    $tip.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBg)
    $tip.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBorder)
    $tip.BorderThickness = [System.Windows.Thickness]::new(1)
    $tip.Padding = [System.Windows.Thickness]::new(10, 8, 10, 8)

    $tipStack = [System.Windows.Controls.StackPanel]::new()
    if (-not [string]::IsNullOrEmpty($Title)) {
        $tipTitle = [System.Windows.Controls.TextBlock]::new()
        $tipTitle.Text = $Title
        $tipTitle.FontWeight = [System.Windows.FontWeights]::Bold
        $tipTitle.FontSize = 11
        $tipTitle.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
        $tipTitle.Margin = [System.Windows.Thickness]::new(0, 0, 0, 4)
        $tipTitle.TextWrapping = [System.Windows.TextWrapping]::Wrap
        $tipStack.Children.Add($tipTitle) | Out-Null
    }

    $tipBody = [System.Windows.Controls.TextBlock]::new()
    $tipBody.Text = $ExplanationText
    $tipBody.FontSize = 11
    $tipBody.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextSecondary)
    $tipBody.TextWrapping = [System.Windows.TextWrapping]::Wrap
    $tipStack.Children.Add($tipBody) | Out-Null

    $tip.Content = $tipStack
    $Control.ToolTip = $tip

    [System.Windows.Controls.ToolTipService]::SetInitialShowDelay($Control, 150)
    [System.Windows.Controls.ToolTipService]::SetShowDuration($Control, 60000)
    [System.Windows.Controls.ToolTipService]::SetBetweenShowDelay($Control, 0)

    if ($null -ne $script:OptionsToolTips) {
        $script:OptionsToolTips.Add($tip)
    }
}

function Get-VerifiedRclonePath {
    $r = Find-RcloneBinary
    if ($r -and (Test-Path -LiteralPath $r -PathType Leaf)) {
        return $r
    }
    return $null
}

function Get-WpfBitmapImage([string]$Path) {
    $cacheKey = [System.IO.Path]::GetFullPath($Path)
    if ($script:BitmapImageCache.ContainsKey($cacheKey)) {
        return $script:BitmapImageCache[$cacheKey]
    }
    if (Test-Path -LiteralPath $Path -PathType Leaf) {
        try {
            $bmp = [System.Windows.Media.Imaging.BitmapImage]::new()
            $bmp.BeginInit()
            $bmp.UriSource = [System.Uri]::new((Resolve-Path $Path).Path)
            $bmp.CacheOption = [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad
            $bmp.EndInit()
            $bmp.Freeze()
            $script:BitmapImageCache[$cacheKey] = $bmp
            return $bmp
        } catch { }
    }
    return $null
}

function Get-AppNotifyIcon([string]$Path) {
    if ($Path -and $Path.EndsWith('.ico', [System.StringComparison]::OrdinalIgnoreCase) -and (Test-Path -LiteralPath $Path -PathType Leaf)) {
        try {
            return [System.Drawing.Icon]::new($Path)
        } catch { }
    }
    $bitmap = $null
    $iconHandle = [IntPtr]::Zero
    try {
        $bitmap = [System.Drawing.Bitmap]::new($Path)
        $iconHandle = $bitmap.GetHicon()
        return [System.Drawing.Icon]::FromHandle($iconHandle).Clone()
    } finally {
        if ($iconHandle -ne [IntPtr]::Zero) {
            [NSCloudDrive.Win32]::DestroyIcon($iconHandle) | Out-Null
        }
        if ($bitmap) { $bitmap.Dispose() }
    }
}

function Dispose-AppNotifyIcon {
    if ($script:CustomNotifyIcon) {
        $script:CustomNotifyIcon.Dispose()
        $script:CustomNotifyIcon = $null
    }
}

function Start-ExplorerWindow([string]$Path) {
    if ([string]::IsNullOrWhiteSpace($Path)) { return }
    try {
        $clean = $Path.Trim().Trim('"')
        [System.Diagnostics.Process]::Start('explorer.exe', "`"$clean`"") | Out-Null
    } catch { }
}

# ==============================================================================
# SHARED MULTI-THEME PALETTE RESOLVER (src/themes/registry.json)
# ==============================================================================
function Get-MainThemePalette([string]$ThemeName) {
    $resolved = Resolve-AppTheme $ThemeName
    if (Get-Command 'Get-DesktopThemePalette' -ErrorAction SilentlyContinue) {
        $regPal = Get-DesktopThemePalette -ThemeName $resolved
        if ($regPal -and $regPal.ContainsKey('WindowBg')) {
            return $regPal
        }
    }
    switch ($resolved) {
        'PureBlack' {
            return @{
                Name = 'PureBlack'
                WindowBg = '#000000'
                SidebarBg = '#080808'
                SidebarBorder = '#18181A'
                CardBg = '#0E0E10'
                CardBorder = '#22242A'
                TextPrimary = '#FFFFFF'
                TextSecondary = '#9E9E9E'
                TextMuted = '#6B7280'
                InputBg = '#141518'
                InputBorder = '#2D3039'
                ButtonBg = '#1A1B20'
                ButtonBorder = '#2E323D'
                Accent = '#22C55E'
                Danger = '#DC2626'
                PillConnected = '#60A5FA'
                PillMounted = '#4ADE80'
                PillWarning = '#FBBF24'
                NavActiveBg = '#18181C'
                NavInactiveForeground = '#949BA4'
            }
        }
        'Translucent' {
            return @{
                Name = 'Translucent'
                WindowBg = '#13161CE6'
                # Softer fill used only when a real acrylic backdrop is active,
                # so the Windows-composed blur shows through the window surface.
                WindowGlassBg = '#161B2A35'
                SidebarGlassBg = '#10141A75'
                CardGlassBg = '#161B2A88'
                SidebarBg = '#0E1117D8'
                SidebarBorder = '#1E2433C0'
                CardBg = '#1A1E29CC'
                CardBorder = '#2B3345B0'
                TextPrimary = '#FFFFFF'
                TextSecondary = '#94A3B8'
                TextMuted = '#64748B'
                InputBg = '#1E2330CC'
                InputBorder = '#374151B0'
                ButtonBg = '#222838D0'
                ButtonBorder = '#3A445CB0'
                Accent = '#22C55E'
                Danger = '#DC2626'
                PillConnected = '#60A5FA'
                PillMounted = '#4ADE80'
                PillWarning = '#FBBF24'
                NavActiveBg = '#222838E0'
                NavInactiveForeground = '#94A3B8'
            }
        }
        'PureWhite' {
            return @{
                Name = 'PureWhite'
                WindowBg = '#F8FAFC'
                SidebarBg = '#F1F5F9'
                SidebarBorder = '#E2E8F0'
                CardBg = '#FFFFFF'
                CardBorder = '#E2E8F0'
                TextPrimary = '#0F172A'
                TextSecondary = '#475569'
                TextMuted = '#94A3B8'
                InputBg = '#FFFFFF'
                InputBorder = '#CBD5E1'
                ButtonBg = '#F1F5F9'
                ButtonBorder = '#CBD5E1'
                Accent = '#16A34A'
                Danger = '#DC2626'
                PillConnected = '#2563EB'
                PillMounted = '#16A34A'
                PillWarning = '#D97706'
                NavActiveBg = '#E2E8F0'
                NavInactiveForeground = '#64748B'
            }
        }
        default {
            return (Get-MainThemePalette 'PureBlack')
        }
    }
}

$script:Palette = Get-MainThemePalette $script:Settings.Theme

function New-AccountDiskIcon([string]$ProviderId) {
    $container = [System.Windows.Controls.Grid]::new()
    $container.Width = 50
    $container.Height = 50
    $container.Margin = [System.Windows.Thickness]::new(0, 0, 14, 0)
    $container.VerticalAlignment = 'Center'

    # Hard drive base graphic
    $hdPath = Join-Path $PSScriptRoot '..\assets\logos\harddrive.png'
    $hdBmp = Get-WpfBitmapImage $hdPath
    if ($hdBmp) {
        $hdImg = [System.Windows.Controls.Image]::new()
        $hdImg.Source = $hdBmp
        $hdImg.Width = 44
        $hdImg.Height = 44
        $hdImg.HorizontalAlignment = 'Left'
        $hdImg.VerticalAlignment = 'Top'
        $container.Children.Add($hdImg) | Out-Null
    } else {
        $fallback = [System.Windows.Controls.Border]::new()
        $fallback.Width = 42; $fallback.Height = 42
        $fallback.CornerRadius = [System.Windows.CornerRadius]::new(6)
        $fallback.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#2B2D31')
        $fallbackTxt = New-Label 'DRV' 11 '#949BA4' $true
        $fallbackTxt.HorizontalAlignment = 'Center'; $fallbackTxt.VerticalAlignment = 'Center'
        $fallback.Child = $fallbackTxt
        $container.Children.Add($fallback) | Out-Null
    }

    # Overlay badge in lower right
    $provLogoPath = switch ([string]$ProviderId) {
        'gdrive' { Join-Path $PSScriptRoot '..\assets\logos\googledrive.png'; break }
        'terabox' { Join-Path $PSScriptRoot '..\assets\logos\terabox.png'; break }
        'vps' { Join-Path $PSScriptRoot '..\assets\logos\vps.png'; break }
        'proton' { Join-Path $PSScriptRoot '..\assets\logos\protondrive.png'; break }
        'mega' { Join-Path $PSScriptRoot '..\assets\logos\mega.png'; break }
        's3' { Join-Path $PSScriptRoot '..\assets\logos\s3.png'; break }
        default { $null }
    }
    $provBmp = if ($provLogoPath) { Get-WpfBitmapImage $provLogoPath } else { $null }
    if ($provBmp) {
        $badgeBorder = [System.Windows.Controls.Border]::new()
        $badgeBorder.Width = 22
        $badgeBorder.Height = 22
        $badgeBorder.CornerRadius = [System.Windows.CornerRadius]::new(11)
        $badgeBorder.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#18191C')
        $badgeBorder.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#383A40')
        $badgeBorder.BorderThickness = [System.Windows.Thickness]::new(1.5)
        $badgeBorder.HorizontalAlignment = 'Right'
        $badgeBorder.VerticalAlignment = 'Bottom'

        $badgeImg = [System.Windows.Controls.Image]::new()
        $badgeImg.Source = $provBmp
        $badgeImg.Width = 14
        $badgeImg.Height = 14
        $badgeImg.Margin = [System.Windows.Thickness]::new(2)
        $badgeBorder.Child = $badgeImg
        $container.Children.Add($badgeBorder) | Out-Null
    }

    return $container
}

# ==============================================================================
# MAIN WINDOW INITIALIZATION
# ==============================================================================
$script:CardDragState = [hashtable]::Synchronized(@{
    StartPoint   = $null
    DraggedAccId = ''
    DraggedCard  = $null
    TargetAccId  = ''
    TargetCard   = $null
    DropPosition = 'None'
    IsDragging   = $false
})

$window = [System.Windows.Window]::new()
$window.Title = 'NS Cloud Drive - Developed by NABORAJ SARKAR'
$window.Width = 860
$window.Height = 580
$window.MinWidth = 760
$window.MinHeight = 480
$window.WindowStartupLocation = 'CenterScreen'
$window.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.WindowBg)
$window.FontFamily = 'Segoe UI'

$window.Add_PreviewKeyDown({
    param($s, $e)
    if ($e.Key -eq [System.Windows.Input.Key]::Escape -and $script:CardDragState -and ($script:CardDragState.IsDragging -or $script:CardDragState.DraggedAccId)) {
        if ($script:CardDragState.DraggedCard -and ($script:CardDragState.DraggedCard -is [System.Windows.FrameworkElement])) {
            $script:CardDragState.DraggedCard.Cursor = $null
        }
        [System.Windows.Input.Mouse]::Capture($null) | Out-Null
        if ($accountsStack) {
            $cb = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBorder)
            $t1 = [System.Windows.Thickness]::new(1)
            foreach ($child in $accountsStack.Children) {
                if ($child -is [System.Windows.Controls.Border]) {
                    $child.Opacity = 1.0
                    $child.BorderBrush = $cb
                    $child.BorderThickness = $t1
                }
            }
        }
        $script:CardDragState.IsDragging = $false
        $script:CardDragState.StartPoint = $null
        $script:CardDragState.DraggedAccId = ''
        $script:CardDragState.TargetAccId = ''
        $script:CardDragState.TargetCard = $null
        $script:CardDragState.DraggedCard = $null
        $script:CardDragState.DropPosition = 'None'
        $e.Handled = $true
    }
})

# App window icon
$appLogoPath = Join-Path $PSScriptRoot '..\assets\logos\clouddrive.png'
$appIcoPath = Join-Path $PSScriptRoot '..\assets\logos\clouddrive.ico'
if (Test-Path -LiteralPath $appLogoPath -PathType Leaf) {
    try {
        $window.Icon = Get-WpfBitmapImage $appLogoPath
    } catch { }
} elseif (Test-Path -LiteralPath $appIcoPath -PathType Leaf) {
    try {
        $window.Icon = [System.Windows.Media.Imaging.BitmapFrame]::Create([System.Uri]::new((Resolve-Path $appIcoPath).Path))
    } catch { }
}

# Main Layout Grid: Left Sidebar (Column 0), Content Area (Column 1)
$rootGrid = [System.Windows.Controls.Grid]::new()
$colSidebar = [System.Windows.Controls.ColumnDefinition]::new()
$colSidebar.Width = [System.Windows.GridLength]::new(66)
$colMain = [System.Windows.Controls.ColumnDefinition]::new()
$colMain.Width = [System.Windows.GridLength]::new(1, [System.Windows.GridUnitType]::Star)
$rootGrid.ColumnDefinitions.Add($colSidebar)
$rootGrid.ColumnDefinitions.Add($colMain)
$window.Content = $rootGrid

# ==============================================================================
# LEFT NAVIGATION SIDEBAR (Air Live Drive Style)
# ==============================================================================
$sidebar = [System.Windows.Controls.Border]::new()
$sidebar.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.SidebarBg)
$sidebar.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.SidebarBorder)
$sidebar.BorderThickness = [System.Windows.Thickness]::new(0, 0, 1, 0)
[System.Windows.Controls.Grid]::SetColumn($sidebar, 0)
$rootGrid.Children.Add($sidebar) | Out-Null

$sidebarDock = [System.Windows.Controls.DockPanel]::new()
$sidebarDock.LastChildFill = $false
$sidebar.Child = $sidebarDock

$navTopStack = [System.Windows.Controls.StackPanel]::new()
[System.Windows.Controls.DockPanel]::SetDock($navTopStack, 'Top')
$sidebarDock.Children.Add($navTopStack) | Out-Null

function New-NavButton([string]$Glyph, [string]$Text, [bool]$IsActive = $false) {
    $btn = [System.Windows.Controls.Button]::new()
    $btn.Width = 58
    $btn.Height = 54
    $btn.Margin = [System.Windows.Thickness]::new(4, 6, 4, 2)
    $btn.BorderThickness = [System.Windows.Thickness]::new(0)
    $btn.Cursor = [System.Windows.Input.Cursors]::Hand

    $stack = [System.Windows.Controls.StackPanel]::new()
    $stack.HorizontalAlignment = 'Center'
    $stack.VerticalAlignment = 'Center'

    $ico = [System.Windows.Controls.TextBlock]::new()
    $ico.Text = $Glyph
    $ico.FontFamily = 'Segoe UI Symbol, Segoe UI'
    $ico.FontSize = 18
    $ico.HorizontalAlignment = 'Center'

    $lbl = [System.Windows.Controls.TextBlock]::new()
    $lbl.Text = $Text
    $lbl.FontSize = 10
    $lbl.FontWeight = [System.Windows.FontWeights]::SemiBold
    $lbl.HorizontalAlignment = 'Center'
    $lbl.Margin = [System.Windows.Thickness]::new(0, 2, 0, 0)

    $stack.Children.Add($ico) | Out-Null
    $stack.Children.Add($lbl) | Out-Null
    $btn.Content = $stack
    if ($IsActive) {
        $btn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.NavActiveBg)
        $ico.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
        $lbl.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
    } else {
        $btn.Background = [System.Windows.Media.Brushes]::Transparent
        $ico.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.NavInactiveForeground)
        $lbl.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.NavInactiveForeground)
    }

    return @{ Button = $btn; Icon = $ico; Label = $lbl }
}

$navDisksItem = New-NavButton ([string][char]0x2601) 'Disks' $true
$navTopStack.Children.Add($navDisksItem.Button) | Out-Null

$navOptionsItem = New-NavButton ([string][char]0x2699) 'Options' $false
$navTopStack.Children.Add($navOptionsItem.Button) | Out-Null

$navAnalyticsItem = New-NavButton ([string][char]0x2197) 'Analytics' $false
$navTopStack.Children.Add($navAnalyticsItem.Button) | Out-Null

$navLeaderboardItem = New-NavButton ([string][char]0x2605) 'Leaderboard' $false
$navTopStack.Children.Add($navLeaderboardItem.Button) | Out-Null

$navLogsItem = New-NavButton ([string][char]0x2261) 'Logs' $false
$navTopStack.Children.Add($navLogsItem.Button) | Out-Null

$navHelpItem = New-NavButton '?' 'Help' $false
[System.Windows.Controls.DockPanel]::SetDock($navHelpItem.Button, 'Bottom')
$navHelpItem.Button.Margin = [System.Windows.Thickness]::new(4, 0, 4, 12)
$sidebarDock.Children.Add($navHelpItem.Button) | Out-Null

# ==============================================================================
# MAIN CONTENT AREA (Disks View vs Options View vs Help View)
# ==============================================================================
$mainArea = [System.Windows.Controls.Grid]::new()
[System.Windows.Controls.Grid]::SetColumn($mainArea, 1)
$rootGrid.Children.Add($mainArea) | Out-Null

# ------------------------------------------------------------------------------
# 1. DISKS VIEW (Default)
# ------------------------------------------------------------------------------
$disksView = [System.Windows.Controls.DockPanel]::new()
$disksView.Margin = [System.Windows.Thickness]::new(18, 16, 18, 16)
$disksView.LastChildFill = $true
$mainArea.Children.Add($disksView) | Out-Null

# Top Toolbar in Disks View
$toolbar = [System.Windows.Controls.DockPanel]::new()
[System.Windows.Controls.DockPanel]::SetDock($toolbar, 'Top')
$toolbar.Margin = [System.Windows.Thickness]::new(0, 0, 0, 16)
$disksView.Children.Add($toolbar) | Out-Null

# Right side of toolbar: Transfers and Refresh buttons
$rightToolbar = [System.Windows.Controls.StackPanel]::new()
$rightToolbar.Orientation = 'Horizontal'
[System.Windows.Controls.DockPanel]::SetDock($rightToolbar, 'Right')
$toolbar.Children.Add($rightToolbar) | Out-Null

function Export-CompanionAccountsMetadata {
    param([string]$OutputPath = '')
    $dataDir = Get-CompanionDataDirectory
    $stateDir = Join-Path $dataDir 'state'
    if (-not (Test-Path -LiteralPath $stateDir)) { [void](New-Item -ItemType Directory -Path $stateDir -Force) }
    $accJsonPath = if (-not [string]::IsNullOrWhiteSpace($OutputPath)) { $OutputPath } else { Join-Path $stateDir 'companion-accounts.json' }
    $accExport = @()
    if (Get-Command Get-CloudAccounts -ErrorAction SilentlyContinue) {
        foreach ($ca in @(Get-CloudAccounts)) {
            $id = [string](Get-SafeProperty $ca 'Id' '')
            if ([string]::IsNullOrWhiteSpace($id)) { continue }
            $prov = [string](Get-SafeProperty $ca 'ProviderId' 'cloud')
            $name = [string](Get-SafeProperty $ca 'DisplayName' $id)
            $dl = [string](Get-SafeProperty $ca 'DriveLetter' '')
            $mpProp = [string](Get-SafeProperty $ca 'MountPoint' '')
            $mp = ''
            if (-not [string]::IsNullOrWhiteSpace($mpProp)) {
                $mp = $mpProp
            } elseif (-not [string]::IsNullOrWhiteSpace($dl)) {
                $cleanDl = $dl.Trim().TrimEnd('\').TrimEnd(':')
                if ($cleanDl.Length -eq 1) { $mp = "${cleanDl}:\" }
            }
            $totalB = [int64]0; $usedB = [int64]0; $freeB = [int64]0
            if (-not [string]::IsNullOrWhiteSpace($mp) -and $mp -match '^[A-Za-z]:\\?$') {
                try {
                    if (Test-Path -LiteralPath $mp) {
                        $di = [System.IO.DriveInfo]::new($mp.Substring(0, 1))
                        if ($di.IsReady) {
                            $totalB = [int64]$di.TotalSize
                            $freeB = [int64]$di.AvailableFreeSpace
                            $usedB = [int64]([Math]::Max([int64]0, $totalB - $freeB))
                        }
                    }
                } catch { }
            }
            $accExport += [ordered]@{
                Id = $id
                ProviderId = $prov
                DisplayName = $name
                MountPoint = $mp
                TotalBytes = $totalB
                UsedBytes = $usedB
                FreeBytes = $freeB
            }
        }
    }
    [System.IO.File]::WriteAllText($accJsonPath, (ConvertTo-Json -InputObject $accExport -Depth 4), [System.Text.UTF8Encoding]::new($false))
    return $accJsonPath
}

function Get-CompanionE2EESyncBundle {
    # Builds an in-memory-only bundle of cloud accounts + credentials for one-time X25519+AES-256-GCM transfer.
    # NEVER written to disk and NEVER logged.
    $bundleAccounts = @()
    if (-not (Get-Command Get-CloudAccounts -ErrorAction SilentlyContinue)) {
        return @{ accounts = @() }
    }
    foreach ($ca in @(Get-CloudAccounts)) {
        $id = [string](Get-SafeProperty $ca 'Id' '')
        if ([string]::IsNullOrWhiteSpace($id)) { continue }
        $prov = [string](Get-SafeProperty $ca 'ProviderId' 'cloud')
        $name = [string](Get-SafeProperty $ca 'DisplayName' $id)
        $dl = [string](Get-SafeProperty $ca 'DriveLetter' '')
        $mp = if (-not [string]::IsNullOrWhiteSpace($dl)) { ($dl.Trim().TrimEnd('\').TrimEnd(':') + ':\') } else { '' }
        $totalB = [int64]0; $usedB = [int64]0; $freeB = [int64]0
        if (-not [string]::IsNullOrWhiteSpace($mp) -and $mp -match '^[A-Za-z]:\\?$') {
            try {
                if (Test-Path -LiteralPath $mp) {
                    $di = [System.IO.DriveInfo]::new($mp.Substring(0, 1))
                    if ($di.IsReady) {
                        $totalB = [int64]$di.TotalSize
                        $freeB = [int64]$di.AvailableFreeSpace
                        $usedB = [int64]([Math]::Max([int64]0, $totalB - $freeB))
                    }
                }
            } catch { }
        }
        $credPayload = $null
        if ($prov -eq 'gdrive' -and (Get-Command Get-GoogleDriveStoredTokens -ErrorAction SilentlyContinue)) {
            $gt = Get-GoogleDriveStoredTokens -AccountId $id
            if ($gt) {
                $at = [string](Get-SafeProperty $gt 'access_token' '')
                if (-not [string]::IsNullOrWhiteSpace($at)) {
                    $credPayload = [ordered]@{
                        kind = 'gdrive'
                        accessToken = $at
                        refreshToken = [string](Get-SafeProperty $gt 'refresh_token' '')
                        clientId = [string](Get-SafeProperty $gt 'client_id' '')
                    }
                }
            }
        } elseif ($prov -eq 'terabox' -and (Get-Command Get-TeraBoxStoredSession -ErrorAction SilentlyContinue)) {
            $tb = Get-TeraBoxStoredSession -AccountId $id
            if ($tb) {
                $ck = [string](Get-SafeProperty $tb 'Secret' '')
                if (-not [string]::IsNullOrWhiteSpace($ck)) {
                    $baseU = [string](Get-SafeProperty $tb 'BaseUrl' 'https://www.terabox.com')
                    if ([string]::IsNullOrWhiteSpace($baseU)) { $baseU = 'https://www.terabox.com' }
                    $credPayload = [ordered]@{
                        kind = 'terabox'
                        cookie = $ck
                        jsToken = [string](Get-SafeProperty $tb 'JsToken' '')
                        baseUrl = $baseU
                    }
                }
            }
        }
        $entry = [ordered]@{
            Id = $id
            ProviderId = $prov
            DisplayName = $name
            MountPoint = $mp
            TotalBytes = $totalB
            UsedBytes = $usedB
            FreeBytes = $freeB
        }
        if ($null -ne $credPayload) { $entry['credential'] = $credPayload }
        $bundleAccounts += $entry
    }
    return @{ accounts = $bundleAccounts; ttlSeconds = 300 }
}

$script:ActiveModalOpen = $false

function Show-PairMobileDeviceModal([System.Windows.Window]$Owner = $null) {
    $script:ActiveModalOpen = $true
    try {
    $mp = Get-ModalThemePalette $script:Settings.Theme
    $dlg = [System.Windows.Window]::new()
    $dlg.Title = 'Pair Mobile Device - NS Cloud Drive'
    $dlg.Width = 580
    $dlg.Height = 760
    $dlg.WindowStartupLocation = 'CenterOwner'
    if ($Owner) { $dlg.Owner = $Owner }
    $dlg.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($mp.Background)
    $dlg.ResizeMode = 'CanMinimize'

    $scroll = [System.Windows.Controls.ScrollViewer]::new()
    $scroll.VerticalScrollBarVisibility = 'Auto'
    $dlg.Content = $scroll

    $stack = [System.Windows.Controls.StackPanel]::new()
    $stack.Margin = [System.Windows.Thickness]::new(22)
    $scroll.Content = $stack

    $titleLbl = New-Label 'Pair Mobile Device' 18 $mp.TextPrimary $true
    $stack.Children.Add($titleLbl) | Out-Null
    $subLbl = New-Label 'Scan the live QR code with the NS Cloud Drive Android app (no PIN needed on scan!) or enter the highlighted 8-letter code. Every connection requires clicking Allow below.' 11 $mp.TextMuted
    $subLbl.Margin = [System.Windows.Thickness]::new(0, 4, 0, 12)
    $subLbl.TextWrapping = 'Wrap'
    $stack.Children.Add($subLbl) | Out-Null

    # Prominent top-level Pending Approval Banner (vibrant red alert border + green Allow + red Deny!)
    $approvalBanner = [System.Windows.Controls.Border]::new()
    $approvalBanner.Visibility = 'Collapsed'
    $approvalBanner.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#450A0A')
    $approvalBanner.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#EF4444')
    $approvalBanner.BorderThickness = [System.Windows.Thickness]::new(2)
    $approvalBanner.CornerRadius = [System.Windows.CornerRadius]::new(10)
    $approvalBanner.Padding = [System.Windows.Thickness]::new(14)
    $approvalBanner.Margin = [System.Windows.Thickness]::new(0, 0, 0, 12)
    $approvalStack = [System.Windows.Controls.StackPanel]::new()
    $approvalBanner.Child = $approvalStack
    $approvalBadge = New-Label 'ACTION REQUIRED - INCOMING PAIRING REQUEST' 10 '#FCA5A5' $true
    $approvalBadge.Margin = [System.Windows.Thickness]::new(0, 0, 0, 3)
    $approvalText = New-Label 'Incoming pairing request' 13 '#FFFFFF' $true
    $approvalText.TextWrapping = 'Wrap'
    $approvalBtns = [System.Windows.Controls.StackPanel]::new()
    $approvalBtns.Orientation = 'Horizontal'
    $approvalBtns.Margin = [System.Windows.Thickness]::new(0, 10, 0, 0)
    $allowPairBtn = [System.Windows.Controls.Button]::new()
    $allowPairBtn.Content = 'Allow Device'
    $allowPairBtn.FontWeight = 'Bold'
    $allowPairBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#10B981')
    $allowPairBtn.Foreground = [System.Windows.Media.Brushes]::White
    $allowPairBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#6EE7B7')
    $allowPairBtn.BorderThickness = [System.Windows.Thickness]::new(1)
    $allowPairBtn.Padding = [System.Windows.Thickness]::new(18, 7, 18, 7)
    $allowPairBtn.Margin = [System.Windows.Thickness]::new(0, 0, 10, 0)
    $denyPairBtn = [System.Windows.Controls.Button]::new()
    $denyPairBtn.Content = 'Deny'
    $denyPairBtn.FontWeight = 'Bold'
    $denyPairBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#EF4444')
    $denyPairBtn.Foreground = [System.Windows.Media.Brushes]::White
    $denyPairBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#FCA5A5')
    $denyPairBtn.Padding = [System.Windows.Thickness]::new(14, 7, 14, 7)
    $approvalBtns.Children.Add($allowPairBtn) | Out-Null
    $approvalBtns.Children.Add($denyPairBtn) | Out-Null
    $approvalStack.Children.Add($approvalBadge) | Out-Null
    $approvalStack.Children.Add($approvalText) | Out-Null
    $approvalStack.Children.Add($approvalBtns) | Out-Null
    $stack.Children.Add($approvalBanner) | Out-Null

    # Highlighted Section Tabs Bar
    $pairTabsBar = [System.Windows.Controls.Border]::new()
    $pairTabsBar.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($mp.CardBg)
    $pairTabsBar.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($mp.CardBorder)
    $pairTabsBar.BorderThickness = [System.Windows.Thickness]::new(1)
    $pairTabsBar.CornerRadius = [System.Windows.CornerRadius]::new(9)
    $pairTabsBar.Padding = [System.Windows.Thickness]::new(4)
    $pairTabsBar.Margin = [System.Windows.Thickness]::new(0, 0, 0, 12)
    $pairTabsGrid = [System.Windows.Controls.Primitives.UniformGrid]::new()
    $pairTabsGrid.Columns = 3
    $pairTabsBar.Child = $pairTabsGrid
    $tabPairBtn = [System.Windows.Controls.Button]::new()
    $tabPairBtn.Content = 'Pair (QR / Code)'
    $tabPairBtn.FontWeight = 'SemiBold'
    $tabPairBtn.Padding = [System.Windows.Thickness]::new(8, 6, 8, 6)
    $tabPairBtn.Margin = [System.Windows.Thickness]::new(0, 0, 4, 0)
    $tabFoldersBtn = [System.Windows.Controls.Button]::new()
    $tabFoldersBtn.Content = 'Access & Folders'
    $tabFoldersBtn.FontWeight = 'SemiBold'
    $tabFoldersBtn.Padding = [System.Windows.Thickness]::new(8, 6, 8, 6)
    $tabFoldersBtn.Margin = [System.Windows.Thickness]::new(2, 0, 2, 0)
    $tabDevicesBtn = [System.Windows.Controls.Button]::new()
    $tabDevicesBtn.Content = 'Paired Devices'
    $tabDevicesBtn.FontWeight = 'SemiBold'
    $tabDevicesBtn.Padding = [System.Windows.Thickness]::new(8, 6, 8, 6)
    $tabDevicesBtn.Margin = [System.Windows.Thickness]::new(4, 0, 0, 0)
    $pairTabsGrid.Children.Add($tabPairBtn) | Out-Null
    $pairTabsGrid.Children.Add($tabFoldersBtn) | Out-Null
    $pairTabsGrid.Children.Add($tabDevicesBtn) | Out-Null
    $stack.Children.Add($pairTabsBar) | Out-Null

    $panelPair = [System.Windows.Controls.StackPanel]::new()
    $panelFolders = [System.Windows.Controls.StackPanel]::new()
    $panelFolders.Visibility = 'Collapsed'
    $panelDevices = [System.Windows.Controls.StackPanel]::new()
    $panelDevices.Visibility = 'Collapsed'
    $stack.Children.Add($panelPair) | Out-Null
    $stack.Children.Add($panelFolders) | Out-Null
    $stack.Children.Add($panelDevices) | Out-Null

    $accentBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#2563EB')
    $accentBorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#60A5FA')
    $inactiveTabBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($mp.InputBg)
    $inactiveTabBorder = [System.Windows.Media.BrushConverter]::new().ConvertFromString($mp.CardBorder)
    $inactiveTabFg = [System.Windows.Media.BrushConverter]::new().ConvertFromString($mp.TextPrimary)

    $setActivePairTab = {
        param([string]$Which)
        $panelPair.Visibility = if ($Which -eq 'pair') { 'Visible' } else { 'Collapsed' }
        $panelFolders.Visibility = if ($Which -eq 'folders') { 'Visible' } else { 'Collapsed' }
        $panelDevices.Visibility = if ($Which -eq 'devices') { 'Visible' } else { 'Collapsed' }
        foreach ($entry in @(
            @{ Btn = $tabPairBtn; Key = 'pair' },
            @{ Btn = $tabFoldersBtn; Key = 'folders' },
            @{ Btn = $tabDevicesBtn; Key = 'devices' }
        )) {
            $isActive = ($entry.Key -eq $Which)
            $entry.Btn.Background = if ($isActive) { $accentBrush } else { $inactiveTabBrush }
            $entry.Btn.BorderBrush = if ($isActive) { $accentBorderBrush } else { $inactiveTabBorder }
            $entry.Btn.Foreground = if ($isActive) { [System.Windows.Media.Brushes]::White } else { $inactiveTabFg }
        }
    }
    $tabPairBtn.Add_Click({ & $setActivePairTab 'pair' })
    $tabFoldersBtn.Add_Click({ & $setActivePairTab 'folders' })
    $tabDevicesBtn.Add_Click({ & $setActivePairTab 'devices' })
    & $setActivePairTab 'pair'

    $pcNameRow = [System.Windows.Controls.DockPanel]::new()
    $pcNameRow.Margin = [System.Windows.Thickness]::new(0, 0, 0, 8)
    $pcNameLbl = New-Label 'PC Name:' 12 $mp.TextPrimary $true
    $pcNameLbl.VerticalAlignment = 'Center'
    $pcNameLbl.Margin = [System.Windows.Thickness]::new(0, 0, 10, 0)
    [System.Windows.Controls.DockPanel]::SetDock($pcNameLbl, 'Left')
    $pcNameBox = [System.Windows.Controls.TextBox]::new()
    $defaultPcName = if ($script:Settings.Contains('CompanionPcName') -and -not [string]::IsNullOrWhiteSpace([string]$script:Settings.CompanionPcName)) { [string]$script:Settings.CompanionPcName } else { [string]$env:COMPUTERNAME }
    if ([string]::IsNullOrWhiteSpace($defaultPcName)) { $defaultPcName = 'Desktop PC' }
    $pcNameBox.Text = $defaultPcName
    $pcNameBox.Padding = [System.Windows.Thickness]::new(8, 4, 8, 4)
    $pcNameBox.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($mp.InputBg)
    $pcNameBox.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($mp.InputText)
    $pcNameBox.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($mp.InputBorder)
    $pcNameRow.Children.Add($pcNameLbl) | Out-Null
    $pcNameRow.Children.Add($pcNameBox) | Out-Null
    $panelPair.Children.Add($pcNameRow) | Out-Null

    $enableChk = [System.Windows.Controls.CheckBox]::new()
    $enableChk.Content = 'Keep Companion API running after closing this window'
    $enableChk.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($mp.TextPrimary)
    $enableChk.IsChecked = if ($script:Settings.Contains('CompanionEnabled')) { [bool]$script:Settings.CompanionEnabled } else { $true }
    $enableChk.Margin = [System.Windows.Thickness]::new(0, 0, 0, 6)
    $panelFolders.Children.Add($enableChk) | Out-Null

    $fullAccessChk = [System.Windows.Controls.CheckBox]::new()
    $fullAccessChk.Content = 'Share all local drives (Full System Access; credentials and .ssh stay blocked)'
    $fullAccessChk.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($mp.TextPrimary)
    $fullAccessChk.IsChecked = if ($script:Settings.Contains('CompanionFullAccess')) { [bool]$script:Settings.CompanionFullAccess } else { $false }
    $fullAccessChk.Margin = [System.Windows.Thickness]::new(0, 0, 0, 6)
    $panelFolders.Children.Add($fullAccessChk) | Out-Null

    $allowCtrlChk = [System.Windows.Controls.CheckBox]::new()
    $allowCtrlChk.Content = 'Allow mobile to Connect, Disconnect, Pause, and Resume cloud drives'
    $allowCtrlChk.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#10B981')
    $allowCtrlChk.FontWeight = 'SemiBold'
    $allowCtrlChk.IsChecked = if ($script:Settings.Contains('CompanionAllowDriveControl')) { [bool]$script:Settings.CompanionAllowDriveControl } else { $true }
    $allowCtrlChk.Margin = [System.Windows.Thickness]::new(0, 0, 0, 6)
    $panelFolders.Children.Add($allowCtrlChk) | Out-Null

    $syncKeysChk = [System.Windows.Controls.CheckBox]::new()
    $syncKeysChk.Content = 'Sync cloud keys (E2EE) so phone keeps Google Drive & TeraBox when PC is off'
    $syncKeysChk.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#60A5FA')
    $syncKeysChk.FontWeight = 'SemiBold'
    $syncKeysChk.IsChecked = if ($script:Settings.Contains('CompanionSyncKeysEnabled')) { [bool]$script:Settings.CompanionSyncKeysEnabled } else { $true }
    $syncKeysChk.Margin = [System.Windows.Thickness]::new(0, 0, 0, 10)
    $panelFolders.Children.Add($syncKeysChk) | Out-Null

    $foldersTitle = New-Label 'Additional Allowlisted Folders' 12 $mp.TextPrimary $true
    $foldersTitle.Margin = [System.Windows.Thickness]::new(0, 2, 0, 4)
    $panelFolders.Children.Add($foldersTitle) | Out-Null

    $foldersList = [System.Windows.Controls.ListBox]::new()
    $foldersList.Height = 140
    $foldersList.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($mp.InputBg)
    $foldersList.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($mp.InputBorder)
    $foldersList.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($mp.InputText)
    foreach ($af in @($script:Settings.CompanionAllowedFolders)) {
        if (-not [string]::IsNullOrWhiteSpace([string]$af)) { [void]$foldersList.Items.Add([string]$af) }
    }
    $panelFolders.Children.Add($foldersList) | Out-Null

    $folderBtns = [System.Windows.Controls.StackPanel]::new()
    $folderBtns.Orientation = 'Horizontal'
    $folderBtns.Margin = [System.Windows.Thickness]::new(0, 8, 0, 10)
    $addFolderBtn = [System.Windows.Controls.Button]::new()
    $addFolderBtn.Content = '+ Add Folder'
    $addFolderBtn.Padding = [System.Windows.Thickness]::new(12, 5, 12, 5)
    $addFolderBtn.Margin = [System.Windows.Thickness]::new(0, 0, 8, 0)
    $addFolderBtn.Add_Click({
        $fbd = [System.Windows.Forms.FolderBrowserDialog]::new()
        $fbd.Description = 'Select a local PC folder to share with paired mobile devices'
        if ($fbd.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
            if (-not (Test-CompanionAllowedFolderSafe -FolderPath $fbd.SelectedPath)) {
                [System.Windows.MessageBox]::Show('That folder is blocked for security (system, .ssh, or NS Cloud Drive credential directory).', 'Folder Blocked', [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Warning) | Out-Null
                return
            }
            if ($foldersList.Items -notcontains $fbd.SelectedPath) {
                [void]$foldersList.Items.Add($fbd.SelectedPath)
                $script:Settings['CompanionAllowedFolders'] = @($foldersList.Items | ForEach-Object { [string]$_ })
                Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
            }
        }
    })
    $remFolderBtn = [System.Windows.Controls.Button]::new()
    $remFolderBtn.Content = 'Remove Selected'
    $remFolderBtn.Padding = [System.Windows.Thickness]::new(12, 5, 12, 5)
    $remFolderBtn.Add_Click({
        if ($foldersList.SelectedItem) {
            $foldersList.Items.Remove($foldersList.SelectedItem)
            $script:Settings['CompanionAllowedFolders'] = @($foldersList.Items | ForEach-Object { [string]$_ })
            Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
        }
    })
    $folderBtns.Children.Add($addFolderBtn) | Out-Null
    $folderBtns.Children.Add($remFolderBtn) | Out-Null
    $panelFolders.Children.Add($folderBtns) | Out-Null

    # Remote access (outside home network): Tailscale detection + optional HTTPS Tunnel URL
    $remoteCard = [System.Windows.Controls.Border]::new()
    $remoteCard.CornerRadius = [System.Windows.CornerRadius]::new(8)
    $remoteCard.Padding = [System.Windows.Thickness]::new(10, 8, 10, 8)
    $remoteCard.Margin = [System.Windows.Thickness]::new(0, 6, 0, 6)
    $remoteCard.BorderThickness = [System.Windows.Thickness]::new(1)
    $remoteCard.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($mp.CardBg)
    $remoteCard.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($mp.CardBorder)
    $remoteStack = [System.Windows.Controls.StackPanel]::new()
    $remoteCard.Child = $remoteStack
    $tsDetected = Get-TailscaleIpv4Address
    $remoteBadgeTxt = if (-not [string]::IsNullOrWhiteSpace($tsDetected)) { "Remote Access: Tailscale Ready ($tsDetected)" } else { 'Remote Access: LAN Only (install Tailscale or add HTTPS Tunnel URL for outside Wi-Fi)' }
    $remoteBadgeColor = if (-not [string]::IsNullOrWhiteSpace($tsDetected)) { '#10B981' } else { '#F59E0B' }
    $remoteHdr = New-Label $remoteBadgeTxt 11 $remoteBadgeColor $true
    $remoteHdr.TextWrapping = 'Wrap'
    $remoteHdr.Margin = [System.Windows.Thickness]::new(0, 0, 0, 6)
    $remoteStack.Children.Add($remoteHdr) | Out-Null
    $tunnelLbl = New-Label 'Optional HTTPS Tunnel URL (e.g. Cloudflare Tunnel / Tailscale Funnel):' 10.5 $mp.TextSecondary
    $tunnelLbl.Margin = [System.Windows.Thickness]::new(0, 0, 0, 3)
    $remoteStack.Children.Add($tunnelLbl) | Out-Null
    $tunnelBox = [System.Windows.Controls.TextBox]::new()
    $tunnelBox.Text = if ($script:Settings.Contains('CompanionTunnelUrl')) { [string]$script:Settings.CompanionTunnelUrl } else { '' }
    $tunnelBox.Padding = [System.Windows.Thickness]::new(8, 4, 8, 4)
    $tunnelBox.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($mp.InputBg)
    $tunnelBox.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($mp.InputText)
    $tunnelBox.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($mp.InputBorder)
    $remoteStack.Children.Add($tunnelBox) | Out-Null
    $panelFolders.Children.Add($remoteCard) | Out-Null

    $pairCard = [System.Windows.Controls.Border]::new()
    $pairCard.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($mp.CardBg)
    $pairCard.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($mp.CardBorder)
    $pairCard.BorderThickness = [System.Windows.Thickness]::new(1)
    $pairCard.CornerRadius = [System.Windows.CornerRadius]::new(10)
    $pairCard.Padding = [System.Windows.Thickness]::new(14)
    $pairCard.Margin = [System.Windows.Thickness]::new(0, 0, 0, 10)
    $pairGrid = [System.Windows.Controls.DockPanel]::new()
    $pairCard.Child = $pairGrid

    $qrBorder = [System.Windows.Controls.Border]::new()
    $qrBorder.Width = 186
    $qrBorder.Height = 186
    $qrBorder.Background = [System.Windows.Media.Brushes]::White
    $qrBorder.CornerRadius = [System.Windows.CornerRadius]::new(8)
    $qrBorder.Margin = [System.Windows.Thickness]::new(0, 0, 14, 0)
    $qrImg = [System.Windows.Controls.Image]::new()
    $qrImg.Stretch = 'Uniform'
    $qrBorder.Child = $qrImg
    [System.Windows.Controls.DockPanel]::SetDock($qrBorder, 'Left')
    $pairGrid.Children.Add($qrBorder) | Out-Null

    $pairInner = [System.Windows.Controls.StackPanel]::new()
    $pairGrid.Children.Add($pairInner) | Out-Null

    # Highlighted 8-Letter Code & 6-Digit PIN Badge Cards
    $badgesGrid = [System.Windows.Controls.Primitives.UniformGrid]::new()
    $badgesGrid.Columns = 2
    $badgesGrid.Margin = [System.Windows.Thickness]::new(0, 0, 0, 8)
    $codeBadge = [System.Windows.Controls.Border]::new()
    $codeBadge.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#0F172A')
    $codeBadge.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#3B82F6')
    $codeBadge.BorderThickness = [System.Windows.Thickness]::new(1.5)
    $codeBadge.CornerRadius = [System.Windows.CornerRadius]::new(8)
    $codeBadge.Padding = [System.Windows.Thickness]::new(10, 7, 10, 7)
    $codeBadge.Margin = [System.Windows.Thickness]::new(0, 0, 4, 0)
    $codeBadgeStack = [System.Windows.Controls.StackPanel]::new()
    $codeBadgeTitle = New-Label '8-LETTER CODE' 9 '#93C5FD' $true
    $codeValLbl = New-Label '----  ----' 16 '#FFFFFF' $true
    $codeValLbl.FontFamily = [System.Windows.Media.FontFamily]::new('Consolas')
    $codeBadgeStack.Children.Add($codeBadgeTitle) | Out-Null
    $codeBadgeStack.Children.Add($codeValLbl) | Out-Null
    $codeBadge.Child = $codeBadgeStack

    $pinBadge = [System.Windows.Controls.Border]::new()
    $pinBadge.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#1C1917')
    $pinBadge.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#F97316')
    $pinBadge.BorderThickness = [System.Windows.Thickness]::new(1.5)
    $pinBadge.CornerRadius = [System.Windows.CornerRadius]::new(8)
    $pinBadge.Padding = [System.Windows.Thickness]::new(10, 7, 10, 7)
    $pinBadge.Margin = [System.Windows.Thickness]::new(4, 0, 0, 0)
    $pinBadgeStack = [System.Windows.Controls.StackPanel]::new()
    $pinBadgeTitle = New-Label '6-DIGIT PIN (FALLBACK)' 9 '#FDBA74' $true
    $pinValLbl = New-Label '------' 16 '#FFFFFF' $true
    $pinValLbl.FontFamily = [System.Windows.Media.FontFamily]::new('Consolas')
    $pinBadgeStack.Children.Add($pinBadgeTitle) | Out-Null
    $pinBadgeStack.Children.Add($pinValLbl) | Out-Null
    $pinBadge.Child = $pinBadgeStack

    $badgesGrid.Children.Add($codeBadge) | Out-Null
    $badgesGrid.Children.Add($pinBadge) | Out-Null
    $pairInner.Children.Add($badgesGrid) | Out-Null

    $pairMetaLbl = New-Label 'Click Start Pairing to launch the live Companion server and generate a scannable QR code + 8-letter code (2-min TTL).' 11 $mp.TextMuted
    $pairMetaLbl.TextWrapping = 'Wrap'
    $pairInner.Children.Add($pairMetaLbl) | Out-Null
    $genPairBtn = [System.Windows.Controls.Button]::new()
    $genPairBtn.Content = 'Start Pairing & Show QR'
    $genPairBtn.FontWeight = 'SemiBold'
    $genPairBtn.Background = $accentBrush
    $genPairBtn.Foreground = [System.Windows.Media.Brushes]::White
    $genPairBtn.Padding = [System.Windows.Thickness]::new(14, 7, 14, 7)
    $genPairBtn.Margin = [System.Windows.Thickness]::new(0, 10, 0, 0)
    $genPairBtn.HorizontalAlignment = 'Left'
    $pairInner.Children.Add($genPairBtn) | Out-Null
    $panelPair.Children.Add($pairCard) | Out-Null

    $pairPollStatusLbl = New-Label 'Waiting to start pairing session...' 10.5 $mp.TextMuted
    $pairPollStatusLbl.TextWrapping = 'Wrap'
    $pairPollStatusLbl.Margin = [System.Windows.Thickness]::new(2, 0, 0, 6)
    $panelPair.Children.Add($pairPollStatusLbl) | Out-Null

    $devTitle = New-Label 'Paired Devices' 12 $mp.TextPrimary $true
    $devTitle.Margin = [System.Windows.Thickness]::new(0, 2, 0, 4)
    $panelDevices.Children.Add($devTitle) | Out-Null
    $devList = [System.Windows.Controls.ListBox]::new()
    $devList.Height = 170
    $devList.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($mp.InputBg)
    $devList.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($mp.InputBorder)
    $devList.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($mp.InputText)
    $refreshPairDevices = {
        $devList.Items.Clear()
        foreach ($d in @(Get-CompanionPairedDevices)) {
            [void]$devList.Items.Add("$($d.Name) [$($d.Mode)] - $($d.Id)")
        }
        $tabDevicesBtn.Content = if ($devList.Items.Count -gt 0) { "Paired Devices ($($devList.Items.Count))" } else { 'Paired Devices' }
        if ($devList.Items.Count -eq 0) { [void]$devList.Items.Add('No paired devices yet.') }
    }
    & $refreshPairDevices
    $panelDevices.Children.Add($devList) | Out-Null

    $devBtnRow = [System.Windows.Controls.DockPanel]::new()
    $devBtnRow.Margin = [System.Windows.Thickness]::new(0, 10, 0, 0)
    $revokeBtn = [System.Windows.Controls.Button]::new()
    $revokeBtn.Content = 'Revoke Selected Device'
    $revokeBtn.FontWeight = 'SemiBold'
    $revokeBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#DC2626')
    $revokeBtn.Foreground = [System.Windows.Media.Brushes]::White
    $revokeBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#FCA5A5')
    $revokeBtn.Padding = [System.Windows.Thickness]::new(12, 6, 12, 6)
    $revokeBtn.Margin = [System.Windows.Thickness]::new(0, 8, 0, 0)
    $revokeBtn.HorizontalAlignment = 'Left'
    $revokeBtn.Add_Click({
        $sel = [string]$devList.SelectedItem
        if ($sel -match ' - ([0-9a-fA-F\-]{36})$') {
            $devId = $Matches[1]
            $srvInfo = Get-CompanionServerInfo
            if ($srvInfo.Running) {
                try { $null = Invoke-CompanionAdminRequest -Method 'DELETE' -Path "/api/v1/devices/$devId" } catch { }
            }
            $null = Remove-CompanionPairedDevice -DeviceId $devId
            & $refreshPairDevices
        }
    })
    $panelDevices.Children.Add($revokeBtn) | Out-Null

    $closePairBtn = [System.Windows.Controls.Button]::new()
    $closePairBtn.Content = 'Close'
    $closePairBtn.Padding = [System.Windows.Thickness]::new(16, 6, 16, 6)
    [System.Windows.Controls.DockPanel]::SetDock($closePairBtn, 'Right')
    $closePairBtn.Add_Click({ $dlg.Close() })
    $devBtnRow.Children.Add($closePairBtn) | Out-Null
    $stack.Children.Add($devBtnRow) | Out-Null

    $modalState = [hashtable]::Synchronized(@{
        PendingId = ''
        LastAlertedId = ''
        ExpiresAt = [DateTime]::MinValue
        QrPath = ''
    })

    $allowPairBtn.Add_Click({
        $pidToApprove = [string]$modalState.PendingId
        if (-not $pidToApprove) { return }
        try {
            if ($syncKeysChk.IsChecked -eq $true) {
                try {
                    $syncBundle = Get-CompanionE2EESyncBundle
                    $null = Invoke-CompanionAdminRequest -Method 'POST' -Path '/api/v1/admin/sync-bundle' -Body $syncBundle
                } catch { }
            }
            $res = Invoke-CompanionAdminRequest -Method 'POST' -Path '/api/v1/pair/approve' -Body @{ pairingId = $pidToApprove }
            $modalState.PendingId = ''
            $modalState.LastAlertedId = ''
            $approvalBanner.Visibility = 'Collapsed'
            $pairMetaLbl.Text = "Approved '$($res.deviceName)'! Device is now connected."
            $pairPollStatusLbl.Text = "Connected to '$($res.deviceName)'."
            & $refreshPairDevices
        } catch {
            $pairMetaLbl.Text = "Approval error: $($_.Exception.Message)"
        }
    })
    $denyPairBtn.Add_Click({
        $pidToDeny = [string]$modalState.PendingId
        if (-not $pidToDeny) { return }
        try { $null = Invoke-CompanionAdminRequest -Method 'POST' -Path '/api/v1/pair/deny' -Body @{ pairingId = $pidToDeny } } catch { }
        $modalState.PendingId = ''
        $modalState.LastAlertedId = ''
        $approvalBanner.Visibility = 'Collapsed'
        $pairMetaLbl.Text = 'Pairing request denied.'
        $pairPollStatusLbl.Text = 'Last pairing request was denied.'
    })

    $pollTimer = [System.Windows.Threading.DispatcherTimer]::new()
    $pollTimer.Interval = [TimeSpan]::FromMilliseconds(1000)
    $pollTimer.Add_Tick({
        $srvInfo = Get-CompanionServerInfo
        if (-not $srvInfo.Running) { return }
        try {
            $pend = Invoke-CompanionAdminRequest -Method 'GET' -Path '/api/v1/pair/pending'
            # Wrap entire if in @(...) so PS 5.1 never unrolls 0 or 1 items into $null / scalar under StrictMode!
            $items = @(if ($pend -and $pend.PSObject.Properties['pending'] -and $null -ne $pend.pending) { $pend.pending })
            if ($items.Count -gt 0) {
                $first = $items[0]
                $reqId = [string]$first.pairingId
                $modalState.PendingId = $reqId
                $approvalText.Text = "Allow '$($first.deviceName)' [$($first.mode)] to access $($pcNameBox.Text.Trim())?"
                $approvalBanner.Visibility = 'Visible'
                $pairPollStatusLbl.Text = "Incoming request from '$($first.deviceName)' - click Allow Device above!"
                if ($modalState.LastAlertedId -ne $reqId) {
                    $modalState.LastAlertedId = $reqId
                    try { $scroll.ScrollToTop() } catch { }
                    try { [void]$dlg.Activate() } catch { }
                    try { [System.Media.SystemSounds]::Exclamation.Play() } catch { }
                }
            } else {
                $modalState.PendingId = ''
                $modalState.LastAlertedId = ''
                $approvalBanner.Visibility = 'Collapsed'
                $pairPollStatusLbl.Text = "Listening on port $($srvInfo.Port) - waiting for phone..."
            }
        } catch {
            $pairPollStatusLbl.Text = "Poll warning: $($_.Exception.Message)"
        }
    })

    # If the Companion server was left running from a previous session, start polling immediately!
    if ((Get-CompanionServerInfo).Running) {
        $pairPollStatusLbl.Text = "Companion server running - listening for incoming requests..."
        $pollTimer.Start()
    }

    $genPairBtn.Add_Click({
        $genPairBtn.IsEnabled = $false
        $pairMetaLbl.Text = 'Starting Companion API server and generating QR...'
        $pairPollStatusLbl.Text = 'Launching server...'
        try {
            $cleanPcName = $pcNameBox.Text.Trim()
            if ([string]::IsNullOrWhiteSpace($cleanPcName)) { $cleanPcName = [string]$env:COMPUTERNAME }
            $cleanTunnel = $tunnelBox.Text.Trim()
            if ($cleanTunnel -and $cleanTunnel -notmatch '^https://') {
                throw 'Tunnel URL must start with https:// (required to protect Bearer tokens over the internet).'
            }
            $script:Settings['CompanionPcName'] = $cleanPcName
            $script:Settings['CompanionEnabled'] = ($enableChk.IsChecked -eq $true)
            $script:Settings['CompanionFullAccess'] = ($fullAccessChk.IsChecked -eq $true)
            $script:Settings['CompanionAllowDriveControl'] = ($allowCtrlChk.IsChecked -eq $true)
            $script:Settings['CompanionSyncKeysEnabled'] = ($syncKeysChk.IsChecked -eq $true)
            $script:Settings['CompanionTunnelUrl'] = $cleanTunnel
            Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues

            # Export non-secret metadata + mount points of configured desktop cloud accounts for /api/v1/drives (StrictMode-safe!)
            $accJsonPath = Export-CompanionAccountsMetadata

            $desiredPort = if ($script:Settings.Contains('CompanionPort') -and [int]$script:Settings.CompanionPort -gt 0) { [int]$script:Settings.CompanionPort } else { 0 }
            $allowCtrlFlag = ($allowCtrlChk.IsChecked -eq $true)
            $srvStarted = $null
            try {
                $srvStarted = Start-CompanionServer -Port $desiredPort -PcName $cleanPcName -AllowedFolders @($script:Settings.CompanionAllowedFolders) -TunnelUrl $cleanTunnel -FullAccess:($fullAccessChk.IsChecked -eq $true) -EnableRelay -AllowDriveControl:$allowCtrlFlag -AccountsJsonPath $accJsonPath
            } catch {
                if ($desiredPort -gt 0) {
                    $srvStarted = Start-CompanionServer -Port 0 -PcName $cleanPcName -AllowedFolders @($script:Settings.CompanionAllowedFolders) -TunnelUrl $cleanTunnel -FullAccess:($fullAccessChk.IsChecked -eq $true) -EnableRelay -AllowDriveControl:$allowCtrlFlag -AccountsJsonPath $accJsonPath
                } else {
                    throw
                }
            }
            if ($srvStarted -and [int]$srvStarted.Port -gt 0 -and [int]$srvStarted.Port -ne $desiredPort) {
                $script:Settings['CompanionPort'] = [int]$srvStarted.Port
                Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
            }

            $started = Invoke-CompanionAdminRequest -Method 'POST' -Path '/api/v1/pair/start' -Body @{}
            $codeValLbl.Text = [string]$started.pairingCode
            $pinValLbl.Text = [string]$started.pin
            $qrPayloadJson = $started.qrPayload | ConvertTo-Json -Compress -Depth 6
            $qrPath = Join-Path $env:TEMP ('nscd-pair-qr-' + [Guid]::NewGuid().ToString('N') + '.png')
            if (New-CompanionQrPng -PayloadJson $qrPayloadJson -OutputPath $qrPath) {
                if ($modalState.QrPath -and (Test-Path -LiteralPath $modalState.QrPath)) {
                    Remove-Item -LiteralPath $modalState.QrPath -Force -ErrorAction SilentlyContinue
                }
                $modalState.QrPath = $qrPath
                $bmp = [System.Windows.Media.Imaging.BitmapImage]::new()
                $bmp.BeginInit()
                $bmp.CacheOption = [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad
                $bmp.UriSource = [System.Uri]::new($qrPath)
                $bmp.EndInit()
                $bmp.Freeze()
                $qrImg.Source = $bmp
            }
            $epArr = @($started.qrPayload.endpoints)
            $epText = if ($epArr.Count -gt 0) { $epArr -join ', ' } else { 'none' }
            $scopeText = if ($fullAccessChk.IsChecked -eq $true) { 'All local drives + mounted clouds' } else { 'Allowlisted folders + mounted clouds' }
            $pairMetaLbl.Text = "PC: $cleanPcName`nScope: $scopeText`nLAN/Tailscale: $epText`nScan QR (no PIN needed) or enter $($started.pairingCode) on mobile (expires in 2 min)."
            $pairPollStatusLbl.Text = "Listening on LAN - waiting for phone to scan or enter code..."
            $pollTimer.Start()
        } catch {
            $pairMetaLbl.Text = "Error: $($_.Exception.Message)"
            $pairPollStatusLbl.Text = "Failed to start pairing: $($_.Exception.Message)"
        } finally {
            $genPairBtn.IsEnabled = $true
        }
    })

    $dlg.Add_Closed({
        try { $pollTimer.Stop() } catch { }
        if ($modalState.QrPath -and (Test-Path -LiteralPath $modalState.QrPath)) {
            Remove-Item -LiteralPath $modalState.QrPath -Force -ErrorAction SilentlyContinue
        }
        if ($enableChk.IsChecked -ne $true) {
            Stop-CompanionServer
        }
    })

    [void](Enable-ModalGlassBackdrop $dlg)
    [void]$dlg.ShowDialog()
    } finally {
        $script:ActiveModalOpen = $false
        if (Get-Command Update-MobileCompanionCard -ErrorAction SilentlyContinue) { Update-MobileCompanionCard }
    }
}

$pairPhoneBtn = [System.Windows.Controls.Button]::new()
$pairPhoneBtn.Content = 'Pair Phone'
$pairPhoneBtn.FontWeight = 'SemiBold'
$pairPhoneBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#FF3D00')
$pairPhoneBtn.Foreground = [System.Windows.Media.Brushes]::White
$pairPhoneBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#FDBA74')
$pairPhoneBtn.Padding = [System.Windows.Thickness]::new(14, 6, 14, 6)
$pairPhoneBtn.Margin = [System.Windows.Thickness]::new(0, 0, 8, 0)
$pairPhoneBtn.BorderThickness = [System.Windows.Thickness]::new(1)
$pairPhoneBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$pairPhoneBtn.ToolTip = 'Pair Mobile App or PWA using a short-lived QR code (zero cookies in QR)'
$pairPhoneBtn.Add_Click({
    try {
        Show-PairMobileDeviceModal -Owner $window
    } catch {
        [System.Windows.MessageBox]::Show("Could not open Pair Phone window: $($_.Exception.Message)", 'Pair Phone Error', [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Error) | Out-Null
    }
})
$rightToolbar.Children.Add($pairPhoneBtn) | Out-Null

$agentTransferBtn = [System.Windows.Controls.Button]::new()
$agentTransferBtn.Content = [string][char]0x21C5 + ' Agent'
$agentTransferBtn.Padding = [System.Windows.Thickness]::new(14, 6, 14, 6)
$agentTransferBtn.Margin = [System.Windows.Thickness]::new(0, 0, 8, 0)
$agentTransferBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
$agentTransferBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBorder)
$agentTransferBtn.BorderThickness = [System.Windows.Thickness]::new(1)
$agentTransferBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextSecondary)
$agentTransferBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$agentTransferBtn.ToolTip = 'Autonomous Agent Fast Transfer (Local <-> VPS)'
$agentTransferBtn.Add_Click({
    if (Get-Command 'Show-AgentTransferDialog' -ErrorAction SilentlyContinue) {
        Show-AgentTransferDialog -Owner $window -Theme $script:Settings.Theme
    }
})
$rightToolbar.Children.Add($agentTransferBtn) | Out-Null

$transfersBtn = [System.Windows.Controls.Button]::new()
$transfersBtn.Content = [string][char]0x21C4 + ' Transfers'
$transfersBtn.Padding = [System.Windows.Thickness]::new(14, 6, 14, 6)
$transfersBtn.Margin = [System.Windows.Thickness]::new(0, 0, 8, 0)
$transfersBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
$transfersBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBorder)
$transfersBtn.BorderThickness = [System.Windows.Thickness]::new(1)
$transfersBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextSecondary)
$transfersBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$transfersBtn.ToolTip = 'Open Transfer Center & History'
$transfersBtn.Add_Click({
    Show-TransferCenterModal -Owner $window
})
$rightToolbar.Children.Add($transfersBtn) | Out-Null

$refreshBtn = [System.Windows.Controls.Button]::new()
$refreshBtn.Content = 'Refresh'
$refreshBtn.Padding = [System.Windows.Thickness]::new(14, 6, 14, 6)
$refreshBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
$refreshBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBorder)
$refreshBtn.BorderThickness = [System.Windows.Thickness]::new(1)
$refreshBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextSecondary)
$refreshBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$refreshBtn.Add_Click({
    if ($script:StartupAutoMountError -and -not $script:StartupAutoMountPending -and -not $script:StartupAutoMountWorker) {
        $script:StartupAutoMountError = $null
        Start-StartupAutoMountTimer
    }
    Update-AllUIState
    Invoke-MemoryTrim
})
$rightToolbar.Children.Add($refreshBtn) | Out-Null

# Left side of toolbar: "+ Add Cloud Disk" button
$leftToolbar = [System.Windows.Controls.StackPanel]::new()
$leftToolbar.Orientation = 'Horizontal'
$toolbar.Children.Add($leftToolbar) | Out-Null

$addDiskBtn = [System.Windows.Controls.Button]::new()
$addDiskBtn.Content = '+ Add Cloud Disk'
$addDiskBtn.Padding = [System.Windows.Thickness]::new(16, 8, 16, 8)
$addDiskBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.Accent)
$addDiskBtn.Foreground = [System.Windows.Media.Brushes]::White
$addDiskBtn.FontWeight = [System.Windows.FontWeights]::SemiBold
$addDiskBtn.FontSize = 13
$addDiskBtn.BorderThickness = [System.Windows.Thickness]::new(0)
$addDiskBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$addDiskBtn.Add_Click({
    Show-AddCloudDiskModal -Owner $window -Theme $script:Settings.Theme -OnProviderSelected {
        param($selected)
        if ($selected -in @('gdrive', 'terabox', 'vps', 'proton', 'mega', 's3')) {
            $created = Connect-NewCloudAccount -Owner $window -ProviderId $selected
            if ($created) {
                try {
                    $null = $script:ManualMountRequests.Add([string]$created.Id)
                    Invoke-AutoReconnectWatchdog -AccountId ([string]$created.Id)
                    Update-AllUIState
                    Invoke-MemoryTrim
                } catch {
                    $reason = Format-SanitizedDiagnosticMessage ([string]$_.Exception.Message)
                    Write-NSCloudLog -Severity 'Error' -Provider $selected -AccountId ([string]$created.Id) `
                        -Operation 'account-post-save' -Message $reason -Recovered $false
                    [System.Windows.MessageBox]::Show(
                        "The account was saved, but its mount or dashboard refresh did not complete. Your saved account was kept. You can retry from its account card.`n`n$reason",
                        'Account saved; mount needs attention',
                        [System.Windows.MessageBoxButton]::OK,
                        [System.Windows.MessageBoxImage]::Warning
                    ) | Out-Null
                }
            }
        }
    }
})
$leftToolbar.Children.Add($addDiskBtn) | Out-Null

$transferDiskBtn = [System.Windows.Controls.Button]::new()
$transferDiskBtn.Content = [string][char]0x21C4 + ' Transfer Files'
$transferDiskBtn.Padding = [System.Windows.Thickness]::new(14, 8, 14, 8)
$transferDiskBtn.Margin = [System.Windows.Thickness]::new(8, 0, 0, 0)
$transferDiskBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
$transferDiskBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBorder)
$transferDiskBtn.BorderThickness = [System.Windows.Thickness]::new(1)
$transferDiskBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$transferDiskBtn.FontWeight = [System.Windows.FontWeights]::SemiBold
$transferDiskBtn.FontSize = 13
$transferDiskBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$transferDiskBtn.Add_Click({
    Show-CloudTransferModal -Owner $window -Theme $script:Settings.Theme
})
$leftToolbar.Children.Add($transferDiskBtn) | Out-Null

# --- Subtle, Dismissible Star-on-GitHub Footer Bar (Never nags; hides permanently once dismissed) ---
$starBar = [System.Windows.Controls.Border]::new()
[System.Windows.Controls.DockPanel]::SetDock($starBar, 'Bottom')
$starBar.CornerRadius = [System.Windows.CornerRadius]::new(6)
$starBar.Padding = [System.Windows.Thickness]::new(12, 6, 10, 6)
$starBar.Margin = [System.Windows.Thickness]::new(0, 8, 0, 0)
$starBar.BorderThickness = [System.Windows.Thickness]::new(1)
$starBar.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBg)
$starBar.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBorder)
$starBar.Visibility = if ($script:Settings.Contains('DismissedStarPrompt') -and [bool]$script:Settings.DismissedStarPrompt) {
    [System.Windows.Visibility]::Collapsed
} else {
    [System.Windows.Visibility]::Visible
}
$starBarDock = [System.Windows.Controls.DockPanel]::new()
$starBar.Child = $starBarDock
$starBarDismissBtn = [System.Windows.Controls.Button]::new()
$starBarDismissBtn.Content = 'x'
$starBarDismissBtn.Padding = [System.Windows.Thickness]::new(6, 1, 6, 1)
$starBarDismissBtn.Background = [System.Windows.Media.Brushes]::Transparent
$starBarDismissBtn.BorderThickness = [System.Windows.Thickness]::new(0)
$starBarDismissBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextSecondary)
$starBarDismissBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$starBarDismissBtn.ToolTip = 'Dismiss'
[System.Windows.Controls.DockPanel]::SetDock($starBarDismissBtn, 'Right')
$starBarDock.Children.Add($starBarDismissBtn) | Out-Null

$starBarActionBtn = [System.Windows.Controls.Button]::new()
$starBarActionBtn.Content = ([string][char]0x2605) + ' Star on GitHub'
$starBarActionBtn.Padding = [System.Windows.Thickness]::new(10, 2, 10, 2)
$starBarActionBtn.Margin = [System.Windows.Thickness]::new(8, 0, 4, 0)
$starBarActionBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
$starBarActionBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBorder)
$starBarActionBtn.BorderThickness = [System.Windows.Thickness]::new(1)
$starBarActionBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$starBarActionBtn.FontSize = 11
$starBarActionBtn.Cursor = [System.Windows.Input.Cursors]::Hand
[System.Windows.Controls.DockPanel]::SetDock($starBarActionBtn, 'Right')
$starBarDock.Children.Add($starBarActionBtn) | Out-Null

$starBarLabel = New-Label 'Finding NS Cloud Drive helpful? A quick star on GitHub helps others discover the project.' 11 $script:Palette.TextSecondary
$starBarLabel.VerticalAlignment = 'Center'
$starBarDock.Children.Add($starBarLabel) | Out-Null

$starBarActionBtn.Add_Click({
    try { Start-Process -FilePath 'https://github.com/naborajs/CloudDrive' } catch { }
    try {
        $script:Settings['DismissedStarPrompt'] = $true
        Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
    } catch { }
    $starBar.Visibility = [System.Windows.Visibility]::Collapsed
})
$starBarDismissBtn.Add_Click({
    try {
        $script:Settings['DismissedStarPrompt'] = $true
        Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
    } catch { }
    $starBar.Visibility = [System.Windows.Visibility]::Collapsed
})
$disksView.Children.Add($starBar) | Out-Null

# --- Main Scroll Container (Constrained width to satisfy regression test requirements) ---
$mainScroll = [System.Windows.Controls.ScrollViewer]::new()
$mainScroll.VerticalScrollBarVisibility = 'Auto'
$mainScroll.HorizontalScrollBarVisibility = 'Disabled'
$disksView.Children.Add($mainScroll) | Out-Null

$content = [System.Windows.Controls.StackPanel]::new()
$mainScroll.Content = $content

# --- Loop (Cloud Otter) Lightweight Frozen Bitmap Helpers ---
$script:LoopMascotCache = @{}
function Get-LoopMascotBitmap {
    param(
        [Parameter(Mandatory = $true)][string]$Pose,
        [int]$DecodeWidth = 96
    )
    $cacheKey = "$Pose|$DecodeWidth"
    if ($script:LoopMascotCache.ContainsKey($cacheKey)) {
        return $script:LoopMascotCache[$cacheKey]
    }
    try {
        $repoRootDir = Split-Path -Parent $PSScriptRoot
        $pngPath = Join-Path (Join-Path (Join-Path (Join-Path $repoRootDir 'assets') 'mascot') 'loop-png') ($Pose + '.png')
        if (-not (Test-Path -LiteralPath $pngPath -PathType Leaf)) { return $null }
        $fs = [System.IO.File]::Open($pngPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::Read)
        try {
            $bmp = [System.Windows.Media.Imaging.BitmapImage]::new()
            $bmp.BeginInit()
            $bmp.CacheOption = [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad
            $bmp.DecodePixelWidth = $DecodeWidth
            $bmp.StreamSource = $fs
            $bmp.EndInit()
            $bmp.Freeze()
            $script:LoopMascotCache[$cacheKey] = $bmp
            return $bmp
        } finally {
            $fs.Dispose()
        }
    } catch {
        return $null
    }
}

function New-LoopMascotImage {
    param(
        [Parameter(Mandatory = $true)][string]$Pose,
        [double]$Size = 36,
        [int]$DecodeWidth = 96
    )
    $img = [System.Windows.Controls.Image]::new()
    $img.Width = $Size
    $img.Height = $Size
    $img.Stretch = [System.Windows.Media.Stretch]::Uniform
    $img.VerticalAlignment = 'Center'
    [System.Windows.Media.RenderOptions]::SetBitmapScalingMode($img, [System.Windows.Media.BitmapScalingMode]::HighQuality)
    $bmp = Get-LoopMascotBitmap -Pose $Pose -DecodeWidth $DecodeWidth
    if ($null -ne $bmp) { $img.Source = $bmp } else { $img.Visibility = [System.Windows.Visibility]::Collapsed }
    return $img
}

function Set-LoopMascotPose {
    param(
        [object]$ImageControl,
        [Parameter(Mandatory = $true)][string]$Pose,
        [int]$DecodeWidth = 96
    )
    if ($null -eq $ImageControl) { return }
    $bmp = Get-LoopMascotBitmap -Pose $Pose -DecodeWidth $DecodeWidth
    if ($null -ne $bmp) {
        $ImageControl.Source = $bmp
        $ImageControl.Visibility = [System.Windows.Visibility]::Visible
    } else {
        $ImageControl.Visibility = [System.Windows.Visibility]::Collapsed
    }
}

# --- In-App Update Available Banner (Collapsed until a newer GitHub Release exists) ---
$script:CurrentUpdateInfo = $null
$updateBanner = [System.Windows.Controls.Border]::new()
$updateBanner.CornerRadius = [System.Windows.CornerRadius]::new(8)
$updateBanner.Padding = [System.Windows.Thickness]::new(14, 10, 14, 10)
$updateBanner.Margin = [System.Windows.Thickness]::new(0, 0, 0, 10)
$updateBanner.BorderThickness = [System.Windows.Thickness]::new(1)
$updateBanner.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBg)
$updateBanner.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.Accent)
$updateBanner.Visibility = [System.Windows.Visibility]::Collapsed
$updateBannerOuter = [System.Windows.Controls.StackPanel]::new()
$updateBanner.Child = $updateBannerOuter

$updateBannerGrid = [System.Windows.Controls.Grid]::new()
$updateBannerOuter.Children.Add($updateBannerGrid) | Out-Null
$uCol0 = [System.Windows.Controls.ColumnDefinition]::new(); $uCol0.Width = [System.Windows.GridLength]::new(1, [System.Windows.GridUnitType]::Star)
$uCol1 = [System.Windows.Controls.ColumnDefinition]::new(); $uCol1.Width = [System.Windows.GridLength]::Auto
$updateBannerGrid.ColumnDefinitions.Add($uCol0)
$updateBannerGrid.ColumnDefinitions.Add($uCol1)

$updateBannerTextStack = [System.Windows.Controls.StackPanel]::new()
$updateBannerTextStack.VerticalAlignment = 'Center'
[System.Windows.Controls.Grid]::SetColumn($updateBannerTextStack, 0)
$updateBannerGrid.Children.Add($updateBannerTextStack) | Out-Null

$updateBannerTitleRow = [System.Windows.Controls.StackPanel]::new()
$updateBannerTitleRow.Orientation = 'Horizontal'
$updateBannerTitleRow.VerticalAlignment = 'Center'
$updateBannerTextStack.Children.Add($updateBannerTitleRow) | Out-Null

$updateLoopImg = New-LoopMascotImage -Pose 'download' -Size 30 -DecodeWidth 96
$updateLoopImg.Margin = [System.Windows.Thickness]::new(0, 0, 8, 0)
$updateBannerTitleRow.Children.Add($updateLoopImg) | Out-Null

$updateBannerTitle = New-Label 'Update available' 13 $script:Palette.TextPrimary $true
$updateBannerTitleRow.Children.Add($updateBannerTitle) | Out-Null

$updateStageBadge = [System.Windows.Controls.Border]::new()
$updateStageBadge.CornerRadius = [System.Windows.CornerRadius]::new(4)
$updateStageBadge.Padding = [System.Windows.Thickness]::new(6, 1, 6, 1)
$updateStageBadge.Margin = [System.Windows.Thickness]::new(8, 0, 0, 0)
$updateStageBadge.VerticalAlignment = 'Center'
$updateStageBadge.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
$updateStageBadge.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBorder)
$updateStageBadge.BorderThickness = [System.Windows.Thickness]::new(1)
$updateStageText = New-Label 'READY' 9 $script:Palette.TextSecondary $true
$updateStageBadge.Child = $updateStageText
$updateBannerTitleRow.Children.Add($updateStageBadge) | Out-Null

$updateBannerSubtitle = New-Label 'A newer release of NS Cloud Drive is ready with SHA-256 verification.' 11 $script:Palette.TextSecondary
$updateBannerSubtitle.TextWrapping = 'Wrap'
$updateBannerSubtitle.Margin = [System.Windows.Thickness]::new(0, 2, 0, 0)
$updateBannerTextStack.Children.Add($updateBannerSubtitle) | Out-Null

$updateBannerBtns = [System.Windows.Controls.StackPanel]::new()
$updateBannerBtns.Orientation = 'Horizontal'
$updateBannerBtns.VerticalAlignment = 'Center'
[System.Windows.Controls.Grid]::SetColumn($updateBannerBtns, 1)
$updateBannerGrid.Children.Add($updateBannerBtns) | Out-Null

$updateNowBtn = [System.Windows.Controls.Button]::new()
$updateNowBtn.Content = 'Update Now'
$updateNowBtn.Padding = [System.Windows.Thickness]::new(12, 5, 12, 5)
$updateNowBtn.Margin = [System.Windows.Thickness]::new(0, 0, 6, 0)
$updateNowBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.Accent)
$updateNowBtn.Foreground = [System.Windows.Media.Brushes]::White
$updateNowBtn.FontWeight = [System.Windows.FontWeights]::SemiBold
$updateNowBtn.FontSize = 11
$updateNowBtn.BorderThickness = [System.Windows.Thickness]::new(0)
$updateNowBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$updateBannerBtns.Children.Add($updateNowBtn) | Out-Null

$updateCancelBtn = [System.Windows.Controls.Button]::new()
$updateCancelBtn.Content = 'Cancel'
$updateCancelBtn.Padding = [System.Windows.Thickness]::new(10, 5, 10, 5)
$updateCancelBtn.Margin = [System.Windows.Thickness]::new(0, 0, 6, 0)
$updateCancelBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
$updateCancelBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#F87171')
$updateCancelBtn.BorderThickness = [System.Windows.Thickness]::new(1)
$updateCancelBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#F87171')
$updateCancelBtn.FontSize = 11
$updateCancelBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$updateCancelBtn.Visibility = [System.Windows.Visibility]::Collapsed
$updateBannerBtns.Children.Add($updateCancelBtn) | Out-Null

$updateDetailsToggleBtn = [System.Windows.Controls.Button]::new()
$updateDetailsToggleBtn.Content = 'Details'
$updateDetailsToggleBtn.Padding = [System.Windows.Thickness]::new(10, 5, 10, 5)
$updateDetailsToggleBtn.Margin = [System.Windows.Thickness]::new(0, 0, 6, 0)
$updateDetailsToggleBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
$updateDetailsToggleBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBorder)
$updateDetailsToggleBtn.BorderThickness = [System.Windows.Thickness]::new(1)
$updateDetailsToggleBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$updateDetailsToggleBtn.FontSize = 11
$updateDetailsToggleBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$updateBannerBtns.Children.Add($updateDetailsToggleBtn) | Out-Null

$updateNotesBtn = [System.Windows.Controls.Button]::new()
$updateNotesBtn.Content = 'Release Notes'
$updateNotesBtn.Padding = [System.Windows.Thickness]::new(10, 5, 10, 5)
$updateNotesBtn.Margin = [System.Windows.Thickness]::new(0, 0, 6, 0)
$updateNotesBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
$updateNotesBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBorder)
$updateNotesBtn.BorderThickness = [System.Windows.Thickness]::new(1)
$updateNotesBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$updateNotesBtn.FontSize = 11
$updateNotesBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$updateBannerBtns.Children.Add($updateNotesBtn) | Out-Null

$updateDismissBtn = [System.Windows.Controls.Button]::new()
$updateDismissBtn.Content = 'Later'
$updateDismissBtn.Padding = [System.Windows.Thickness]::new(8, 5, 8, 5)
$updateDismissBtn.Background = [System.Windows.Media.Brushes]::Transparent
$updateDismissBtn.BorderThickness = [System.Windows.Thickness]::new(0)
$updateDismissBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextSecondary)
$updateDismissBtn.FontSize = 11
$updateDismissBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$updateBannerBtns.Children.Add($updateDismissBtn) | Out-Null

# Live Progress Bar (hidden until update begins)
$updateProgressBar = [System.Windows.Controls.ProgressBar]::new()
$updateProgressBar.Height = 6
$updateProgressBar.Minimum = 0
$updateProgressBar.Maximum = 100
$updateProgressBar.Value = 0
$updateProgressBar.Margin = [System.Windows.Thickness]::new(0, 8, 0, 0)
$updateProgressBar.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.Accent)
$updateProgressBar.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
$updateProgressBar.BorderThickness = [System.Windows.Thickness]::new(0)
$updateProgressBar.Visibility = [System.Windows.Visibility]::Collapsed
$updateBannerOuter.Children.Add($updateProgressBar) | Out-Null

# Collapsible Detailed Progress & Connection Console
$updateDetailsPanel = [System.Windows.Controls.StackPanel]::new()
$updateDetailsPanel.Margin = [System.Windows.Thickness]::new(0, 8, 0, 0)
$updateDetailsPanel.Visibility = [System.Windows.Visibility]::Collapsed
$updateBannerOuter.Children.Add($updateDetailsPanel) | Out-Null

$updateDetailsBox = [System.Windows.Controls.TextBox]::new()
$updateDetailsBox.IsReadOnly = $true
$updateDetailsBox.AcceptsReturn = $true
$updateDetailsBox.TextWrapping = 'NoWrap'
$updateDetailsBox.VerticalScrollBarVisibility = 'Auto'
$updateDetailsBox.HorizontalScrollBarVisibility = 'Auto'
$updateDetailsBox.FontFamily = [System.Windows.Media.FontFamily]::new('Consolas')
$updateDetailsBox.FontSize = 10.5
$updateDetailsBox.Height = 96
$updateDetailsBox.Padding = [System.Windows.Thickness]::new(8, 6, 8, 6)
$updateDetailsBox.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
$updateDetailsBox.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBorder)
$updateDetailsBox.BorderThickness = [System.Windows.Thickness]::new(1)
$updateDetailsBox.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextSecondary)
$updateDetailsBox.Text = 'No active update download yet. Click Update Now to view live connection hops, speed, ETA, SHA-256 verification, and extraction progress.'
$updateDetailsPanel.Children.Add($updateDetailsBox) | Out-Null

$updateDetailsFooter = [System.Windows.Controls.StackPanel]::new()
$updateDetailsFooter.Orientation = 'Horizontal'
$updateDetailsFooter.Margin = [System.Windows.Thickness]::new(0, 6, 0, 0)
$updateDetailsPanel.Children.Add($updateDetailsFooter) | Out-Null

$updateMetaLabel = New-Label '' 10 $script:Palette.TextSecondary
$updateMetaLabel.VerticalAlignment = 'Center'
$updateMetaLabel.Margin = [System.Windows.Thickness]::new(0, 0, 12, 0)
$updateDetailsFooter.Children.Add($updateMetaLabel) | Out-Null

$updateOpenLogsBtn = [System.Windows.Controls.Button]::new()
$updateOpenLogsBtn.Content = 'Open Logs Tab'
$updateOpenLogsBtn.Padding = [System.Windows.Thickness]::new(8, 3, 8, 3)
$updateOpenLogsBtn.Background = [System.Windows.Media.Brushes]::Transparent
$updateOpenLogsBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBorder)
$updateOpenLogsBtn.BorderThickness = [System.Windows.Thickness]::new(1)
$updateOpenLogsBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$updateOpenLogsBtn.FontSize = 10
$updateOpenLogsBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$updateDetailsFooter.Children.Add($updateOpenLogsBtn) | Out-Null

$script:ActiveUpdateCancelFile = ''

$updateDetailsToggleBtn.Add_Click({
    if ($updateDetailsPanel.Visibility -eq [System.Windows.Visibility]::Visible) {
        $updateDetailsPanel.Visibility = [System.Windows.Visibility]::Collapsed
        $updateDetailsToggleBtn.Content = 'Details'
    } else {
        $updateDetailsPanel.Visibility = [System.Windows.Visibility]::Visible
        $updateDetailsToggleBtn.Content = 'Hide Details'
    }
})

$updateOpenLogsBtn.Add_Click({
    try { Show-LogsView } catch { }
})

$updateCancelBtn.Add_Click({
    try {
        if (-not [string]::IsNullOrWhiteSpace($script:ActiveUpdateCancelFile)) {
            [System.IO.File]::WriteAllText($script:ActiveUpdateCancelFile, 'cancel', [System.Text.Encoding]::ASCII)
            $updateCancelBtn.IsEnabled = $false
            $updateCancelBtn.Content = 'Cancelling...'
            $updateStageText.Text = 'CANCELLING'
            $updateBannerSubtitle.Text = 'Cancelling update and cleaning up staging folder...'
        }
    } catch { }
})

$content.Children.Add($updateBanner) | Out-Null

function Set-UpdateBannerState {
    param([object]$Info)
    if ($null -eq $Info -or -not $Info.UpdateAvailable -or [string]::IsNullOrWhiteSpace([string]$Info.LatestVersion)) {
        $script:CurrentUpdateInfo = $null
        $updateBanner.Visibility = [System.Windows.Visibility]::Collapsed
        return
    }
    $script:CurrentUpdateInfo = $Info
    $cur = if ($Info.CurrentVersion) { [string]$Info.CurrentVersion } else { Get-NSCloudDriveCurrentVersion }
    $updateBannerTitle.Text = "Update available: v$($Info.LatestVersion)"
    $hasAuto = (-not [string]::IsNullOrWhiteSpace([string]$Info.AssetUrl)) -and (-not [string]::IsNullOrWhiteSpace([string]$Info.Sha256Url))
    $updateBannerSubtitle.Text = if ($hasAuto) {
        "Current: v$cur. Downloads from GitHub and verifies SHA-256 before replacing app files (settings & drives stay safe)."
    } else {
        "Current: v$cur. Open the GitHub release page to download the latest version."
    }
    $updateNowBtn.Content = if ($hasAuto) { 'Update Now' } else { 'Download' }
    $updateNowBtn.IsEnabled = $true
    $updateStageText.Text = 'READY'
    Set-LoopMascotPose -ImageControl $updateLoopImg -Pose 'download'
    $updateProgressBar.Visibility = [System.Windows.Visibility]::Collapsed
    $updateCancelBtn.Visibility = [System.Windows.Visibility]::Collapsed
    $sizeMbTxt = if ($Info.PSObject.Properties['AssetSizeBytes'] -and [int64]$Info.AssetSizeBytes -gt 0) {
        "Package: $([Math]::Round([int64]$Info.AssetSizeBytes / 1MB, 2)) MB"
    } else { '' }
    $pubTxt = if ($Info.PSObject.Properties['PublishedAt'] -and -not [string]::IsNullOrWhiteSpace([string]$Info.PublishedAt)) {
        "Published: $(([string]$Info.PublishedAt).Substring(0, [Math]::Min(10, ([string]$Info.PublishedAt).Length)))"
    } else { '' }
    $updateMetaLabel.Text = ((@($sizeMbTxt, $pubTxt) | Where-Object { $_ }) -join '  |  ')
    $updateBanner.Visibility = [System.Windows.Visibility]::Visible
}

$script:CurrentUpdateInfo = $null
$script:UpdateCheckBusy = $false
$script:ActiveUpdateTimers = [System.Collections.Generic.List[object]]::new()

function Stop-ActiveUpdateTimers {
    try {
        foreach ($ut in @($script:ActiveUpdateTimers)) {
            if ($ut) {
                try { $ut.Stop() } catch { }
            }
        }
        $script:ActiveUpdateTimers.Clear()
    } catch { }
    $script:UpdateCheckBusy = $false
}

function Start-BackgroundUpdateCheck {
    param([switch]$Force)
    if ($script:UpdateCheckBusy) { return }
    $script:UpdateCheckBusy = $true
    $checkBtnInit = Get-Variable -Name 'optCheckUpdatesBtn' -ValueOnly -ErrorAction SilentlyContinue
    $helpCheckBtnInit = Get-Variable -Name 'helpCheckUpdateBtn' -ValueOnly -ErrorAction SilentlyContinue
    if ($checkBtnInit) { $checkBtnInit.IsEnabled = $false }
    if ($helpCheckBtnInit) { $helpCheckBtnInit.IsEnabled = $false }
    try {
        $sourceRoot = $PSScriptRoot
        $curVer = Get-NSCloudDriveCurrentVersion
        $worker = Start-NSBackgroundOperation -ScriptBlock {
            param($rootPath, $versionStr, $forceFlag)
            . (Join-Path $rootPath 'services\SettingsManager.ps1')
            . (Join-Path $rootPath 'services\UpdateCheckerService.ps1')
            return (Invoke-ReleaseUpdateCheck -CurrentVersion $versionStr -Force:$forceFlag)
        } -ArgumentList @($sourceRoot, $curVer, [bool]$Force)
        $timer = [System.Windows.Threading.DispatcherTimer]::new()
        $timer.Interval = [TimeSpan]::FromMilliseconds(400)
        [void]$script:ActiveUpdateTimers.Add($timer)
        $isForce = [bool]$Force
        $timer.Add_Tick({
            $statusLbl = Get-Variable -Name 'optUpdateStatusLabel' -ValueOnly -ErrorAction SilentlyContinue
            $checkBtn = Get-Variable -Name 'optCheckUpdatesBtn' -ValueOnly -ErrorAction SilentlyContinue
            $helpCheckBtn = Get-Variable -Name 'helpCheckUpdateBtn' -ValueOnly -ErrorAction SilentlyContinue
            try {
                if (Test-NSBackgroundOperationCompleted $worker) {
                    $timer.Stop()
                    $null = $script:ActiveUpdateTimers.Remove($timer)
                    $script:UpdateCheckBusy = $false
                    $completed = Complete-NSBackgroundOperation $worker
                    $res = $completed.Output
                    if ($res -and @($res).Count -gt 0) {
                        $info = @($res)[-1]
                        if ($info -and $info.UpdateAvailable) {
                            Set-UpdateBannerState -Info $info
                        }
                        if ($info -and $info.Checked) {
                            $durTxt = if ($info.PSObject.Properties['DurationMs'] -and [int]$info.DurationMs -ge 0) { " in $([int]$info.DurationMs) ms" } else { '' }
                            $szTxt = if ($info.PSObject.Properties['AssetSizeBytes'] -and [int64]$info.AssetSizeBytes -gt 0) { ", $([Math]::Round([int64]$info.AssetSizeBytes / 1MB, 2)) MB" } else { '' }
                            if (Get-Command Write-NSCloudLog -ErrorAction SilentlyContinue) {
                                $msgLog = if ($info.UpdateAvailable) { "Update available: v$($info.LatestVersion) (current v$($info.CurrentVersion)$szTxt)$durTxt via api.github.com" } else { "Up to date at v$($info.CurrentVersion)$durTxt via api.github.com" }
                                Write-NSCloudLog -Severity 'Info' -Operation 'update-check' -DurationMilliseconds $(if ($info.PSObject.Properties['DurationMs']) { [int]$info.DurationMs } else { -1 }) -Message $msgLog
                            }
                            if ($isForce -and $statusLbl) {
                                if ($info.UpdateAvailable) {
                                    $statusLbl.Text = "Update available: v$($info.LatestVersion)$szTxt (checked api.github.com$durTxt)."
                                    $statusLbl.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#38BDF8')
                                } else {
                                    $statusLbl.Text = "Up to date (v$($info.CurrentVersion)). Checked api.github.com$durTxt."
                                    $statusLbl.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#4ADE80')
                                }
                            }
                        } else {
                            $errDet = if ($info -and $info.PSObject.Properties['ErrorDetail'] -and $info.ErrorDetail) { [string]$info.ErrorDetail } elseif ($info -and $info.Reason) { [string]$info.Reason } else { 'unreachable' }
                            if (Get-Command Write-NSCloudLog -ErrorAction SilentlyContinue) {
                                Write-NSCloudLog -Severity 'Warning' -Operation 'update-check' -Message "GitHub Releases check failed: $errDet"
                            }
                            if ($isForce -and $statusLbl) {
                                $statusLbl.Text = "Could not reach GitHub Releases ($errDet). See Logs tab for details."
                                $statusLbl.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#FBBF24')
                            }
                        }
                    } elseif ($isForce -and $statusLbl) {
                        $statusLbl.Text = 'Could not reach GitHub Releases right now. See Logs tab for details.'
                        $statusLbl.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#FBBF24')
                    }
                    if ($checkBtn) { $checkBtn.IsEnabled = $true }
                    if ($helpCheckBtn) { $helpCheckBtn.IsEnabled = $true }
                }
            } catch {
                try { $timer.Stop() } catch { }
                try { $null = $script:ActiveUpdateTimers.Remove($timer) } catch { }
                $script:UpdateCheckBusy = $false
                try { Stop-NSBackgroundOperation $worker } catch { }
                if ($checkBtn) { $checkBtn.IsEnabled = $true }
                if ($helpCheckBtn) { $helpCheckBtn.IsEnabled = $true }
            }
        }.GetNewClosure())
        $timer.Start()
    } catch {
        $script:UpdateCheckBusy = $false
        $statusLbl = Get-Variable -Name 'optUpdateStatusLabel' -ValueOnly -ErrorAction SilentlyContinue
        $checkBtn = Get-Variable -Name 'optCheckUpdatesBtn' -ValueOnly -ErrorAction SilentlyContinue
        $helpCheckBtn = Get-Variable -Name 'helpCheckUpdateBtn' -ValueOnly -ErrorAction SilentlyContinue
        if ($Force -and $statusLbl) {
            $statusLbl.Text = 'Could not start update check.'
        }
        if ($checkBtn) { $checkBtn.IsEnabled = $true }
        if ($helpCheckBtn) { $helpCheckBtn.IsEnabled = $true }
    }
}

$updateNotesBtn.Add_Click({
    $url = if ($script:CurrentUpdateInfo -and (Test-TrustedUpdateUrl ([string]$script:CurrentUpdateInfo.ReleaseUrl))) {
        [string]$script:CurrentUpdateInfo.ReleaseUrl
    } else {
        'https://github.com/naborajs/CloudDrive/releases/latest'
    }
    try { Start-Process -FilePath $url } catch { }
})

$updateDismissBtn.Add_Click({
    $updateBanner.Visibility = [System.Windows.Visibility]::Collapsed
})

$updateNowBtn.Add_Click({
    if (-not $script:CurrentUpdateInfo) { return }
    $info = $script:CurrentUpdateInfo
    $hasAuto = (-not [string]::IsNullOrWhiteSpace([string]$info.AssetUrl)) -and (-not [string]::IsNullOrWhiteSpace([string]$info.Sha256Url))
    if (-not $hasAuto) {
        $url = if (Test-TrustedUpdateUrl ([string]$info.ReleaseUrl)) { [string]$info.ReleaseUrl } else { 'https://github.com/naborajs/CloudDrive/releases/latest' }
        try { Start-Process -FilePath $url } catch { }
        return
    }
    $confirm = [System.Windows.MessageBox]::Show(
        "Download and install NS Cloud Drive v$($info.LatestVersion)?`n`nThe package will be verified with SHA-256 before any app files are replaced. Your settings, credentials, saved accounts, and cloud cache will NOT be modified.`n`nNS Cloud Drive will restart automatically to complete the update.",
        "Update NS Cloud Drive to v$($info.LatestVersion)",
        [System.Windows.MessageBoxButton]::YesNo,
        [System.Windows.MessageBoxImage]::Question
    )
    if ($confirm -ne [System.Windows.MessageBoxResult]::Yes) { return }
    $updateNowBtn.IsEnabled = $false
    $updateNowBtn.Content = 'Working...'
    $updateStageText.Text = 'CONNECTING'
    $updateBannerSubtitle.Text = 'Connecting to GitHub Releases...'
    $updateProgressBar.IsIndeterminate = $true
    $updateProgressBar.Value = 0
    $updateProgressBar.Visibility = [System.Windows.Visibility]::Visible
    $updateCancelBtn.IsEnabled = $true
    $updateCancelBtn.Content = 'Cancel'
    $updateCancelBtn.Visibility = [System.Windows.Visibility]::Visible
    $showDetailsDef = if ($script:Settings.Contains('ShowUpdateDetailsByDefault')) { [bool]$script:Settings['ShowUpdateDetailsByDefault'] } else { $true }
    if ($showDetailsDef) {
        $updateDetailsPanel.Visibility = [System.Windows.Visibility]::Visible
        $updateDetailsToggleBtn.Content = 'Hide Details'
    }
    $updateDetailsBox.Text = "$([DateTime]::Now.ToString('HH:mm:ss'))  Preparing update to v$($info.LatestVersion)..."
    $sourceRoot = $PSScriptRoot
    $installRoot = Split-Path -Parent $PSScriptRoot
    $progId = [Guid]::NewGuid().ToString('N')
    $dlProgressFile = Join-Path ([System.IO.Path]::GetTempPath()) ('nscd_upd_prog_' + $progId + '.json')
    $dlCancelFile = Join-Path ([System.IO.Path]::GetTempPath()) ('nscd_upd_cancel_' + $progId + '.flag')
    $script:ActiveUpdateCancelFile = $dlCancelFile
    if (Get-Command Write-NSCloudLog -ErrorAction SilentlyContinue) {
        Write-NSCloudLog -Severity 'Info' -Operation 'update' -Message "Starting verified update download for v$($info.LatestVersion)."
    }
    $waitPids = @($PID)
    try {
        foreach ($procName in @('NSCloudDrive', 'NSCloudDrive.TeraBoxBridge')) {
            foreach ($dp in @(Get-Process -Name $procName -ErrorAction SilentlyContinue)) {
                if ($dp.Id -ne $PID) { $waitPids += [int]$dp.Id }
            }
        }
    } catch { }
    $dlWorker = Start-NSBackgroundOperation -ScriptBlock {
        param($rootPath, $ver, $assetUrl, $shaUrl, $installDir, $pidsToWait, $progressPath, $cancelPath)
        . (Join-Path $rootPath 'services\UpdateCheckerService.ps1')
        return (Install-VerifiedWindowsUpdate -Version $ver -AssetUrl $assetUrl -Sha256Url $shaUrl -InstallDirectory $installDir -WaitProcessIds $pidsToWait -ProgressFile $progressPath -CancelFile $cancelPath)
    } -ArgumentList @($sourceRoot, [string]$info.LatestVersion, [string]$info.AssetUrl, [string]$info.Sha256Url, $installRoot, $waitPids, $dlProgressFile, $dlCancelFile)
    $dlTimer = [System.Windows.Threading.DispatcherTimer]::new()
    $dlTimer.Interval = [TimeSpan]::FromMilliseconds(300)
    [void]$script:ActiveUpdateTimers.Add($dlTimer)
    $dlState = @{
        Worker = $dlWorker
        Timer = $dlTimer
        ProgressFile = $dlProgressFile
        CancelFile = $dlCancelFile
        StartedAt = [DateTime]::UtcNow
        LastBytes = [int64]-1
        LastEventCount = 0
        TargetVersion = [string]$info.LatestVersion
    }
    $dlTimer.Add_Tick({
        $btn = Get-Variable -Name 'updateNowBtn' -ValueOnly -ErrorAction SilentlyContinue
        $sub = Get-Variable -Name 'updateBannerSubtitle' -ValueOnly -ErrorAction SilentlyContinue
        $pBar = Get-Variable -Name 'updateProgressBar' -ValueOnly -ErrorAction SilentlyContinue
        $sTxt = Get-Variable -Name 'updateStageText' -ValueOnly -ErrorAction SilentlyContinue
        $lImg = Get-Variable -Name 'updateLoopImg' -ValueOnly -ErrorAction SilentlyContinue
        $dBox = Get-Variable -Name 'updateDetailsBox' -ValueOnly -ErrorAction SilentlyContinue
        $mLbl = Get-Variable -Name 'updateMetaLabel' -ValueOnly -ErrorAction SilentlyContinue
        $cBtn = Get-Variable -Name 'updateCancelBtn' -ValueOnly -ErrorAction SilentlyContinue
        try {
            if (-not (Test-NSBackgroundOperationCompleted $dlState.Worker)) {
                $elapsedSec = [Math]::Round(([DateTime]::UtcNow - $dlState.StartedAt).TotalSeconds, 1)
                if (Test-Path -LiteralPath $dlState.ProgressFile -PathType Leaf) {
                    try {
                        $pJson = (Get-Content -LiteralPath $dlState.ProgressFile -Raw -ErrorAction SilentlyContinue) | ConvertFrom-Json
                        if ($pJson) {
                            $stageName = if ($pJson.PSObject.Properties['Stage'] -and $pJson.Stage) { [string]$pJson.Stage } else { 'connecting' }
                            $msgText = if ($pJson.PSObject.Properties['Message'] -and $pJson.Message) { [string]$pJson.Message } else { '' }
                            $pct = if ($pJson.PSObject.Properties['Percent'] -and $null -ne $pJson.Percent) { [int]$pJson.Percent } else { -1 }
                            $br = if ($pJson.PSObject.Properties['BytesRead'] -and $null -ne $pJson.BytesRead) { [int64]$pJson.BytesRead } else { [int64]0 }
                            $tb = if ($pJson.PSObject.Properties['TotalBytes'] -and $null -ne $pJson.TotalBytes) { [int64]$pJson.TotalBytes } else { [int64]-1 }
                            $spd = if ($pJson.PSObject.Properties['SpeedBytesPerSec'] -and $null -ne $pJson.SpeedBytesPerSec) { [double]$pJson.SpeedBytesPerSec } else { 0 }
                            $hostStr = if ($pJson.PSObject.Properties['Host'] -and $pJson.Host) { [string]$pJson.Host } else { '' }
                            $httpCode = if ($pJson.PSObject.Properties['HttpStatus'] -and $null -ne $pJson.HttpStatus) { [int]$pJson.HttpStatus } else { 0 }
                            $stageUpper = switch ($stageName) {
                                'connecting' { 'CONNECTING' }
                                'checksum_download' { 'CHECKSUM' }
                                'package_download' { 'DOWNLOADING' }
                                'verifying_sha256' { 'VERIFYING' }
                                'extracting' { 'EXTRACTING' }
                                'staging_ready' { 'STAGED' }
                                'retrying' { 'RETRYING' }
                                'cancelled' { 'CANCELLED' }
                                'failed' { 'FAILED' }
                                default { $stageName.ToUpperInvariant() }
                            }
                            if ($sTxt) { $sTxt.Text = $stageUpper }
                            if ($lImg) {
                                $poseName = switch ($stageName) {
                                    'verifying_sha256' { 'backup' }
                                    'extracting' { 'docs' }
                                    'staging_ready' { 'thank-you' }
                                    'retrying' { 'oops' }
                                    'cancelled' { 'oops' }
                                    'failed' { 'bug-hunt' }
                                    default { 'download' }
                                }
                                Set-LoopMascotPose -ImageControl $lImg -Pose $poseName
                            }
                            if ($sub -and -not [string]::IsNullOrWhiteSpace($msgText)) { $sub.Text = $msgText }
                            if ($pBar) {
                                if ($pct -ge 0 -and ($stageName -eq 'package_download' -or $stageName -eq 'extracting' -or $stageName -eq 'staging_ready')) {
                                    $pBar.IsIndeterminate = $false
                                    $pBar.Value = [Math]::Max(0, [Math]::Min(100, $pct))
                                } else {
                                    $pBar.IsIndeterminate = $true
                                }
                            }
                            if ($btn) {
                                $btn.Content = if ($stageName -eq 'package_download' -and $pct -ge 0) { "$pct%" } elseif ($stageName -eq 'extracting' -and $pct -ge 0) { "Extract $pct%" } elseif ($stageName -eq 'verifying_sha256') { 'Verifying' } else { 'Working...' }
                            }
                            if ($mLbl) {
                                $metaParts = @()
                                if ($hostStr) { $metaParts += "Host: $hostStr" }
                                if ($httpCode -gt 0) { $metaParts += "HTTP $httpCode" }
                                if ($br -gt 0) {
                                    $mbR = [Math]::Round($br / 1MB, 2)
                                    $metaParts += if ($tb -gt 0) { "$mbR / $([Math]::Round($tb / 1MB, 2)) MB" } else { "$mbR MB" }
                                }
                                if ($spd -gt 1024) { $metaParts += "$([Math]::Round($spd / 1MB, 2)) MB/s" }
                                $metaParts += "Elapsed: ${elapsedSec}s"
                                $mLbl.Text = ($metaParts -join '  |  ')
                            }
                            if ($dBox -and $pJson.PSObject.Properties['Events'] -and $pJson.Events) {
                                $evArr = @($pJson.Events)
                                if ($evArr.Count -gt 0) {
                                    $dBox.Text = ($evArr -join [Environment]::NewLine)
                                    $dBox.ScrollToEnd()
                                }
                            }
                        }
                    } catch { }
                } elseif ($elapsedSec -ge 6) {
                    if ($sub) { $sub.Text = "Connecting to GitHub Releases (${elapsedSec}s elapsed, automatic retry enabled)..." }
                }
                return
            }
            $dlState.Timer.Stop()
            $null = $script:ActiveUpdateTimers.Remove($dlState.Timer)
            $script:ActiveUpdateCancelFile = ''
            if ($cBtn) { $cBtn.Visibility = [System.Windows.Visibility]::Collapsed }
            try { if (Test-Path -LiteralPath $dlState.ProgressFile) { Remove-Item -LiteralPath $dlState.ProgressFile -Force -ErrorAction SilentlyContinue } } catch { }
            try { if (Test-Path -LiteralPath $dlState.CancelFile) { Remove-Item -LiteralPath $dlState.CancelFile -Force -ErrorAction SilentlyContinue } } catch { }
            $completed = Complete-NSBackgroundOperation $dlState.Worker
            $resObj = $completed.Output
            $res = if ($resObj -and @($resObj).Count -gt 0) { @($resObj)[-1] } else { $null }
            if ($dBox -and $res -and $res.PSObject.Properties['Events'] -and $res.Events) {
                $dBox.Text = (@($res.Events) -join [Environment]::NewLine)
                $dBox.ScrollToEnd()
            } elseif ($dBox -and $res -and $res -is [System.Collections.IDictionary] -and $res.Contains('Events') -and $res['Events']) {
                $dBox.Text = (@($res['Events']) -join [Environment]::NewLine)
                $dBox.ScrollToEnd()
            }
            if ($res -and $res.Ok -and $res.UpdaterScript) {
                if ($pBar) { $pBar.IsIndeterminate = $false; $pBar.Value = 100 }
                if ($sTxt) { $sTxt.Text = 'VERIFIED' }
                if ($lImg) { Set-LoopMascotPose -ImageControl $lImg -Pose 'thank-you' }
                if ($sub) { $sub.Text = 'SHA-256 checksum verified! Restarting to apply update...' }
                if (Get-Command Write-NSCloudLog -ErrorAction SilentlyContinue) {
                    $dlMb = if ($res.Contains('BytesDownloaded')) { [Math]::Round([int64]$res['BytesDownloaded'] / 1MB, 2) } else { 0 }
                    $ent = if ($res.Contains('ExtractedEntries')) { [int]$res['ExtractedEntries'] } else { 0 }
                    $dur = if ($res.Contains('DurationMs')) { [int]$res['DurationMs'] } else { -1 }
                    Write-NSCloudLog -Severity 'Info' -Operation 'update' -DurationMilliseconds $dur -Message "Update v$($dlState.TargetVersion) verified ($dlMb MB, $ent files). Launching updater script."
                }
                try {
                    $updaterPath = [string]$res.UpdaterScript
                    if (-not (Test-Path -LiteralPath $updaterPath -PathType Leaf)) {
                        throw "Updater script not found at $updaterPath"
                    }
                    $psExe = Join-Path ([Environment]::GetFolderPath('System')) 'WindowsPowerShell\v1.0\powershell.exe'
                    if (-not (Test-Path -LiteralPath $psExe -PathType Leaf)) { $psExe = 'powershell.exe' }
                    $quotedUpdater = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $updaterPath.Replace('"', '\"') + '"'
                    $uPsi = New-Object System.Diagnostics.ProcessStartInfo
                    $uPsi.FileName = $psExe
                    $uPsi.Arguments = $quotedUpdater
                    $uPsi.WorkingDirectory = [System.IO.Path]::GetTempPath()
                    $uPsi.UseShellExecute = $true
                    $uPsi.WindowStyle = [System.Diagnostics.ProcessWindowStyle]::Hidden
                    $uProc = $null
                    try {
                        $uProc = [System.Diagnostics.Process]::Start($uPsi)
                    } catch {
                        $uPsi.UseShellExecute = $false
                        $uPsi.CreateNoWindow = $true
                        $uProc = [System.Diagnostics.Process]::Start($uPsi)
                    }
                    if ($null -eq $uProc) {
                        throw 'OS returned null updater process.'
                    }
                    Start-Sleep -Milliseconds 150
                    if ($uProc.HasExited -and $uProc.ExitCode -ne 0) {
                        throw "Updater exited immediately with code $($uProc.ExitCode)."
                    }
                    if (Get-Command Write-NSCloudLog -ErrorAction SilentlyContinue) {
                        Write-NSCloudLog -Severity 'Info' -Operation 'update' -Message "Launched detached updater PID=$($uProc.Id) ($updaterPath)."
                    }
                } catch {
                    if ($sTxt) { $sTxt.Text = 'FAILED' }
                    if ($sub) { $sub.Text = "Could not launch updater script: $($_.Exception.Message). Opening release page instead." }
                    if (Get-Command Write-NSCloudLog -ErrorAction SilentlyContinue) {
                        Write-NSCloudLog -Severity 'Error' -Operation 'update' -Message "Failed to launch updater script: $($_.Exception.Message)"
                    }
                    try { Start-Process 'https://github.com/naborajs/CloudDrive/releases/latest' | Out-Null } catch { }
                    if ($btn) { $btn.IsEnabled = $true; $btn.Content = 'Update Now' }
                    return
                }
                try {
                    $exitEvt = $null
                    if ([System.Threading.EventWaitHandle]::TryOpenExisting('Local\NSCloudDrive_DaemonExit_Event', [ref]$exitEvt)) {
                        $exitEvt.Set() | Out-Null
                        $exitEvt.Dispose()
                    }
                } catch { }
                try { [System.Windows.Application]::Current.Shutdown() } catch { [Environment]::Exit(0) }
            } else {
                $reason = if ($res -and $res.Reason) { [string]$res.Reason } else { 'unknown_error' }
                $errDet = if ($res -and $res -is [System.Collections.IDictionary] -and $res.Contains('ErrorDetail') -and $res['ErrorDetail']) { [string]$res['ErrorDetail'] } else { '' }
                if ($pBar) { $pBar.IsIndeterminate = $false; $pBar.Visibility = [System.Windows.Visibility]::Collapsed }
                if ($reason -eq 'cancelled') {
                    if ($sTxt) { $sTxt.Text = 'CANCELLED' }
                    if ($lImg) { Set-LoopMascotPose -ImageControl $lImg -Pose 'oops' }
                    if ($sub) { $sub.Text = 'Update cancelled cleanly. Your current version and drives were untouched.' }
                    if (Get-Command Write-NSCloudLog -ErrorAction SilentlyContinue) {
                        Write-NSCloudLog -Severity 'Info' -Operation 'update' -Message "Update v$($dlState.TargetVersion) cancelled by user."
                    }
                } else {
                    if ($sTxt) { $sTxt.Text = 'FAILED' }
                    if ($lImg) { Set-LoopMascotPose -ImageControl $lImg -Pose 'bug-hunt' }
                    $detailTxt = if ($errDet) { ": $errDet" } else { '' }
                    if ($sub) { $sub.Text = "Update stopped ($reason$detailTxt). Open Details or Logs tab for full info." }
                    if (Get-Command Write-NSCloudLog -ErrorAction SilentlyContinue) {
                        Write-NSCloudLog -Severity 'Error' -Operation 'update' -Message "Update v$($dlState.TargetVersion) stopped ($reason$detailTxt)."
                    }
                }
                if ($btn) { $btn.IsEnabled = $true; $btn.Content = 'Retry Update' }
            }
        } catch {
            try { $dlState.Timer.Stop() } catch { }
            try { $null = $script:ActiveUpdateTimers.Remove($dlState.Timer) } catch { }
            $script:ActiveUpdateCancelFile = ''
            if ($cBtn) { $cBtn.Visibility = [System.Windows.Visibility]::Collapsed }
            try { Stop-NSBackgroundOperation $dlState.Worker } catch { }
            try { if (Test-Path -LiteralPath $dlState.ProgressFile) { Remove-Item -LiteralPath $dlState.ProgressFile -Force -ErrorAction SilentlyContinue } } catch { }
            try { if (Test-Path -LiteralPath $dlState.CancelFile) { Remove-Item -LiteralPath $dlState.CancelFile -Force -ErrorAction SilentlyContinue } } catch { }
            if ($pBar) { $pBar.IsIndeterminate = $false; $pBar.Visibility = [System.Windows.Visibility]::Collapsed }
            if ($sTxt) { $sTxt.Text = 'FAILED' }
            if ($sub) { $sub.Text = "Update failed unexpectedly: $($_.Exception.Message)" }
            if (Get-Command Write-NSCloudLog -ErrorAction SilentlyContinue) {
                Write-NSCloudLog -Severity 'Error' -Operation 'update' -Message "Update timer error: $($_.Exception.Message)"
            }
            if ($btn) { $btn.IsEnabled = $true; $btn.Content = 'Retry Update' }
        }
    }.GetNewClosure())
    $dlTimer.Start()
})

# --- Overall Drives Summary Banner ---
$drivesSummaryBanner = [System.Windows.Controls.Border]::new()
$drivesSummaryBanner.CornerRadius = [System.Windows.CornerRadius]::new(8)
$drivesSummaryBanner.Padding = [System.Windows.Thickness]::new(14, 10, 14, 10)
$drivesSummaryBanner.Margin = [System.Windows.Thickness]::new(0, 0, 0, 10)
$drivesSummaryBanner.BorderThickness = [System.Windows.Thickness]::new(1)
$bannerGrid = [System.Windows.Controls.Grid]::new()
$drivesSummaryBanner.Child = $bannerGrid
$bCol0 = [System.Windows.Controls.ColumnDefinition]::new(); $bCol0.Width = [System.Windows.GridLength]::Auto
$bCol1 = [System.Windows.Controls.ColumnDefinition]::new(); $bCol1.Width = [System.Windows.GridLength]::new(1, [System.Windows.GridUnitType]::Star)
$bCol2 = [System.Windows.Controls.ColumnDefinition]::new(); $bCol2.Width = [System.Windows.GridLength]::Auto
$bannerGrid.ColumnDefinitions.Add($bCol0)
$bannerGrid.ColumnDefinitions.Add($bCol1)
$bannerGrid.ColumnDefinitions.Add($bCol2)

$bannerIcon = New-Label ([char]::ConvertFromUtf32(0x25CF)) 14 $script:Palette.PillMounted $true
$bannerIcon.VerticalAlignment = 'Center'
$bannerIcon.Margin = [System.Windows.Thickness]::new(0, 0, 10, 0)
[System.Windows.Controls.Grid]::SetColumn($bannerIcon, 0)
$bannerGrid.Children.Add($bannerIcon) | Out-Null

$bannerLoopImg = New-LoopMascotImage -Pose 'welcome' -Size 38 -DecodeWidth 96
$bannerLoopImg.Margin = [System.Windows.Thickness]::new(0, 0, 10, 0)
$bannerLoopImg.Visibility = [System.Windows.Visibility]::Collapsed
[System.Windows.Controls.Grid]::SetColumn($bannerLoopImg, 0)
$bannerGrid.Children.Add($bannerLoopImg) | Out-Null

$bannerTextStack = [System.Windows.Controls.StackPanel]::new()
$bannerTextStack.VerticalAlignment = 'Center'
[System.Windows.Controls.Grid]::SetColumn($bannerTextStack, 1)
$bannerGrid.Children.Add($bannerTextStack) | Out-Null

$bannerTitle = New-Label 'All drives connected' 13 $script:Palette.TextPrimary $true
$bannerTextStack.Children.Add($bannerTitle) | Out-Null
$bannerSubtitle = New-Label 'All virtual cloud drives are active in Windows File Explorer.' 11 $script:Palette.TextSecondary
$bannerTextStack.Children.Add($bannerSubtitle) | Out-Null

$bannerChipsStack = [System.Windows.Controls.StackPanel]::new()
$bannerChipsStack.Orientation = 'Horizontal'
$bannerChipsStack.VerticalAlignment = 'Center'
[System.Windows.Controls.Grid]::SetColumn($bannerChipsStack, 2)
$bannerGrid.Children.Add($bannerChipsStack) | Out-Null

$content.Children.Add($drivesSummaryBanner) | Out-Null

# --- 3-Step Setup Checklist (Zeigarnik) & "Protected & Saved" Piggy Bank Card ---
$habitCard = [System.Windows.Controls.Border]::new()
$habitCard.CornerRadius = [System.Windows.CornerRadius]::new(8)
$habitCard.Padding = [System.Windows.Thickness]::new(14, 10, 14, 10)
$habitCard.Margin = [System.Windows.Thickness]::new(0, 0, 0, 10)
$habitCard.BorderThickness = [System.Windows.Thickness]::new(1)
$habitCard.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBg)
$habitCard.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBorder)

$habitOuter = [System.Windows.Controls.StackPanel]::new()
$habitCard.Child = $habitOuter

$habitHeaderDock = [System.Windows.Controls.DockPanel]::new()
$habitOuter.Children.Add($habitHeaderDock) | Out-Null

$habitDismissBtn = [System.Windows.Controls.Button]::new()
$habitDismissBtn.Content = 'x'
$habitDismissBtn.Padding = [System.Windows.Thickness]::new(6, 1, 6, 1)
$habitDismissBtn.Background = [System.Windows.Media.Brushes]::Transparent
$habitDismissBtn.BorderThickness = [System.Windows.Thickness]::new(0)
$habitDismissBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextSecondary)
$habitDismissBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$habitDismissBtn.ToolTip = 'Dismiss setup checklist'
[System.Windows.Controls.DockPanel]::SetDock($habitDismissBtn, 'Right')
$habitHeaderDock.Children.Add($habitDismissBtn) | Out-Null

$habitLoopImg = New-LoopMascotImage -Pose 'welcome' -Size 34 -DecodeWidth 96
$habitLoopImg.Margin = [System.Windows.Thickness]::new(0, 0, 10, 0)
[System.Windows.Controls.DockPanel]::SetDock($habitLoopImg, 'Left')
$habitHeaderDock.Children.Add($habitLoopImg) | Out-Null

$habitTitleStack = [System.Windows.Controls.StackPanel]::new()
$habitTitleStack.VerticalAlignment = 'Center'
$habitTitle = New-Label 'Quick start with Loop (0/3)' 12.5 $script:Palette.TextPrimary $true
$habitSubtitle = New-Label 'Protected & Saved tracks your real local backups, duplicates skipped, and space freed.' 10.5 $script:Palette.TextSecondary
$habitSubtitle.TextWrapping = 'Wrap'
$habitTitleStack.Children.Add($habitTitle) | Out-Null
$habitTitleStack.Children.Add($habitSubtitle) | Out-Null
$habitHeaderDock.Children.Add($habitTitleStack) | Out-Null

$habitStepsRow = [System.Windows.Controls.WrapPanel]::new()
$habitStepsRow.Orientation = 'Horizontal'
$habitStepsRow.Margin = [System.Windows.Thickness]::new(44, 8, 0, 0)
$habitOuter.Children.Add($habitStepsRow) | Out-Null

$habitMetricsRow = [System.Windows.Controls.WrapPanel]::new()
$habitMetricsRow.Orientation = 'Horizontal'
$habitMetricsRow.Margin = [System.Windows.Thickness]::new(44, 6, 0, 0)
$habitOuter.Children.Add($habitMetricsRow) | Out-Null

$habitDismissBtn.Add_Click({
    try {
        $script:Settings['DismissedSetupChecklist'] = $true
        Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
        $habitStepsRow.Visibility = [System.Windows.Visibility]::Collapsed
        $habitDismissBtn.Visibility = [System.Windows.Visibility]::Collapsed
        if (Get-Command Update-HabitProgressCard -ErrorAction SilentlyContinue) {
            Update-HabitProgressCard -AccountsCount @(Get-CloudAccounts).Count
        }
    } catch { }
})

function Update-HabitProgressCard {
    param([int]$AccountsCount = 0)
    try {
        if (-not (Get-Command Get-SetupChecklistSnapshot -ErrorAction SilentlyContinue)) { return }
        $snap = Get-SetupChecklistSnapshot -Settings $script:Settings -MountedOrSavedAccountsCount $AccountsCount
        $sum = $snap.Summary
        $hasSavings = ($sum.TotalBackedUpBytes -gt 0 -or $sum.VerifiedFilesCount -gt 0 -or $sum.DuplicatesSkippedCount -gt 0 -or $sum.CacheReclaimedBytes -gt 0 -or $sum.ProtectedDays -gt 0)
        $showSteps = (-not $snap.Dismissed) -and (-not $snap.AllComplete)

        if (-not $showSteps -and -not $hasSavings -and -not $snap.AllComplete) {
            $habitCard.Visibility = [System.Windows.Visibility]::Collapsed
            return
        }
        $habitCard.Visibility = [System.Windows.Visibility]::Visible

        if ($showSteps) {
            $habitTitle.Text = [string]$snap.Headline
            $habitSubtitle.Text = 'Finish these 3 quick steps to unlock full multi-device protection.'
            Set-LoopMascotPose -ImageControl $habitLoopImg -Pose ([string]$snap.LoopPose)
            $habitDismissBtn.Visibility = [System.Windows.Visibility]::Visible
            $habitStepsRow.Visibility = [System.Windows.Visibility]::Visible
            $habitStepsRow.Children.Clear()
            foreach ($st in $snap.Steps) {
                $pill = [System.Windows.Controls.Border]::new()
                $pill.CornerRadius = [System.Windows.CornerRadius]::new(6)
                $pill.Padding = [System.Windows.Thickness]::new(8, 3, 8, 3)
                $pill.Margin = [System.Windows.Thickness]::new(0, 0, 8, 4)
                $pill.BorderThickness = [System.Windows.Thickness]::new(1)
                $pCol = if ($st.Done) { '#10B981' } else { $script:Palette.CardBorder }
                $pill.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($pCol)
                $pill.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
                $mark = if ($st.Done) { '[x] ' } else { '[ ] ' }
                $lbl = New-Label ($mark + [string]$st.Title) 10.5 $(if ($st.Done) { '#10B981' } else { $script:Palette.TextPrimary }) $st.Done
                $pill.Child = $lbl
                $habitStepsRow.Children.Add($pill) | Out-Null
            }
        } else {
            $habitTitle.Text = 'Protected & Saved'
            $habitSubtitle.Text = if ($snap.AllComplete) { 'Setup complete (3/3). Real local history on this PC.' } else { 'Real local history on this PC.' }
            Set-LoopMascotPose -ImageControl $habitLoopImg -Pose 'thank-you'
            $habitDismissBtn.Visibility = [System.Windows.Visibility]::Collapsed
            $habitStepsRow.Visibility = [System.Windows.Visibility]::Collapsed
            if ($snap.AllComplete -and -not $snap.Celebrated) {
                $script:Settings['SetupChecklistCelebrated'] = $true
                try { Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues } catch { }
            }
        }

        $habitMetricsRow.Children.Clear()
        $metrics = @(
            @{ L = 'Backed Up'; V = (Format-HabitBytes -Bytes ([int64]$sum.TotalBackedUpBytes)) },
            @{ L = 'Verified Files'; V = ([string]$sum.VerifiedFilesCount) },
            @{ L = 'Duplicates Skipped'; V = ("$($sum.DuplicatesSkippedCount) ($(Format-HabitBytes -Bytes ([int64]$sum.DuplicatesSavedBytes)))") },
            @{ L = 'Cache Freed'; V = (Format-HabitBytes -Bytes ([int64]$sum.CacheReclaimedBytes)) },
            @{ L = 'Days Active'; V = ([string]$sum.ProtectedDays) }
        )
        foreach ($m in $metrics) {
            $box = [System.Windows.Controls.Border]::new()
            $box.CornerRadius = [System.Windows.CornerRadius]::new(6)
            $box.Padding = [System.Windows.Thickness]::new(8, 4, 8, 4)
            $box.Margin = [System.Windows.Thickness]::new(0, 0, 8, 4)
            $box.BorderThickness = [System.Windows.Thickness]::new(1)
            $box.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBorder)
            $box.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
            $sp = [System.Windows.Controls.StackPanel]::new()
            $sp.Orientation = 'Horizontal'
            $vl = New-Label ($m.V + ' ') 10.5 $script:Palette.TextPrimary $true
            $kl = New-Label $m.L 10 $script:Palette.TextSecondary
            $sp.Children.Add($vl) | Out-Null
            $sp.Children.Add($kl) | Out-Null
            $box.Child = $sp
            $habitMetricsRow.Children.Add($box) | Out-Null
        }
        $habitMetricsRow.Visibility = if ($hasSavings) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    } catch { }
}

$content.Children.Add($habitCard) | Out-Null

# ==============================================================================
# CONNECTED MOBILE COMPANION CARD (Home Page - single-glance phone status & revoke)
# ==============================================================================
$mobileCompanionCard = [System.Windows.Controls.Border]::new()
$mobileCompanionCard.CornerRadius = [System.Windows.CornerRadius]::new(10)
$mobileCompanionCard.Padding = [System.Windows.Thickness]::new(14, 10, 14, 10)
$mobileCompanionCard.Margin = [System.Windows.Thickness]::new(0, 0, 0, 10)
$mobileCompanionCard.BorderThickness = [System.Windows.Thickness]::new(1)
$mobileCompanionCard.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBg)
$mobileCompanionCard.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBorder)

$mcGrid = [System.Windows.Controls.Grid]::new()
$mcCol0 = [System.Windows.Controls.ColumnDefinition]::new(); $mcCol0.Width = [System.Windows.GridLength]::Auto
$mcCol1 = [System.Windows.Controls.ColumnDefinition]::new(); $mcCol1.Width = [System.Windows.GridLength]::new(1, [System.Windows.GridUnitType]::Star)
$mcCol2 = [System.Windows.Controls.ColumnDefinition]::new(); $mcCol2.Width = [System.Windows.GridLength]::Auto
$mcGrid.ColumnDefinitions.Add($mcCol0)
$mcGrid.ColumnDefinitions.Add($mcCol1)
$mcGrid.ColumnDefinitions.Add($mcCol2)
$mobileCompanionCard.Child = $mcGrid

$mcDot = New-Label ([char]::ConvertFromUtf32(0x25CF)) 13 '#64748B' $true
$mcDot.VerticalAlignment = 'Center'
$mcDot.Margin = [System.Windows.Thickness]::new(0, 0, 10, 0)
[System.Windows.Controls.Grid]::SetColumn($mcDot, 0)
$mcGrid.Children.Add($mcDot) | Out-Null

$mcTextStack = [System.Windows.Controls.StackPanel]::new()
$mcTextStack.VerticalAlignment = 'Center'
[System.Windows.Controls.Grid]::SetColumn($mcTextStack, 1)
$mcGrid.Children.Add($mcTextStack) | Out-Null
$mcTitleLbl = New-Label 'No mobile device connected' 12.5 $script:Palette.TextPrimary $true
$mcSubLbl = New-Label 'Click Pair Phone to connect your Android device over X25519 QR.' 11 $script:Palette.TextSecondary
$mcTextStack.Children.Add($mcTitleLbl) | Out-Null
$mcTextStack.Children.Add($mcSubLbl) | Out-Null

$mcBtns = [System.Windows.Controls.StackPanel]::new()
$mcBtns.Orientation = 'Horizontal'
$mcBtns.VerticalAlignment = 'Center'
[System.Windows.Controls.Grid]::SetColumn($mcBtns, 2)
$mcGrid.Children.Add($mcBtns) | Out-Null

$mcManageBtn = [System.Windows.Controls.Button]::new()
$mcManageBtn.Content = 'Manage'
$mcManageBtn.FontWeight = 'SemiBold'
$mcManageBtn.FontSize = 11.5
$mcManageBtn.Padding = [System.Windows.Thickness]::new(11, 5, 11, 5)
$mcManageBtn.Margin = [System.Windows.Thickness]::new(0, 0, 6, 0)
$mcManageBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#2563EB')
$mcManageBtn.Foreground = [System.Windows.Media.Brushes]::White
$mcManageBtn.BorderThickness = [System.Windows.Thickness]::new(0)
$mcManageBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$mcManageBtn.Add_Click({
    try { Show-PairMobileDeviceModal -Owner $window } catch { }
})
$mcBtns.Children.Add($mcManageBtn) | Out-Null

$mcRevokeBtn = [System.Windows.Controls.Button]::new()
$mcRevokeBtn.Content = 'Revoke'
$mcRevokeBtn.FontWeight = 'SemiBold'
$mcRevokeBtn.FontSize = 11.5
$mcRevokeBtn.Padding = [System.Windows.Thickness]::new(11, 5, 11, 5)
$mcRevokeBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#DC2626')
$mcRevokeBtn.Foreground = [System.Windows.Media.Brushes]::White
$mcRevokeBtn.BorderThickness = [System.Windows.Thickness]::new(0)
$mcRevokeBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$mcRevokeBtn.Visibility = 'Collapsed'
$mcRevokeBtn.Tag = ''
$mcRevokeBtn.Add_Click({
    $devId = [string]$mcRevokeBtn.Tag
    if ([string]::IsNullOrWhiteSpace($devId)) { return }
    $srvInfo = Get-CompanionServerInfo
    if ($srvInfo.Running) {
        try { $null = Invoke-CompanionAdminRequest -Method 'DELETE' -Path "/api/v1/devices/$devId" } catch { }
    }
    $null = Remove-CompanionPairedDevice -DeviceId $devId
    Update-MobileCompanionCard
})
$mcBtns.Children.Add($mcRevokeBtn) | Out-Null

$content.Children.Add($mobileCompanionCard) | Out-Null

function Update-MobileCompanionCard {
    try {
        $devices = @(Get-CompanionPairedDevices)
        $srv = Get-CompanionServerInfo
        $p = $script:Palette
        $mobileCompanionCard.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.CardBg)
        $mobileCompanionCard.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.CardBorder)
        $mcTitleLbl.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary)
        $mcSubLbl.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextSecondary)
        if ($devices.Count -eq 0) {
            $mcDot.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#64748B')
            $mcTitleLbl.Text = 'No mobile device connected'
            $mcSubLbl.Text = if ($srv.Running) { "Companion server listening on port $($srv.Port) - click Pair Phone to connect." } else { 'Click Pair Phone to connect your Android device over X25519 QR.' }
            $mcRevokeBtn.Visibility = 'Collapsed'
            $mcRevokeBtn.Tag = ''
            $mcManageBtn.Content = 'Pair Phone'
        } else {
            # Show most recently active mobile device on Home (extra devices accessible via Manage)
            $sorted = @($devices | Sort-Object { [string]$_.LastSeenAt } -Descending)
            $d = $sorted[0]
            $seenText = 'recently'
            if (-not [string]::IsNullOrWhiteSpace([string]$d.LastSeenAt)) {
                try {
                    $dtLocal = [DateTime]::Parse([string]$d.LastSeenAt).ToLocalTime()
                    $seenText = $dtLocal.ToString('dd MMM, hh:mm tt')
                } catch { }
            }
            $extra = if ($devices.Count -gt 1) { " (+$($devices.Count - 1) more in Manage)" } else { '' }
            $srvText = if ($srv.Running) { "Server Live (:$($srv.Port))" } else { 'Server Standby' }
            $mcDot.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($(if ($srv.Running) { '#10B981' } else { '#F59E0B' }))
            $mcTitleLbl.Text = "Connected Mobile: $($d.Name) [$($d.Mode)]$extra"
            $mcSubLbl.Text = "Last activity: $seenText  |  $srvText"
            $mcRevokeBtn.Tag = [string]$d.Id
            $mcRevokeBtn.Visibility = 'Visible'
            $mcManageBtn.Content = 'Manage'
        }
    } catch { }
}
Update-MobileCompanionCard

# ==============================================================================
# LIVE BACKGROUND TRANSFER ACTIVITY MONITOR
# ==============================================================================
$script:CurrentActiveTransferDrive = ''
$script:CurrentTransferPaused = $false
$script:CurrentTransferDirection = 'Unknown'
$script:LastVfsHydrationLogUtc = [DateTime]::MinValue
$script:LastVfsHydrationLogKey = ''
$script:ActiveTransferJobId = $null
$script:LastActiveTransferInfo = $null

function Toggle-ActiveTransferPause {
    if (-not $script:CurrentActiveTransferDrive) { return }
    # There is no per-file pause in rclone. Pausing a read-through hydration would
    # throttle the entire mount, so refuse instead of pretending to pause one file.
    if ($script:CurrentTransferDirection -in @('VfsCacheHydration', 'Unknown')) { return }
    if ($script:CurrentTransferPaused) {
        Set-VirtualDriveBandwidthLimit -DriveLetter $script:CurrentActiveTransferDrive -Rate 'off' | Out-Null
        $script:CurrentTransferPaused = $false
    } else {
        Set-VirtualDriveBandwidthLimit -DriveLetter $script:CurrentActiveTransferDrive -Rate '1B' | Out-Null
        $script:CurrentTransferPaused = $true
    }
    Update-LiveTransferActivity
}

function Stop-ActiveTransfer {
    if (-not $script:CurrentActiveTransferDrive) { return }
    # Only a real upload job can be cancelled. VFS hydration and unresolved activity
    # have no per-file cancel API; the only lever is a mount-wide throttle, which is
    # not a cancellation and must never be applied on the user's behalf.
    if ($script:CurrentTransferDirection -ne 'Upload') {
        # Background VFS read-cache hydration is not a queued transfer job.
        # Dismiss the live card display and reset the active transfer tracker so it does not persist on screen.
        $script:LastActiveTransferInfo = $null
        $script:CurrentActiveTransferDrive = ''
        $script:CurrentTransferDirection = 'Unknown'
        if ($null -ne $liveTransferCard) {
            $liveTransferCard.Visibility = [System.Windows.Visibility]::Collapsed
        }
        if ($null -ne $analyticsTransferCard) {
            $analyticsTransferCard.Visibility = [System.Windows.Visibility]::Collapsed
        }
        return
    }
    $drive = $script:CurrentActiveTransferDrive
    Set-VirtualDriveBandwidthLimit -DriveLetter $drive -Rate '1B' | Out-Null
    $script:CurrentTransferPaused = $true

    $targetName = if ($script:LastActiveTransferInfo -and $script:LastActiveTransferInfo.FileName) {
        $script:LastActiveTransferInfo.FileName
    } else { 'all active uploads' }

    $msg = "Would you like to cancel the active background transfer on drive ${drive}: ($targetName)?"
    $ans = [System.Windows.MessageBox]::Show($msg, "Cancel Cloud Upload", [System.Windows.MessageBoxButton]::YesNo, [System.Windows.MessageBoxImage]::Question)
    if ($ans -eq [System.Windows.MessageBoxResult]::Yes) {
        # 1. Halt virtual drive background transfer and freeze VFS queue
        Stop-VirtualDriveTransfer -DriveLetter $drive -FileName $targetName | Out-Null

        # 2. Stop active cloud transfer job if present
        if ($script:ActiveTransferJobId) {
            Stop-CloudTransfer -JobId $script:ActiveTransferJobId | Out-Null
            $script:ActiveTransferJobId = $null
        }

        # 3. Remove the temporary throttle applied for the cancellation prompt. Leaving
        # it at 1 B/s silently cripples every later read and upload on this mount.
        Set-VirtualDriveBandwidthLimit -DriveLetter $drive -Rate 'off' | Out-Null
        $script:CurrentTransferPaused = $false
        $script:LastActiveTransferInfo = $null
        $script:CurrentActiveTransferDrive = ''
        $script:CurrentTransferDirection = 'Unknown'

        if ($null -ne $liveTransferCard) {
            $liveTransferCard.Visibility = [System.Windows.Visibility]::Collapsed
        }

        if ($null -ne $analyticsTransferCard) {
            $analyticsTransferRoute.Text = "Source: Local SSD Cache " + [char]0x2192 + " Destination: Cloud Storage"
            $analyticsTransferFileName.Text = "Transfer cancelled by user."
            $analyticsTransferProgressBar.Value = 0.0
            $analyticsTransferProgressBar.IsIndeterminate = $false
            $analyticsTransferDetails.Text = "Transfer on drive ${drive}: was cancelled. Background upload halted."
            $analyticsTransferEta.Text = "Status: Cancelled"
            $analyticsTransferPauseBtn.IsEnabled = $false
            $analyticsTransferCancelBtn.IsEnabled = $false
            $analyticsTransferQueueStack.Children.Clear()
        }

        try {
            Write-NSCloudLog -Severity 'Info' -Operation 'transfer-cancel' -Message "Transfer on drive ${drive}: ($targetName) cancelled by user." -Recovered $true
        } catch { }

        Update-LiveTransferActivity
    } else {
        Set-VirtualDriveBandwidthLimit -DriveLetter $drive -Rate 'off' | Out-Null
        $script:CurrentTransferPaused = $false
    }
}

function Open-StagingCacheFolder {
    $dir = if ($script:DefaultCacheDirectory -and (Test-Path -LiteralPath $script:DefaultCacheDirectory)) {
        $script:DefaultCacheDirectory
    } else {
        Join-Path $env:LOCALAPPDATA 'NSCloudDrive'
    }
    try {
        [System.Diagnostics.Process]::Start('explorer.exe', "`"$dir`"") | Out-Null
    } catch { }
}

# Displays real-time upload progress, real network speed, and countdown ETAs
# whenever files are staged and actively uploading across network in the background.
$liveTransferCard = [System.Windows.Controls.Border]::new()
$liveTransferCard.CornerRadius = [System.Windows.CornerRadius]::new(8)
$liveTransferCard.Padding = [System.Windows.Thickness]::new(14, 12, 14, 12)
$liveTransferCard.Margin = [System.Windows.Thickness]::new(0, 0, 0, 10)
$liveTransferCard.BorderThickness = [System.Windows.Thickness]::new(1)
$liveTransferCard.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBg)
$liveTransferCard.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBorder)
$liveTransferCard.Visibility = [System.Windows.Visibility]::Collapsed

$liveTransferMainStack = [System.Windows.Controls.StackPanel]::new()
$liveTransferCard.Child = $liveTransferMainStack

# Header Row: Icon + File Name + Drive Badge + Live Countdown ETA
$ltHeaderGrid = [System.Windows.Controls.Grid]::new()
$ltCol0 = [System.Windows.Controls.ColumnDefinition]::new(); $ltCol0.Width = [System.Windows.GridLength]::new(1, [System.Windows.GridUnitType]::Star)
$ltCol1 = [System.Windows.Controls.ColumnDefinition]::new(); $ltCol1.Width = [System.Windows.GridLength]::Auto
$ltHeaderGrid.ColumnDefinitions.Add($ltCol0)
$ltHeaderGrid.ColumnDefinitions.Add($ltCol1)

$ltLeftStack = [System.Windows.Controls.StackPanel]::new()
$ltLeftStack.Orientation = [System.Windows.Controls.Orientation]::Horizontal
$ltLeftStack.VerticalAlignment = 'Center'
[System.Windows.Controls.Grid]::SetColumn($ltLeftStack, 0)

$ltIcon = New-Label ([char]::ConvertFromUtf32(0x2191)) 13 '#3B82F6' $true
$ltIcon.Margin = [System.Windows.Thickness]::new(0, 0, 8, 0)
$ltLeftStack.Children.Add($ltIcon) | Out-Null

$liveTransferFileName = New-Label 'Uploading file...' 13 $script:Palette.TextPrimary $true
$liveTransferFileName.TextTrimming = [System.Windows.TextTrimming]::CharacterEllipsis
$liveTransferFileName.MaxWidth = 360
$liveTransferFileName.Margin = [System.Windows.Thickness]::new(0, 0, 10, 0)
$ltLeftStack.Children.Add($liveTransferFileName) | Out-Null

$liveTransferDriveBadge = [System.Windows.Controls.Border]::new()
$liveTransferDriveBadge.CornerRadius = [System.Windows.CornerRadius]::new(4)
$liveTransferDriveBadge.Padding = [System.Windows.Thickness]::new(6, 2, 6, 2)
$liveTransferDriveBadge.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
$liveTransferDriveBadge.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBorder)
$liveTransferDriveBadge.BorderThickness = [System.Windows.Thickness]::new(1)
$liveTransferDriveBadgeText = New-Label 'T: TeraBox' 11 $script:Palette.TextSecondary $false
$liveTransferDriveBadge.Child = $liveTransferDriveBadgeText
$ltLeftStack.Children.Add($liveTransferDriveBadge) | Out-Null
$ltHeaderGrid.Children.Add($ltLeftStack) | Out-Null

$liveTransferEta = New-Label 'Calculating...' 12 '#3B82F6' $true
$liveTransferEta.VerticalAlignment = 'Center'
[System.Windows.Controls.Grid]::SetColumn($liveTransferEta, 1)
$ltHeaderGrid.Children.Add($liveTransferEta) | Out-Null
$liveTransferMainStack.Children.Add($ltHeaderGrid) | Out-Null

$liveTransferRoute = New-Label "From: Local SSD Cache (D:\CloudCache) $([char]0x2192) To: Cloud Storage" 11 $script:Palette.TextSecondary $false
$liveTransferRoute.Margin = [System.Windows.Thickness]::new(0, 2, 0, 0)
$liveTransferMainStack.Children.Add($liveTransferRoute) | Out-Null

# Row 2: Smooth Progress Bar
$liveTransferProgressBar = [System.Windows.Controls.ProgressBar]::new()
$liveTransferProgressBar.Height = 6
$liveTransferProgressBar.Margin = [System.Windows.Thickness]::new(0, 8, 0, 8)
$liveTransferProgressBar.Minimum = 0
$liveTransferProgressBar.Maximum = 100
$liveTransferProgressBar.Value = 0
$liveTransferProgressBar.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#3B82F6')
$liveTransferProgressBar.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBorder)
$liveTransferProgressBar.BorderThickness = [System.Windows.Thickness]::new(0)
$liveTransferMainStack.Children.Add($liveTransferProgressBar) | Out-Null

# Row 3: Live Details & Transparent Status
$ltFooterGrid = [System.Windows.Controls.Grid]::new()
$ltFCol0 = [System.Windows.Controls.ColumnDefinition]::new(); $ltFCol0.Width = [System.Windows.GridLength]::new(1, [System.Windows.GridUnitType]::Star)
$ltFCol1 = [System.Windows.Controls.ColumnDefinition]::new(); $ltFCol1.Width = [System.Windows.GridLength]::Auto
$ltFooterGrid.ColumnDefinitions.Add($ltFCol0)
$ltFooterGrid.ColumnDefinitions.Add($ltFCol1)

$liveTransferDetails = New-Label ("Uploading " + [char]0x2022 + " 0 B of 0 B (0%) " + [char]0x2022 + " 0 B/s (0.0 Mbps)") 11 $script:Palette.TextSecondary $false
[System.Windows.Controls.Grid]::SetColumn($liveTransferDetails, 0)
$ltFooterGrid.Children.Add($liveTransferDetails) | Out-Null

$liveTransferNote = New-Label "" 11 $script:Palette.TextSecondary $false
$liveTransferNote.Opacity = 0.75
$liveTransferNote.Visibility = [System.Windows.Visibility]::Collapsed
[System.Windows.Controls.Grid]::SetColumn($liveTransferNote, 1)
$ltFooterGrid.Children.Add($liveTransferNote) | Out-Null
$liveTransferMainStack.Children.Add($ltFooterGrid) | Out-Null

# Row 4: Controls (Pause/Resume, Cancel, View Staged Cache)
$ltControlsPanel = [System.Windows.Controls.StackPanel]::new()
$ltControlsPanel.Orientation = [System.Windows.Controls.Orientation]::Horizontal
$ltControlsPanel.Margin = [System.Windows.Thickness]::new(0, 8, 0, 0)

$ltPauseBtn = [System.Windows.Controls.Button]::new()
$ltPauseBtn.Content = [string][char]0x23F8 + ' Pause'
$ltPauseBtn.Padding = [System.Windows.Thickness]::new(10, 3, 10, 3)
$ltPauseBtn.Margin = [System.Windows.Thickness]::new(0, 0, 6, 0)
$ltPauseBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
$ltPauseBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBorder)
$ltPauseBtn.BorderThickness = [System.Windows.Thickness]::new(1)
$ltPauseBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$ltPauseBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$ltPauseBtn.Add_Click({ Toggle-ActiveTransferPause })
$ltControlsPanel.Children.Add($ltPauseBtn) | Out-Null

$ltCancelBtn = [System.Windows.Controls.Button]::new()
$ltCancelBtn.Content = [string][char]0x2715 + ' Cancel'
$ltCancelBtn.Padding = [System.Windows.Thickness]::new(10, 3, 10, 3)
$ltCancelBtn.Margin = [System.Windows.Thickness]::new(0, 0, 6, 0)
$ltCancelBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
$ltCancelBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBorder)
$ltCancelBtn.BorderThickness = [System.Windows.Thickness]::new(1)
$ltCancelBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$ltCancelBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$ltCancelBtn.Add_Click({ Stop-ActiveTransfer })
$ltControlsPanel.Children.Add($ltCancelBtn) | Out-Null

$ltOpenCacheBtn = [System.Windows.Controls.Button]::new()
$ltOpenCacheBtn.Content = 'Open Staging Cache'
$ltOpenCacheBtn.Padding = [System.Windows.Thickness]::new(10, 3, 10, 3)
$ltOpenCacheBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
$ltOpenCacheBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBorder)
$ltOpenCacheBtn.BorderThickness = [System.Windows.Thickness]::new(1)
$ltOpenCacheBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$ltOpenCacheBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$ltOpenCacheBtn.Add_Click({ Open-StagingCacheFolder })
$ltControlsPanel.Children.Add($ltOpenCacheBtn) | Out-Null

$liveTransferMainStack.Children.Add($ltControlsPanel) | Out-Null

$liveTransferQueuePanel = [System.Windows.Controls.StackPanel]::new()
$liveTransferQueuePanel.Margin = [System.Windows.Thickness]::new(0, 6, 0, 0)
$liveTransferMainStack.Children.Add($liveTransferQueuePanel) | Out-Null

$content.Children.Add($liveTransferCard) | Out-Null

# Saved accounts are the primary drive list. Provider-only entries are shown
# afterward only when an active mount cannot be reconciled to a saved account.
$accountsStack = [System.Windows.Controls.StackPanel]::new()
$content.Children.Add($accountsStack) | Out-Null

# --- Provider recovery container (Grid required by regression test suite) ---
$providersGrid = [System.Windows.Controls.Grid]::new()
$providersGrid.Margin = [System.Windows.Thickness]::new(0, 0, 0, 10)
$rowGd = [System.Windows.Controls.RowDefinition]::new()
$rowGd.Height = [System.Windows.GridLength]::Auto
$rowTb = [System.Windows.Controls.RowDefinition]::new()
$rowTb.Height = [System.Windows.GridLength]::Auto
$providersGrid.RowDefinitions.Add($rowGd)
$providersGrid.RowDefinitions.Add($rowTb)
$content.Children.Add($providersGrid) | Out-Null

$driveLetters = @('D','E','F','G','H','I','J','K','L','M','N','O','P','Q','R','S','T','U','V','W','X','Y','Z')

# Quick Icon Button Builder
function New-QuickIconButton([string]$Glyph, [string]$ToolTipText) {
    $btn = [System.Windows.Controls.Button]::new()
    $btn.Content = $Glyph
    $btn.FontFamily = 'Segoe UI Symbol, Segoe UI'
    $btn.FontSize = 13
    $btn.Width = 28
    $btn.Height = 28
    $btn.Margin = [System.Windows.Thickness]::new(4, 0, 0, 0)
    $btn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
    $btn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBorder)
    $btn.BorderThickness = [System.Windows.Thickness]::new(1)
    $btn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
    $btn.ToolTip = $ToolTipText
    $btn.Cursor = [System.Windows.Input.Cursors]::Hand
    return $btn
}

# ==============================================================================
# 1. GOOGLE DRIVE CARD (Air Live Drive Style)
# ==============================================================================
$gdCard = [System.Windows.Controls.Border]::new()
$gdCard.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBg)
$gdCard.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBorder)
$gdCard.BorderThickness = [System.Windows.Thickness]::new(1)
$gdCard.CornerRadius = [System.Windows.CornerRadius]::new(8)
$gdCard.Padding = [System.Windows.Thickness]::new(14, 12, 14, 12)
$gdCard.Margin = [System.Windows.Thickness]::new(0, 0, 0, 10)
[System.Windows.Controls.Grid]::SetRow($gdCard, 0)
$providersGrid.Children.Add($gdCard) | Out-Null

$gdGrid = [System.Windows.Controls.Grid]::new()
$gdCard.Child = $gdGrid
$gdCol0 = [System.Windows.Controls.ColumnDefinition]::new(); $gdCol0.Width = [System.Windows.GridLength]::Auto
$gdCol1 = [System.Windows.Controls.ColumnDefinition]::new(); $gdCol1.Width = [System.Windows.GridLength]::new(1, [System.Windows.GridUnitType]::Star)
$gdCol2 = [System.Windows.Controls.ColumnDefinition]::new(); $gdCol2.Width = [System.Windows.GridLength]::Auto
$gdGrid.ColumnDefinitions.Add($gdCol0)
$gdGrid.ColumnDefinitions.Add($gdCol1)
$gdGrid.ColumnDefinitions.Add($gdCol2)

# Col 0: Hard drive icon with Google Drive badge
$gdDiskIcon = New-AccountDiskIcon 'gdrive'
[System.Windows.Controls.Grid]::SetColumn($gdDiskIcon, 0)
$gdGrid.Children.Add($gdDiskIcon) | Out-Null

# Col 1: Account title, email/status, action controls row
$gdInfoStack = [System.Windows.Controls.StackPanel]::new()
$gdInfoStack.VerticalAlignment = 'Center'
[System.Windows.Controls.Grid]::SetColumn($gdInfoStack, 1)
$gdGrid.Children.Add($gdInfoStack) | Out-Null

$gdNameLabel = New-Label 'Google Drive' 15 $script:Palette.TextPrimary $true
$gdInfoStack.Children.Add($gdNameLabel) | Out-Null

$gdAccountText = New-Label 'Not connected' 11 $script:Palette.TextSecondary
$gdAccountText.Margin = [System.Windows.Thickness]::new(0, 1, 0, 6)
$gdInfoStack.Children.Add($gdAccountText) | Out-Null

# Action row: Connect button + "in" + Drive combo + Quick action buttons
$gdActionRow = [System.Windows.Controls.StackPanel]::new()
$gdActionRow.Orientation = 'Horizontal'
$gdActionRow.VerticalAlignment = 'Center'
$gdInfoStack.Children.Add($gdActionRow) | Out-Null

$gdActionBtn = [System.Windows.Controls.Button]::new()
$gdActionBtn.Content = 'Connect'
$gdActionBtn.Padding = [System.Windows.Thickness]::new(16, 5, 16, 5)
$gdActionBtn.Height = 28
$gdActionBtn.MinWidth = 85
$gdActionBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.Accent)
$gdActionBtn.Foreground = [System.Windows.Media.Brushes]::White
$gdActionBtn.FontWeight = [System.Windows.FontWeights]::SemiBold
$gdActionBtn.FontSize = 12
$gdActionBtn.BorderThickness = [System.Windows.Thickness]::new(0)
$gdActionBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$gdActionRow.Children.Add($gdActionBtn) | Out-Null

$gdInLabel = New-Label 'in' 12 $script:Palette.TextSecondary
$gdInLabel.VerticalAlignment = 'Center'
$gdInLabel.Margin = [System.Windows.Thickness]::new(8, 0, 8, 0)
$gdActionRow.Children.Add($gdInLabel) | Out-Null

$gdLetterCombo = [System.Windows.Controls.ComboBox]::new()
$gdLetterCombo.Width = 56
$gdLetterCombo.Height = 28
$gdLetterCombo.VerticalContentAlignment = 'Center'
foreach ($l in $driveLetters) { [void]$gdLetterCombo.Items.Add("$($l):") }
$gdLetterCombo.SelectedItem = "$($script:GDriveLetter):"
$gdLetterCombo.Add_SelectionChanged({
    if ($gdLetterCombo.SelectedItem) {
        $sel = $gdLetterCombo.SelectedItem.ToString().TrimEnd(':')
        Set-PreferredDriveLetter -ProviderId 'gdrive' -DriveLetter $sel
        $script:GDriveLetter = $sel
    }
})
$gdActionRow.Children.Add($gdLetterCombo) | Out-Null

$gdExplorerBtn = New-QuickIconButton ([char]::ConvertFromUtf32(0x1F4C1)) 'Open in Windows File Explorer'
$gdActionRow.Children.Add($gdExplorerBtn) | Out-Null

$gdSettingsBtn = New-QuickIconButton ([string][char]0x2699) 'Account Options'
$gdActionRow.Children.Add($gdSettingsBtn) | Out-Null

$gdUploadBtn = New-QuickIconButton ([string][char]0x2191) 'Upload Files'
$gdActionRow.Children.Add($gdUploadBtn) | Out-Null

$gdRemoveBtn = New-QuickIconButton ([string][char]0x2715) 'Disconnect and Remove'
$gdActionRow.Children.Add($gdRemoveBtn) | Out-Null

# Col 2: Storage usage, Progress bar, Status
$gdRightStack = [System.Windows.Controls.StackPanel]::new()
$gdRightStack.VerticalAlignment = 'Center'
$gdRightStack.HorizontalAlignment = 'Right'
$gdRightStack.Width = 220
$gdRightStack.Margin = [System.Windows.Thickness]::new(12, 0, 0, 0)
[System.Windows.Controls.Grid]::SetColumn($gdRightStack, 2)
$gdGrid.Children.Add($gdRightStack) | Out-Null

$gdQuotaText = New-Label '' 11 $script:Palette.TextSecondary
$gdQuotaText.HorizontalAlignment = 'Right'
$gdRightStack.Children.Add($gdQuotaText) | Out-Null

$gdStorageBar = [System.Windows.Controls.ProgressBar]::new()
$gdStorageBar.Height = 6
$gdStorageBar.Minimum = 0
$gdStorageBar.Maximum = 100
$gdStorageBar.Value = 0
$gdStorageBar.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.Accent)
$gdStorageBar.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.InputBorder)
$gdStorageBar.BorderThickness = [System.Windows.Thickness]::new(0)
$gdStorageBar.Margin = [System.Windows.Thickness]::new(0, 4, 0, 6)
$gdStorageBar.Visibility = 'Collapsed'
$gdRightStack.Children.Add($gdStorageBar) | Out-Null

$gdStatusText = New-Label ([string][char]0x25CF + ' Disconnected') 11 $script:Palette.TextMuted $true
$gdStatusText.HorizontalAlignment = 'Right'
$gdRightStack.Children.Add($gdStatusText) | Out-Null

$gdErrorText = New-Label '' 11 '#F87171'
$gdErrorText.HorizontalAlignment = 'Right'
$gdErrorText.Margin = [System.Windows.Thickness]::new(0, 3, 0, 0)
$gdErrorText.Visibility = 'Collapsed'
$gdRightStack.Children.Add($gdErrorText) | Out-Null

# ==============================================================================
# 2. TERABOX CARD (Air Live Drive Style)
# ==============================================================================
$tbCard = [System.Windows.Controls.Border]::new()
$tbCard.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBg)
$tbCard.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBorder)
$tbCard.BorderThickness = [System.Windows.Thickness]::new(1)
$tbCard.CornerRadius = [System.Windows.CornerRadius]::new(8)
$tbCard.Padding = [System.Windows.Thickness]::new(14, 12, 14, 12)
$tbCard.Margin = [System.Windows.Thickness]::new(0, 0, 0, 10)
[System.Windows.Controls.Grid]::SetRow($tbCard, 1)
$providersGrid.Children.Add($tbCard) | Out-Null

$tbGrid = [System.Windows.Controls.Grid]::new()
$tbCard.Child = $tbGrid
$tbCol0 = [System.Windows.Controls.ColumnDefinition]::new(); $tbCol0.Width = [System.Windows.GridLength]::Auto
$tbCol1 = [System.Windows.Controls.ColumnDefinition]::new(); $tbCol1.Width = [System.Windows.GridLength]::new(1, [System.Windows.GridUnitType]::Star)
$tbCol2 = [System.Windows.Controls.ColumnDefinition]::new(); $tbCol2.Width = [System.Windows.GridLength]::Auto
$tbGrid.ColumnDefinitions.Add($tbCol0)
$tbGrid.ColumnDefinitions.Add($tbCol1)
$tbGrid.ColumnDefinitions.Add($tbCol2)

# Col 0: Hard drive icon with TeraBox badge
$tbDiskIcon = New-AccountDiskIcon 'terabox'
[System.Windows.Controls.Grid]::SetColumn($tbDiskIcon, 0)
$tbGrid.Children.Add($tbDiskIcon) | Out-Null

# Col 1: Account title, email/status, action controls row
$tbInfoStack = [System.Windows.Controls.StackPanel]::new()
$tbInfoStack.VerticalAlignment = 'Center'
[System.Windows.Controls.Grid]::SetColumn($tbInfoStack, 1)
$tbGrid.Children.Add($tbInfoStack) | Out-Null

$tbNameLabel = New-Label 'TeraBox' 15 $script:Palette.TextPrimary $true
$tbInfoStack.Children.Add($tbNameLabel) | Out-Null

$tbAccountText = New-Label 'Not connected' 11 $script:Palette.TextSecondary
$tbAccountText.Margin = [System.Windows.Thickness]::new(0, 1, 0, 6)
$tbInfoStack.Children.Add($tbAccountText) | Out-Null

# Action row: Connect button + "in" + Drive combo + Quick action buttons
$tbActionRow = [System.Windows.Controls.StackPanel]::new()
$tbActionRow.Orientation = 'Horizontal'
$tbActionRow.VerticalAlignment = 'Center'
$tbInfoStack.Children.Add($tbActionRow) | Out-Null

$tbActionBtn = [System.Windows.Controls.Button]::new()
$tbActionBtn.Content = 'Connect'
$tbActionBtn.Padding = [System.Windows.Thickness]::new(16, 5, 16, 5)
$tbActionBtn.Height = 28
$tbActionBtn.MinWidth = 85
$tbActionBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.Accent)
$tbActionBtn.Foreground = [System.Windows.Media.Brushes]::White
$tbActionBtn.FontWeight = [System.Windows.FontWeights]::SemiBold
$tbActionBtn.FontSize = 12
$tbActionBtn.BorderThickness = [System.Windows.Thickness]::new(0)
$tbActionBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$tbActionRow.Children.Add($tbActionBtn) | Out-Null

$tbInLabel = New-Label 'in' 12 $script:Palette.TextSecondary
$tbInLabel.VerticalAlignment = 'Center'
$tbInLabel.Margin = [System.Windows.Thickness]::new(8, 0, 8, 0)
$tbActionRow.Children.Add($tbInLabel) | Out-Null

$tbLetterCombo = [System.Windows.Controls.ComboBox]::new()
$tbLetterCombo.Width = 56
$tbLetterCombo.Height = 28
$tbLetterCombo.VerticalContentAlignment = 'Center'
foreach ($l in $driveLetters) { [void]$tbLetterCombo.Items.Add("$($l):") }
$tbLetterCombo.SelectedItem = "$($script:TeraBoxLetter):"
$tbLetterCombo.Add_SelectionChanged({
    if ($tbLetterCombo.SelectedItem) {
        $sel = $tbLetterCombo.SelectedItem.ToString().TrimEnd(':')
        Set-PreferredDriveLetter -ProviderId 'terabox' -DriveLetter $sel
        $script:TeraBoxLetter = $sel
    }
})
$tbActionRow.Children.Add($tbLetterCombo) | Out-Null

$tbExplorerBtn = New-QuickIconButton ([char]::ConvertFromUtf32(0x1F4C1)) 'Open in Windows File Explorer'
$tbActionRow.Children.Add($tbExplorerBtn) | Out-Null

$tbSettingsBtn = New-QuickIconButton ([string][char]0x2699) 'Account Options'
$tbActionRow.Children.Add($tbSettingsBtn) | Out-Null

$tbUploadBtn = New-QuickIconButton ([string][char]0x2191) 'Upload Files'
$tbActionRow.Children.Add($tbUploadBtn) | Out-Null

$tbRemoveBtn = New-QuickIconButton ([string][char]0x2715) 'Disconnect and Remove'
$tbActionRow.Children.Add($tbRemoveBtn) | Out-Null

# Col 2: Storage usage, Progress bar, Status
$tbRightStack = [System.Windows.Controls.StackPanel]::new()
$tbRightStack.VerticalAlignment = 'Center'
$tbRightStack.HorizontalAlignment = 'Right'
$tbRightStack.Width = 220
$tbRightStack.Margin = [System.Windows.Thickness]::new(12, 0, 0, 0)
[System.Windows.Controls.Grid]::SetColumn($tbRightStack, 2)
$tbGrid.Children.Add($tbRightStack) | Out-Null

$tbQuotaText = New-Label '' 11 $script:Palette.TextSecondary
$tbQuotaText.HorizontalAlignment = 'Right'
$tbRightStack.Children.Add($tbQuotaText) | Out-Null

$tbStorageBar = [System.Windows.Controls.ProgressBar]::new()
$tbStorageBar.Height = 6
$tbStorageBar.Minimum = 0
$tbStorageBar.Maximum = 100
$tbStorageBar.Value = 0
$tbStorageBar.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#3B82F6')
$tbStorageBar.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.InputBorder)
$tbStorageBar.BorderThickness = [System.Windows.Thickness]::new(0)
$tbStorageBar.Margin = [System.Windows.Thickness]::new(0, 4, 0, 6)
$tbStorageBar.Visibility = 'Collapsed'
$tbRightStack.Children.Add($tbStorageBar) | Out-Null

$tbStatusText = New-Label ([string][char]0x25CF + ' Disconnected') 11 $script:Palette.TextMuted $true
$tbStatusText.HorizontalAlignment = 'Right'
$tbRightStack.Children.Add($tbStatusText) | Out-Null

$tbErrorText = New-Label '' 11 '#F87171'
$tbErrorText.HorizontalAlignment = 'Right'
$tbErrorText.Margin = [System.Windows.Thickness]::new(0, 3, 0, 0)
$tbErrorText.Visibility = 'Collapsed'
$tbRightStack.Children.Add($tbErrorText) | Out-Null

# ------------------------------------------------------------------------------
# 2. OPTIONS VIEW (Air Live Drive Style Settings and Preferences)
# ------------------------------------------------------------------------------
$optionsView = [System.Windows.Controls.DockPanel]::new()
$optionsView.Margin = [System.Windows.Thickness]::new(24, 20, 24, 20)
$optionsView.Visibility = [System.Windows.Visibility]::Collapsed
$mainArea.Children.Add($optionsView) | Out-Null

# Options Header
$optHeader = [System.Windows.Controls.DockPanel]::new()
[System.Windows.Controls.DockPanel]::SetDock($optHeader, 'Top')
$optHeader.Margin = [System.Windows.Thickness]::new(0, 0, 0, 20)
$optionsView.Children.Add($optHeader) | Out-Null

$backToDisksBtn = [System.Windows.Controls.Button]::new()
$backToDisksBtn.Content = '< Back to Disks'
$backToDisksBtn.Padding = [System.Windows.Thickness]::new(14, 6, 14, 6)
$backToDisksBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
$backToDisksBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBorder)
$backToDisksBtn.BorderThickness = [System.Windows.Thickness]::new(1)
$backToDisksBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$backToDisksBtn.Cursor = [System.Windows.Input.Cursors]::Hand
[System.Windows.Controls.DockPanel]::SetDock($backToDisksBtn, 'Right')
$optHeader.Children.Add($backToDisksBtn) | Out-Null

$optTitles = [System.Windows.Controls.StackPanel]::new()
$optTitle = New-Label 'Options' 22 $script:Palette.TextPrimary $true
$optSubtitle = New-Label 'Configure application preferences, themes, and cache behavior' 12 $script:Palette.TextSecondary
$optTitles.Children.Add($optTitle) | Out-Null
$optTitles.Children.Add($optSubtitle) | Out-Null
$optHeader.Children.Add($optTitles) | Out-Null
$optScroll = [System.Windows.Controls.ScrollViewer]::new()
$optScroll.VerticalScrollBarVisibility = 'Auto'
$optScroll.HorizontalScrollBarVisibility = 'Disabled'
$optionsView.Children.Add($optScroll) | Out-Null

$optContent = [System.Windows.Controls.StackPanel]::new()
$optScroll.Content = $optContent

# Card A: General Preferences
$genCard = [System.Windows.Controls.Border]::new()
$genCard.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBg)
$genCard.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBorder)
$genCard.BorderThickness = [System.Windows.Thickness]::new(1)
$genCard.CornerRadius = [System.Windows.CornerRadius]::new(8)
$genCard.Padding = [System.Windows.Thickness]::new(18)
$genCard.Margin = [System.Windows.Thickness]::new(0, 0, 0, 16)
$optContent.Children.Add($genCard) | Out-Null

$genStack = [System.Windows.Controls.StackPanel]::new()
$genCard.Child = $genStack

$genTitle = New-Label 'General' 15 $script:Palette.TextPrimary $true
$genStack.Children.Add($genTitle) | Out-Null

# Row 1: Startup
$rowStartup = [System.Windows.Controls.StackPanel]::new()
$rowStartup.Orientation = 'Horizontal'
$rowStartup.Margin = [System.Windows.Thickness]::new(0, 12, 0, 8)
$optStartupChk = [System.Windows.Controls.CheckBox]::new()
$optStartupChk.Content = 'Run NS Cloud Drive at Windows login'
$optStartupChk.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$optStartupChk.IsChecked = (Test-WindowsStartupEnabled)
$rowStartup.Children.Add($optStartupChk) | Out-Null
$genStack.Children.Add($rowStartup) | Out-Null

# Row 2: Tray (with Loop nap quiet-mode cue)
$rowTray = [System.Windows.Controls.StackPanel]::new()
$rowTray.Orientation = 'Vertical'
$rowTray.Margin = [System.Windows.Thickness]::new(0, 0, 0, 8)
$optTrayChk = [System.Windows.Controls.CheckBox]::new()
$optTrayChk.Content = 'Minimize to system tray on close'
$optTrayChk.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$optTrayChk.IsChecked = $script:Settings.MinimizeToTrayOnClose
$rowTray.Children.Add($optTrayChk) | Out-Null
$trayNapRow = [System.Windows.Controls.StackPanel]::new()
$trayNapRow.Orientation = 'Horizontal'
$trayNapRow.Margin = [System.Windows.Thickness]::new(22, 3, 0, 0)
$trayNapLoop = New-LoopMascotImage -Pose 'nap' -Size 26 -DecodeWidth 80
$trayNapLoop.Margin = [System.Windows.Thickness]::new(0, 0, 6, 0)
$trayNapRow.Children.Add($trayNapLoop) | Out-Null
$trayNapNote = New-Label 'When closed to tray, Loop naps at ~4-6 MB idle RAM while keeping mounts watched.' 10 $script:Palette.TextSecondary
$trayNapNote.VerticalAlignment = 'Center'
$trayNapNote.TextWrapping = 'Wrap'
$trayNapRow.Children.Add($trayNapNote) | Out-Null
$rowTray.Children.Add($trayNapRow) | Out-Null
$genStack.Children.Add($rowTray) | Out-Null

# Row 3: Start Minimized
$rowStartMin = [System.Windows.Controls.StackPanel]::new()
$rowStartMin.Orientation = 'Horizontal'
$rowStartMin.Margin = [System.Windows.Thickness]::new(0, 0, 0, 8)
$optStartMinChk = [System.Windows.Controls.CheckBox]::new()
$optStartMinChk.Content = 'Start application minimized to system tray'
$optStartMinChk.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$optStartMinChk.IsChecked = $script:Settings.StartMinimized
$rowStartMin.Children.Add($optStartMinChk) | Out-Null
$genStack.Children.Add($rowStartMin) | Out-Null

# Row 4: Explorer on Connect
$rowExplorer = [System.Windows.Controls.StackPanel]::new()
$rowExplorer.Orientation = 'Horizontal'
$rowExplorer.Margin = [System.Windows.Thickness]::new(0, 0, 0, 8)
$optExplorerChk = [System.Windows.Controls.CheckBox]::new()
$optExplorerChk.Content = 'Open Windows File Explorer automatically on connect'
$optExplorerChk.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$optExplorerChk.IsChecked = $script:Settings.OpenExplorerOnMount
$rowExplorer.Children.Add($optExplorerChk) | Out-Null
$genStack.Children.Add($rowExplorer) | Out-Null

# Row 5: Auto Mount
$rowAutoMount = [System.Windows.Controls.StackPanel]::new()
$rowAutoMount.Orientation = 'Horizontal'
$rowAutoMount.Margin = [System.Windows.Thickness]::new(0, 0, 0, 8)
$optAutoMountChk = [System.Windows.Controls.CheckBox]::new()
$optAutoMountChk.Content = 'Automatically mount cloud drives on startup'
$optAutoMountChk.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$optAutoMountChk.IsChecked = $script:Settings.AutoMountDrives
$rowAutoMount.Children.Add($optAutoMountChk) | Out-Null
$genStack.Children.Add($rowAutoMount) | Out-Null

$optStatusLabel = New-Label '' 11 '#4ADE80'
$optStatusLabel.Margin = [System.Windows.Thickness]::new(0, 6, 0, 0)
$genStack.Children.Add($optStatusLabel) | Out-Null

# Card A2: Privacy, Telemetry & Updates (Full Control Over Outgoing Data & Logs)
$privacyCard = [System.Windows.Controls.Border]::new()
$privacyCard.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBg)
$privacyCard.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBorder)
$privacyCard.BorderThickness = [System.Windows.Thickness]::new(1)
$privacyCard.CornerRadius = [System.Windows.CornerRadius]::new(8)
$privacyCard.Padding = [System.Windows.Thickness]::new(18)
$privacyCard.Margin = [System.Windows.Thickness]::new(0, 0, 0, 16)
$optContent.Children.Add($privacyCard) | Out-Null

$privacyStack = [System.Windows.Controls.StackPanel]::new()
$privacyCard.Child = $privacyStack

$privacyTitle = New-Label 'Privacy, Data & Updates' 15 $script:Palette.TextPrimary $true
$privacyStack.Children.Add($privacyTitle) | Out-Null
$privacyIntro = New-Label 'Control every outgoing connection and local log. Never sends files, folders, emails, passwords, cookies, OAuth tokens, or raw IPs.' 11 $script:Palette.TextSecondary
$privacyIntro.TextWrapping = 'Wrap'
$privacyIntro.Margin = [System.Windows.Thickness]::new(0, 4, 0, 12)
$privacyStack.Children.Add($privacyIntro) | Out-Null

# 1. Anonymous Usage Telemetry (opt-out)
$rowTelemetry = [System.Windows.Controls.StackPanel]::new()
$rowTelemetry.Orientation = 'Vertical'
$rowTelemetry.Margin = [System.Windows.Thickness]::new(0, 0, 0, 8)
$optTelemetryChk = [System.Windows.Controls.CheckBox]::new()
$optTelemetryChk.Content = 'Share anonymous usage count (install ID hash, app version, OS only)'
$optTelemetryChk.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$optTelemetryChk.IsChecked = if ($script:Settings.Contains('AnonymousTelemetry')) { [bool]$script:Settings.AnonymousTelemetry } else { $true }
$rowTelemetry.Children.Add($optTelemetryChk) | Out-Null
$optTelemetryNote = New-Label 'Exact payload: { hash (SHA-256), version, platform } once per 24h. Set NSCD_NO_TELEMETRY=1 or DO_NOT_TRACK=1 or uncheck anytime to stop.' 10 $script:Palette.TextSecondary
$optTelemetryNote.Margin = [System.Windows.Thickness]::new(22, 2, 0, 0)
$optTelemetryNote.TextWrapping = 'Wrap'
$rowTelemetry.Children.Add($optTelemetryNote) | Out-Null
$privacyStack.Children.Add($rowTelemetry) | Out-Null

# 2. Aggregate Feature Counts (opt-in, default OFF)
$rowTelStats = [System.Windows.Controls.StackPanel]::new()
$rowTelStats.Orientation = 'Vertical'
$rowTelStats.Margin = [System.Windows.Thickness]::new(0, 0, 0, 8)
$optTelemetryStatsChk = [System.Windows.Controls.CheckBox]::new()
$optTelemetryStatsChk.Content = 'Include anonymous aggregate mount counts (opt-in, off by default)'
$optTelemetryStatsChk.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$optTelemetryStatsChk.IsChecked = if ($script:Settings.Contains('TelemetryIncludeAppStats')) { [bool]$script:Settings.TelemetryIncludeAppStats } else { $false }
$rowTelStats.Children.Add($optTelemetryStatsChk) | Out-Null
$optTelStatsNote = New-Label 'Optional preference for future aggregate stats (number of mounted drives only; zero provider names, emails, or paths).' 10 $script:Palette.TextSecondary
$optTelStatsNote.Margin = [System.Windows.Thickness]::new(22, 2, 0, 0)
$optTelStatsNote.TextWrapping = 'Wrap'
$rowTelStats.Children.Add($optTelStatsNote) | Out-Null
$privacyStack.Children.Add($rowTelStats) | Out-Null

# 3. Anonymized Crash Diagnostics (opt-in, default OFF)
$rowCrashDiag = [System.Windows.Controls.StackPanel]::new()
$rowCrashDiag.Orientation = 'Vertical'
$rowCrashDiag.Margin = [System.Windows.Thickness]::new(0, 0, 0, 10)
$optCrashDiagChk = [System.Windows.Controls.CheckBox]::new()
$optCrashDiagChk.Content = 'Include anonymized error codes in bug/issue reports (opt-in, off by default)'
$optCrashDiagChk.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$optCrashDiagChk.IsChecked = if ($script:Settings.Contains('SendCrashDiagnostics')) { [bool]$script:Settings.SendCrashDiagnostics } else { $false }
$rowCrashDiag.Children.Add($optCrashDiagChk) | Out-Null
$optCrashDiagNote = New-Label 'All secrets, cookies, tokens, and local paths are scrubbed automatically before previewing any report.' 10 $script:Palette.TextSecondary
$optCrashDiagNote.Margin = [System.Windows.Thickness]::new(22, 2, 0, 0)
$optCrashDiagNote.TextWrapping = 'Wrap'
$rowCrashDiag.Children.Add($optCrashDiagNote) | Out-Null
$privacyStack.Children.Add($rowCrashDiag) | Out-Null

# 4. Local Diagnostic Logging Level
$rowLogLevel = [System.Windows.Controls.StackPanel]::new()
$rowLogLevel.Orientation = 'Horizontal'
$rowLogLevel.Margin = [System.Windows.Thickness]::new(0, 2, 0, 10)
$logLevelLbl = New-Label 'Local diagnostic logging level:' 11 $script:Palette.TextPrimary
$logLevelLbl.VerticalAlignment = 'Center'
$logLevelLbl.Margin = [System.Windows.Thickness]::new(0, 0, 10, 0)
$rowLogLevel.Children.Add($logLevelLbl) | Out-Null
$optLogLevelCombo = [System.Windows.Controls.ComboBox]::new()
$optLogLevelCombo.Width = 140
$optLogLevelCombo.Height = 28
$optLogLevelCombo.VerticalContentAlignment = 'Center'
foreach ($lvl in @('Off', 'Minimal', 'Normal', 'Verbose')) { [void]$optLogLevelCombo.Items.Add($lvl) }
$curLogLvl = if ($script:Settings.Contains('DiagnosticLogging') -and $script:Settings.DiagnosticLogging) { [string]$script:Settings.DiagnosticLogging } else { 'Normal' }
$optLogLevelCombo.SelectedItem = if (@('Off', 'Minimal', 'Normal', 'Verbose') -contains $curLogLvl) { $curLogLvl } else { 'Normal' }
$rowLogLevel.Children.Add($optLogLevelCombo) | Out-Null
$logLevelNote = New-Label 'Stored locally only (rotates at 2 MB)' 10 $script:Palette.TextSecondary
$logLevelNote.VerticalAlignment = 'Center'
$logLevelNote.Margin = [System.Windows.Thickness]::new(10, 0, 0, 0)
$rowLogLevel.Children.Add($logLevelNote) | Out-Null
$privacyStack.Children.Add($rowLogLevel) | Out-Null

# 5. Automatic Update Check & Interval + Detailed Console Toggle
$rowUpdates = [System.Windows.Controls.StackPanel]::new()
$rowUpdates.Orientation = 'Vertical'
$rowUpdates.Margin = [System.Windows.Thickness]::new(0, 4, 0, 8)
$optAutoUpdateChk = [System.Windows.Controls.CheckBox]::new()
$optAutoUpdateChk.Content = 'Automatically check GitHub Releases for updates'
$optAutoUpdateChk.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$optAutoUpdateChk.IsChecked = if ($script:Settings.Contains('AutoCheckUpdates')) { [bool]$script:Settings.AutoCheckUpdates } else { $true }
$rowUpdates.Children.Add($optAutoUpdateChk) | Out-Null

$optUpdateIntervalRow = [System.Windows.Controls.StackPanel]::new()
$optUpdateIntervalRow.Orientation = 'Horizontal'
$optUpdateIntervalRow.Margin = [System.Windows.Thickness]::new(22, 6, 0, 4)
$optUpdIntLbl = New-Label 'Check frequency:' 11 $script:Palette.TextSecondary
$optUpdIntLbl.VerticalAlignment = 'Center'
$optUpdIntLbl.Margin = [System.Windows.Thickness]::new(0, 0, 8, 0)
$optUpdateIntervalRow.Children.Add($optUpdIntLbl) | Out-Null
$optUpdateIntervalCombo = [System.Windows.Controls.ComboBox]::new()
$optUpdateIntervalCombo.Width = 140
$optUpdateIntervalCombo.Height = 26
$optUpdateIntervalCombo.VerticalContentAlignment = 'Center'
foreach ($intLabel in @('Every 4 hours', 'Every 12 hours', 'Daily (24h)', 'Weekly')) { [void]$optUpdateIntervalCombo.Items.Add($intLabel) }
$curIntHrs = if ($script:Settings.Contains('UpdateCheckIntervalHours')) { [int]$script:Settings.UpdateCheckIntervalHours } else { 4 }
$optUpdateIntervalCombo.SelectedIndex = switch ($curIntHrs) { 12 { 1 } 24 { 2 } 168 { 3 } default { 0 } }
$optUpdateIntervalRow.Children.Add($optUpdateIntervalCombo) | Out-Null
$rowUpdates.Children.Add($optUpdateIntervalRow) | Out-Null

$optShowUpdateDetailsChk = [System.Windows.Controls.CheckBox]::new()
$optShowUpdateDetailsChk.Content = 'Auto-expand live download progress & connection log during updates'
$optShowUpdateDetailsChk.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$optShowUpdateDetailsChk.Margin = [System.Windows.Thickness]::new(22, 4, 0, 4)
$optShowUpdateDetailsChk.IsChecked = if ($script:Settings.Contains('ShowUpdateDetailsByDefault')) { [bool]$script:Settings.ShowUpdateDetailsByDefault } else { $true }
$rowUpdates.Children.Add($optShowUpdateDetailsChk) | Out-Null

$optUpdateBtnRow = [System.Windows.Controls.WrapPanel]::new()
$optUpdateBtnRow.Orientation = 'Horizontal'
$optUpdateBtnRow.Margin = [System.Windows.Thickness]::new(22, 8, 0, 0)
$optCheckUpdatesBtn = [System.Windows.Controls.Button]::new()
$optCheckUpdatesBtn.Content = 'Check for Updates'
$optCheckUpdatesBtn.Padding = [System.Windows.Thickness]::new(12, 5, 12, 5)
$optCheckUpdatesBtn.Margin = [System.Windows.Thickness]::new(0, 0, 8, 6)
$optCheckUpdatesBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
$optCheckUpdatesBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBorder)
$optCheckUpdatesBtn.BorderThickness = [System.Windows.Thickness]::new(1)
$optCheckUpdatesBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$optCheckUpdatesBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$optCheckUpdatesBtn.FontSize = 11
$optUpdateBtnRow.Children.Add($optCheckUpdatesBtn) | Out-Null

$optOpenUpdateLogBtn = [System.Windows.Controls.Button]::new()
$optOpenUpdateLogBtn.Content = 'Update History'
$optOpenUpdateLogBtn.Padding = [System.Windows.Thickness]::new(10, 5, 10, 5)
$optOpenUpdateLogBtn.Margin = [System.Windows.Thickness]::new(0, 0, 8, 6)
$optOpenUpdateLogBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
$optOpenUpdateLogBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBorder)
$optOpenUpdateLogBtn.BorderThickness = [System.Windows.Thickness]::new(1)
$optOpenUpdateLogBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$optOpenUpdateLogBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$optOpenUpdateLogBtn.FontSize = 11
$optUpdateBtnRow.Children.Add($optOpenUpdateLogBtn) | Out-Null

$optViewAnalyticsBtn = [System.Windows.Controls.Button]::new()
$optViewAnalyticsBtn.Content = 'Open Analytics'
$optViewAnalyticsBtn.Padding = [System.Windows.Thickness]::new(10, 5, 10, 5)
$optViewAnalyticsBtn.Margin = [System.Windows.Thickness]::new(0, 0, 8, 6)
$optViewAnalyticsBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
$optViewAnalyticsBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBorder)
$optViewAnalyticsBtn.BorderThickness = [System.Windows.Thickness]::new(1)
$optViewAnalyticsBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$optViewAnalyticsBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$optViewAnalyticsBtn.FontSize = 11
$optUpdateBtnRow.Children.Add($optViewAnalyticsBtn) | Out-Null

$optViewLogsBtn = [System.Windows.Controls.Button]::new()
$optViewLogsBtn.Content = 'Open Logs'
$optViewLogsBtn.Padding = [System.Windows.Thickness]::new(10, 5, 10, 5)
$optViewLogsBtn.Margin = [System.Windows.Thickness]::new(0, 0, 8, 6)
$optViewLogsBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
$optViewLogsBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBorder)
$optViewLogsBtn.BorderThickness = [System.Windows.Thickness]::new(1)
$optViewLogsBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$optViewLogsBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$optViewLogsBtn.FontSize = 11
$optUpdateBtnRow.Children.Add($optViewLogsBtn) | Out-Null

$optResetInstallIdBtn = [System.Windows.Controls.Button]::new()
$optResetInstallIdBtn.Content = 'Reset Install ID'
$optResetInstallIdBtn.Padding = [System.Windows.Thickness]::new(10, 5, 10, 5)
$optResetInstallIdBtn.Margin = [System.Windows.Thickness]::new(0, 0, 8, 6)
$optResetInstallIdBtn.Background = [System.Windows.Media.Brushes]::Transparent
$optResetInstallIdBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBorder)
$optResetInstallIdBtn.BorderThickness = [System.Windows.Thickness]::new(1)
$optResetInstallIdBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextSecondary)
$optResetInstallIdBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$optResetInstallIdBtn.FontSize = 11
$optResetInstallIdBtn.ToolTip = 'Generate a fresh random anonymous install ID locally'
$optUpdateBtnRow.Children.Add($optResetInstallIdBtn) | Out-Null

$optStarGithubBtn = [System.Windows.Controls.Button]::new()
$optStarGithubBtn.Content = ([string][char]0x2605) + ' Star on GitHub'
$optStarGithubBtn.Padding = [System.Windows.Thickness]::new(10, 5, 10, 5)
$optStarGithubBtn.Margin = [System.Windows.Thickness]::new(0, 0, 8, 6)
$optStarGithubBtn.Background = [System.Windows.Media.Brushes]::Transparent
$optStarGithubBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBorder)
$optStarGithubBtn.BorderThickness = [System.Windows.Thickness]::new(1)
$optStarGithubBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextSecondary)
$optStarGithubBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$optStarGithubBtn.FontSize = 11
$optStarGithubBtn.ToolTip = 'Support NS Cloud Drive by starring the repository on GitHub'
$optUpdateBtnRow.Children.Add($optStarGithubBtn) | Out-Null
$rowUpdates.Children.Add($optUpdateBtnRow) | Out-Null

$optUpdateStatusLabel = New-Label '' 10.5 $script:Palette.TextSecondary
$optUpdateStatusLabel.Margin = [System.Windows.Thickness]::new(22, 4, 0, 0)
$optUpdateStatusLabel.TextWrapping = 'Wrap'
$rowUpdates.Children.Add($optUpdateStatusLabel) | Out-Null

# Live cached summary line (last update check, package size, telemetry ping timestamp)
try {
    $initUpdState = Get-CachedUpdateStatus -CurrentVersion (Get-NSCloudDriveCurrentVersion)
    $summaryParts = @("Installed: v$($initUpdState.CurrentVersion)")
    if ($initUpdState.HasData) {
        if ($initUpdState.LatestVersion) {
            $szInit = if ($initUpdState.Contains('AssetSizeBytes') -and [int64]$initUpdState['AssetSizeBytes'] -gt 0) { " ($([Math]::Round([int64]$initUpdState['AssetSizeBytes'] / 1MB, 2)) MB)" } else { '' }
            $summaryParts += "Latest seen: v$($initUpdState.LatestVersion)$szInit"
        }
        if ($initUpdState.LastCheckUtc) { $summaryParts += "Last check: $($initUpdState.LastCheckUtc)" }
    } else {
        $summaryParts += 'No update check recorded yet'
    }
    $optUpdateStatusLabel.Text = ($summaryParts -join '  |  ')
} catch { }

$privacyStack.Children.Add($rowUpdates) | Out-Null

# 6. Weekly Greeting Card & Opt-In Community Leaderboard (Phase 1: 100% local, zero server calls)
$leaderboardDiv = [System.Windows.Controls.Border]::new()
$leaderboardDiv.Height = 1
$leaderboardDiv.Margin = [System.Windows.Thickness]::new(0, 10, 0, 10)
$leaderboardDiv.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBorder)
$privacyStack.Children.Add($leaderboardDiv) | Out-Null

$lbSettingsTitle = New-Label 'Weekly Greeting & Community Leaderboard (Local-First)' 12 $script:Palette.TextPrimary $true
$lbSettingsTitle.Margin = [System.Windows.Thickness]::new(0, 0, 0, 6)
$privacyStack.Children.Add($lbSettingsTitle) | Out-Null

$optWeeklyGreetingChk = [System.Windows.Controls.CheckBox]::new()
$optWeeklyGreetingChk.Content = 'Show Weekly Greeting Card when opening the app (once per week)'
$optWeeklyGreetingChk.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$optWeeklyGreetingChk.IsChecked = if ($script:Settings.Contains('ShowWeeklyGreetingCard')) { [bool]$script:Settings.ShowWeeklyGreetingCard } else { $true }
$optWeeklyGreetingChk.Margin = [System.Windows.Thickness]::new(0, 0, 0, 6)
$privacyStack.Children.Add($optWeeklyGreetingChk) | Out-Null

$optLeaderboardShareChk = [System.Windows.Controls.CheckBox]::new()
$optLeaderboardShareChk.Content = 'Share anonymous totals on Community Leaderboard (opt-in, off by default)'
$optLeaderboardShareChk.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$optLeaderboardShareChk.IsChecked = if ($script:Settings.Contains('ShareLeaderboardStats')) { [bool]$script:Settings.ShareLeaderboardStats } else { $false }
$optLeaderboardShareChk.Margin = [System.Windows.Thickness]::new(0, 0, 0, 2)
$privacyStack.Children.Add($optLeaderboardShareChk) | Out-Null

$optLbNote = New-Label 'Phase 1 runs 100% locally (zero uploads). When enabled in Phase 2, only { storageBytes, bandwidthBytes, safeAlias } would be shared.' 10 $script:Palette.TextSecondary
$optLbNote.Margin = [System.Windows.Thickness]::new(22, 0, 0, 8)
$optLbNote.TextWrapping = 'Wrap'
$privacyStack.Children.Add($optLbNote) | Out-Null

$rowLbAlias = [System.Windows.Controls.WrapPanel]::new()
$rowLbAlias.Margin = [System.Windows.Thickness]::new(0, 2, 0, 8)
$lbAliasLbl = New-Label 'Public display name (emails blocked):' 11 $script:Palette.TextPrimary
$lbAliasLbl.VerticalAlignment = 'Center'
$lbAliasLbl.Margin = [System.Windows.Thickness]::new(0, 0, 8, 4)
$rowLbAlias.Children.Add($lbAliasLbl) | Out-Null

$optLbAliasBox = [System.Windows.Controls.TextBox]::new()
$optLbAliasBox.Width = 180
$optLbAliasBox.Height = 28
$optLbAliasBox.VerticalContentAlignment = 'Center'
$optLbAliasBox.Padding = [System.Windows.Thickness]::new(6, 0, 6, 0)
$optLbAliasBox.Margin = [System.Windows.Thickness]::new(0, 0, 8, 4)
$optLbAliasBox.Text = if ($script:Settings.Contains('LeaderboardDisplayName')) { [string]$script:Settings.LeaderboardDisplayName } else { '' }
$rowLbAlias.Children.Add($optLbAliasBox) | Out-Null

$optLbAliasSaveBtn = [System.Windows.Controls.Button]::new()
$optLbAliasSaveBtn.Content = 'Save Name'
$optLbAliasSaveBtn.Padding = [System.Windows.Thickness]::new(10, 4, 10, 4)
$optLbAliasSaveBtn.Margin = [System.Windows.Thickness]::new(0, 0, 8, 4)
$optLbAliasSaveBtn.FontSize = 11
$optLbAliasSaveBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$optLbAliasSaveBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
$optLbAliasSaveBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$optLbAliasSaveBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBorder)
$optLbAliasSaveBtn.BorderThickness = [System.Windows.Thickness]::new(1)
$rowLbAlias.Children.Add($optLbAliasSaveBtn) | Out-Null

$optLbResetStatsBtn = [System.Windows.Controls.Button]::new()
$optLbResetStatsBtn.Content = 'Reset Local Usage Stats'
$optLbResetStatsBtn.Padding = [System.Windows.Thickness]::new(10, 4, 10, 4)
$optLbResetStatsBtn.Margin = [System.Windows.Thickness]::new(0, 0, 0, 4)
$optLbResetStatsBtn.FontSize = 11
$optLbResetStatsBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$optLbResetStatsBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
$optLbResetStatsBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$optLbResetStatsBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBorder)
$optLbResetStatsBtn.BorderThickness = [System.Windows.Thickness]::new(1)
$rowLbAlias.Children.Add($optLbResetStatsBtn) | Out-Null
$privacyStack.Children.Add($rowLbAlias) | Out-Null

$optPrivacyStatusLabel = New-Label '' 11 '#4ADE80'
$optPrivacyStatusLabel.Margin = [System.Windows.Thickness]::new(0, 4, 0, 0)
$optPrivacyStatusLabel.TextWrapping = 'Wrap'
$privacyStack.Children.Add($optPrivacyStatusLabel) | Out-Null

$optWeeklyGreetingChk.Add_Click({
    try {
        $script:Settings['ShowWeeklyGreetingCard'] = ($optWeeklyGreetingChk.IsChecked -eq $true)
        Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
        $optPrivacyStatusLabel.Text = if ($script:Settings['ShowWeeklyGreetingCard']) { 'Weekly Greeting Card enabled (once per ISO week).' } else { 'Weekly Greeting Card disabled.' }
        $optPrivacyStatusLabel.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#4ADE80')
    } catch {
        $optPrivacyStatusLabel.Text = "Failed to save preference: $($_.Exception.Message)"
        $optPrivacyStatusLabel.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#F87171')
    }
})

$optLeaderboardShareChk.Add_Click({
    try {
        $script:Settings['ShareLeaderboardStats'] = ($optLeaderboardShareChk.IsChecked -eq $true)
        Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
        $optPrivacyStatusLabel.Text = if ($script:Settings['ShareLeaderboardStats']) { 'Saved opt-in preference. Phase 1 stays 100% local until server sync launches.' } else { 'Leaderboard sharing disabled. All stats remain strictly on this device.' }
        $optPrivacyStatusLabel.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#4ADE80')
        if (Get-Command Update-LeaderboardView -ErrorAction SilentlyContinue) { Update-LeaderboardView }
    } catch {
        $optPrivacyStatusLabel.Text = "Failed to save preference: $($_.Exception.Message)"
        $optPrivacyStatusLabel.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#F87171')
    }
})

$optLbAliasSaveBtn.Add_Click({
    try {
        $rawAlias = [string]$optLbAliasBox.Text
        $safeAlias = if (Get-Command Get-SafeLeaderboardAlias -ErrorAction SilentlyContinue) {
            Get-SafeLeaderboardAlias -RequestedName $rawAlias
        } else {
            $rawAlias.Trim()
        }
        $blockedEmail = ($rawAlias -match '@')
        $script:Settings['LeaderboardDisplayName'] = if ([string]::IsNullOrWhiteSpace($rawAlias) -or $blockedEmail) { '' } else { $safeAlias }
        $optLbAliasBox.Text = $script:Settings['LeaderboardDisplayName']
        Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
        $optPrivacyStatusLabel.Text = if ($blockedEmail) { "Emails are blocked for privacy. Using anonymous alias: $safeAlias" } else { "Display name saved: $safeAlias" }
        $optPrivacyStatusLabel.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#4ADE80')
        if (Get-Command Update-LeaderboardView -ErrorAction SilentlyContinue) { Update-LeaderboardView }
    } catch {
        $optPrivacyStatusLabel.Text = "Failed to save display name: $($_.Exception.Message)"
        $optPrivacyStatusLabel.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#F87171')
    }
})

$optLbResetStatsBtn.Add_Click({
    try {
        if (Get-Command Reset-UsageLedger -ErrorAction SilentlyContinue) { Reset-UsageLedger }
        if (Get-Command Update-AnalyticsBandwidthCard -ErrorAction SilentlyContinue) { Update-AnalyticsBandwidthCard }
        if (Get-Command Update-LeaderboardView -ErrorAction SilentlyContinue) { Update-LeaderboardView }
        $optPrivacyStatusLabel.Text = 'Local usage ledger cleared (0 bytes, zero server calls).'
        $optPrivacyStatusLabel.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#4ADE80')
    } catch {
        $optPrivacyStatusLabel.Text = "Failed to reset usage stats: $($_.Exception.Message)"
        $optPrivacyStatusLabel.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#F87171')
    }
})

$optTelemetryStatsChk.Add_Click({
    try {
        $script:Settings['TelemetryIncludeAppStats'] = ($optTelemetryStatsChk.IsChecked -eq $true)
        Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
        $optPrivacyStatusLabel.Text = if ($script:Settings['TelemetryIncludeAppStats']) { 'Saved: aggregate mount counts opted in.' } else { 'Saved: aggregate mount counts disabled.' }
        $optPrivacyStatusLabel.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#4ADE80')
    } catch {
        $optPrivacyStatusLabel.Text = "Failed to save settings: $($_.Exception.Message)"
        $optPrivacyStatusLabel.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#F87171')
    }
})

$optCrashDiagChk.Add_Click({
    try {
        $script:Settings['SendCrashDiagnostics'] = ($optCrashDiagChk.IsChecked -eq $true)
        Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
        $optPrivacyStatusLabel.Text = if ($script:Settings['SendCrashDiagnostics']) { 'Saved: anonymized error diagnostics enabled for reports.' } else { 'Saved: anonymized error diagnostics disabled.' }
        $optPrivacyStatusLabel.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#4ADE80')
    } catch {
        $optPrivacyStatusLabel.Text = "Failed to save settings: $($_.Exception.Message)"
        $optPrivacyStatusLabel.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#F87171')
    }
})

$optLogLevelCombo.Add_SelectionChanged({
    try {
        $selLvl = [string]$optLogLevelCombo.SelectedItem
        if (-not [string]::IsNullOrWhiteSpace($selLvl)) {
            $script:Settings['DiagnosticLogging'] = $selLvl
            Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
            $optPrivacyStatusLabel.Text = "Local diagnostic logging set to '$selLvl' (stored locally only)."
            $optPrivacyStatusLabel.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#4ADE80')
        }
    } catch {
        $optPrivacyStatusLabel.Text = "Failed to save logging level: $($_.Exception.Message)"
        $optPrivacyStatusLabel.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#F87171')
    }
})

$optUpdateIntervalCombo.Add_SelectionChanged({
    try {
        $hrs = switch ($optUpdateIntervalCombo.SelectedIndex) { 1 { 12 } 2 { 24 } 3 { 168 } default { 4 } }
        $script:Settings['UpdateCheckIntervalHours'] = $hrs
        Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
        $optPrivacyStatusLabel.Text = "Update check frequency saved (every $hrs hours)."
        $optPrivacyStatusLabel.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#4ADE80')
    } catch {
        $optPrivacyStatusLabel.Text = "Failed to save update frequency: $($_.Exception.Message)"
        $optPrivacyStatusLabel.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#F87171')
    }
})

$optShowUpdateDetailsChk.Add_Click({
    try {
        $script:Settings['ShowUpdateDetailsByDefault'] = ($optShowUpdateDetailsChk.IsChecked -eq $true)
        Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
        $optPrivacyStatusLabel.Text = if ($script:Settings['ShowUpdateDetailsByDefault']) { 'Live update console will auto-expand during updates.' } else { 'Live update console will stay collapsed unless Details is clicked.' }
        $optPrivacyStatusLabel.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#4ADE80')
    } catch {
        $optPrivacyStatusLabel.Text = "Failed to save preference: $($_.Exception.Message)"
        $optPrivacyStatusLabel.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#F87171')
    }
})

$optAutoUpdateChk.Add_Click({
    try {
        $script:Settings['AutoCheckUpdates'] = ($optAutoUpdateChk.IsChecked -eq $true)
        Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
        $optPrivacyStatusLabel.Text = if ($script:Settings['AutoCheckUpdates']) {
            'Automatic update checks enabled via GitHub Releases.'
        } else {
            'Automatic update checks disabled.'
        }
        $optPrivacyStatusLabel.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#4ADE80')
    } catch {
        $optPrivacyStatusLabel.Text = "Failed to save settings: $($_.Exception.Message)"
        $optPrivacyStatusLabel.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#F87171')
    }
})

$optCheckUpdatesBtn.Add_Click({
    $optCheckUpdatesBtn.IsEnabled = $false
    $optUpdateStatusLabel.Text = 'Connecting to api.github.com for latest release...'
    $optUpdateStatusLabel.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextSecondary)
    Start-BackgroundUpdateCheck -Force
})

$optOpenUpdateLogBtn.Add_Click({
    try {
        $localApp = if ($env:LOCALAPPDATA) { $env:LOCALAPPDATA } else { [System.Environment]::GetFolderPath([System.Environment+SpecialFolder]::LocalApplicationData) }
        $updLogPath = Join-Path (Join-Path (Join-Path $localApp 'NSCloudDrive') 'updates') 'last-update.log'
        $stateInfo = Get-CachedUpdateStatus -CurrentVersion (Get-NSCloudDriveCurrentVersion)
        $lines = @(
            "Installed Version : v$($stateInfo.CurrentVersion)",
            "Latest Seen       : $(if ($stateInfo.LatestVersion) { 'v' + $stateInfo.LatestVersion } else { 'None yet' })",
            "Package Size      : $(if ($stateInfo.Contains('AssetSizeBytes') -and [int64]$stateInfo['AssetSizeBytes'] -gt 0) { "$([Math]::Round([int64]$stateInfo['AssetSizeBytes'] / 1MB, 2)) MB" } else { 'Unknown' })",
            "Last Check (UTC)  : $(if ($stateInfo.LastCheckUtc) { $stateInfo.LastCheckUtc } else { 'Never' })",
            "Release URL       : $($stateInfo.ReleaseUrl)",
            ''
        )
        if (Test-Path -LiteralPath $updLogPath -PathType Leaf) {
            $lines += '--- last-update.log ---'
            $lines += @(Get-Content -LiteralPath $updLogPath -Tail 25 -ErrorAction SilentlyContinue)
        } else {
            $lines += 'No apply-update log written yet. Detailed check & download events are also recorded in the Logs tab.'
        }
        [System.Windows.MessageBox]::Show(($lines -join [Environment]::NewLine), 'Update History & Connection Status', [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Information) | Out-Null
    } catch { }
})

$optViewAnalyticsBtn.Add_Click({
    try { Show-AnalyticsView } catch { }
})

$optViewLogsBtn.Add_Click({
    try { Show-LogsView } catch { }
})

$optResetInstallIdBtn.Add_Click({
    try {
        $confirm = [System.Windows.MessageBox]::Show(
            'Generate a fresh random anonymous install ID? This only updates your local telemetry-state.json file and does not affect saved accounts or mounts.',
            'Reset Anonymous Install ID',
            [System.Windows.MessageBoxButton]::YesNo,
            [System.Windows.MessageBoxImage]::Question
        )
        if ($confirm -ne [System.Windows.MessageBoxResult]::Yes) { return }
        $localApp = if ($env:LOCALAPPDATA) { $env:LOCALAPPDATA } else { [System.Environment]::GetFolderPath([System.Environment+SpecialFolder]::LocalApplicationData) }
        $tPath = Join-Path (Join-Path (Join-Path $localApp 'NSCloudDrive') 'state') 'telemetry-state.json'
        $tDir = Split-Path -Parent $tPath
        if (-not (Test-Path -LiteralPath $tDir)) { [void](New-Item -ItemType Directory -Path $tDir -Force) }
        $newId = [Guid]::NewGuid().ToString()
        $obj = [ordered]@{ InstallId = $newId; LastPingUtc = '' }
        [System.IO.File]::WriteAllText($tPath, ($obj | ConvertTo-Json -Compress), [System.Text.UTF8Encoding]::new($false))
        $optPrivacyStatusLabel.Text = 'Generated a fresh random anonymous install ID locally.'
        $optPrivacyStatusLabel.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#4ADE80')
        if (Get-Command Write-NSCloudLog -ErrorAction SilentlyContinue) {
            Write-NSCloudLog -Severity 'Info' -Operation 'privacy' -Message 'Anonymous install ID rotated by user.'
        }
    } catch {
        $optPrivacyStatusLabel.Text = "Could not reset install ID: $($_.Exception.Message)"
        $optPrivacyStatusLabel.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#F87171')
    }
})

$optStarGithubBtn.Add_Click({
    try { Start-Process -FilePath 'https://github.com/naborajs/CloudDrive' } catch { }
})

$optStartupChk.Add_Click({
    try {
        $c = ($optStartupChk.IsChecked -eq $true)
        Set-WindowsStartupEnabled -Enable $c
        $script:Settings.AutoStartWithWindows = $c
        Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
        $optStatusLabel.Text = if ($c) { 'Auto-start enabled at Windows login.' } else { 'Auto-start disabled.' }
        $optStatusLabel.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#4ADE80')
    } catch {
        $optStatusLabel.Text = "Failed to update Windows startup: $($_.Exception.Message)"
        $optStatusLabel.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#F87171')
    }
})

$optTrayChk.Add_Click({
    try {
        $script:Settings.MinimizeToTrayOnClose = ($optTrayChk.IsChecked -eq $true)
        Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
        $optStatusLabel.Text = if ($script:Settings.MinimizeToTrayOnClose) { 'Minimize to tray on close enabled.' } else { 'Window will exit on close.' }
        $optStatusLabel.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#4ADE80')
    } catch {
        $optStatusLabel.Text = "Failed to save settings: $($_.Exception.Message)"
        $optStatusLabel.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#F87171')
    }
})

$optStartMinChk.Add_Click({
    try {
        $script:Settings.StartMinimized = ($optStartMinChk.IsChecked -eq $true)
        Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
        if (Test-WindowsStartupEnabled) {
            Set-WindowsStartupEnabled -Enable $true
        }
        $optStatusLabel.Text = if ($script:Settings.StartMinimized) { 'Application will start minimized to system tray.' } else { 'Application will show window on launch.' }
        $optStatusLabel.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#4ADE80')
    } catch {
        $optStatusLabel.Text = "Failed to save settings: $($_.Exception.Message)"
        $optStatusLabel.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#F87171')
    }
})

$optExplorerChk.Add_Click({
    try {
        $script:Settings.OpenExplorerOnMount = ($optExplorerChk.IsChecked -eq $true)
        Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
        $optStatusLabel.Text = if ($script:Settings.OpenExplorerOnMount) { 'File Explorer will open automatically when drives connect.' } else { 'File Explorer auto-open disabled.' }
        $optStatusLabel.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#4ADE80')
    } catch {
        $optStatusLabel.Text = "Failed to save settings: $($_.Exception.Message)"
        $optStatusLabel.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#F87171')
    }
})

$optAutoMountChk.Add_Click({
    try {
        $script:Settings.AutoMountDrives = ($optAutoMountChk.IsChecked -eq $true)
        Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
        $optStatusLabel.Text = if ($script:Settings.AutoMountDrives) { 'Cloud drives will mount automatically on application startup.' } else { 'Automatic mount on startup disabled.' }
        $optStatusLabel.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#4ADE80')
    } catch {
        $optStatusLabel.Text = "Failed to save settings: $($_.Exception.Message)"
        $optStatusLabel.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#F87171')
    }
})

$optTelemetryChk.Add_Click({
    try {
        $script:Settings['AnonymousTelemetry'] = ($optTelemetryChk.IsChecked -eq $true)
        Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
        $envBlocked = $false
        foreach ($envVarName in @('NSCD_NO_TELEMETRY', 'DO_NOT_TRACK')) {
            $envVal = [Environment]::GetEnvironmentVariable($envVarName)
            if (-not [string]::IsNullOrWhiteSpace($envVal)) {
                $envNorm = $envVal.Trim().ToLowerInvariant()
                if ($envNorm -eq '1' -or $envNorm -eq 'true' -or $envNorm -eq 'yes') { $envBlocked = $true }
            }
        }
        $optPrivacyStatusLabel.Text = if ($envBlocked) {
            'Saved preference, but environment override (NSCD_NO_TELEMETRY / DO_NOT_TRACK) keeps telemetry disabled.'
        } elseif ($script:Settings['AnonymousTelemetry']) {
            'Anonymous usage count enabled (hash, version, OS only).'
        } else {
            'Anonymous usage count disabled. No telemetry pings will be sent.'
        }
        $optPrivacyStatusLabel.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#4ADE80')
    } catch {
        $optPrivacyStatusLabel.Text = "Failed to save settings: $($_.Exception.Message)"
        $optPrivacyStatusLabel.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#F87171')
    }
})

# Card B: Theme Selection (Shared Multi-Theme Registry)
# Note: Translucent Liquid Glass theme engine and palette are preserved for test and runtime compatibility,
# while the Options UI exposes Pure Black, Pure White, Graphite Mono, Signal Ember, and System polarity.
$themeCard = [System.Windows.Controls.Border]::new()
$themeCard.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBg)
$themeCard.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBorder)
$themeCard.BorderThickness = [System.Windows.Thickness]::new(1)
$themeCard.CornerRadius = [System.Windows.CornerRadius]::new(8)
$themeCard.Padding = [System.Windows.Thickness]::new(18)
$themeCard.Margin = [System.Windows.Thickness]::new(0, 0, 0, 16)
$optContent.Children.Add($themeCard) | Out-Null

$themeStack = [System.Windows.Controls.StackPanel]::new()
$themeCard.Child = $themeStack

$themeTitle = New-Label 'Appearance & Themes' 15 $script:Palette.TextPrimary $true
$themeStack.Children.Add($themeTitle) | Out-Null

$themeDesc = New-Label 'Choose a color theme name and toggle Light, Dark, or System mode.' 11 $script:Palette.TextSecondary
$themeDesc.Margin = [System.Windows.Thickness]::new(0, 4, 0, 12)
$themeStack.Children.Add($themeDesc) | Out-Null

# Compact selector row: Theme Name dropdown + Light / Dark / System toggle
$themeCompactRow = [System.Windows.Controls.WrapPanel]::new()
$themeCompactRow.Orientation = 'Horizontal'
$themeCompactRow.VerticalAlignment = 'Center'
$themeCompactRow.Margin = [System.Windows.Thickness]::new(0, 0, 0, 4)

$themeFamilyCombo = [System.Windows.Controls.ComboBox]::new()
$themeFamilyCombo.Width = 190
$themeFamilyCombo.Height = 34
$themeFamilyCombo.Margin = [System.Windows.Thickness]::new(0, 0, 12, 0)
$themeFamilyCombo.VerticalContentAlignment = 'Center'
[void]$themeFamilyCombo.Items.Add('Pure')
[void]$themeFamilyCombo.Items.Add('Graphite Mono')
[void]$themeFamilyCombo.Items.Add('Signal Ember')
[void]$themeFamilyCombo.Items.Add('Azure Blue')

$themeModeLightBtn = [System.Windows.Controls.RadioButton]::new()
$themeModeLightBtn.GroupName = 'ThemePolarityMode'
$themeModeLightBtn.Content = 'Light'
$themeModeLightBtn.Margin = [System.Windows.Thickness]::new(0, 0, 10, 0)
$themeModeLightBtn.VerticalAlignment = 'Center'
$themeModeLightBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)

$themeModeDarkBtn = [System.Windows.Controls.RadioButton]::new()
$themeModeDarkBtn.GroupName = 'ThemePolarityMode'
$themeModeDarkBtn.Content = 'Dark'
$themeModeDarkBtn.Margin = [System.Windows.Thickness]::new(0, 0, 10, 0)
$themeModeDarkBtn.VerticalAlignment = 'Center'
$themeModeDarkBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)

$themeModeSystemBtn = [System.Windows.Controls.RadioButton]::new()
$themeModeSystemBtn.GroupName = 'ThemePolarityMode'
$themeModeSystemBtn.Content = 'System'
$themeModeSystemBtn.VerticalAlignment = 'Center'
$themeModeSystemBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)

$themeCompactRow.Children.Add($themeFamilyCombo) | Out-Null
$themeCompactRow.Children.Add($themeModeLightBtn) | Out-Null
$themeCompactRow.Children.Add($themeModeDarkBtn) | Out-Null
$themeCompactRow.Children.Add($themeModeSystemBtn) | Out-Null
$themeStack.Children.Add($themeCompactRow) | Out-Null

# Underlying hidden radios preserve compatibility with existing Options/Theme state contracts
$rbThemePureBlack = [System.Windows.Controls.RadioButton]::new()
$rbThemePureBlack.GroupName = 'ThemeSelection'
$rbThemePureBlack.Content = 'Pure Black'
$rbThemePureBlack.Visibility = 'Collapsed'
$themeStack.Children.Add($rbThemePureBlack) | Out-Null

$rbThemeTranslucent = $null

$rbThemePureWhite = [System.Windows.Controls.RadioButton]::new()
$rbThemePureWhite.GroupName = 'ThemeSelection'
$rbThemePureWhite.Content = 'Pure White'
$rbThemePureWhite.Visibility = 'Collapsed'
$themeStack.Children.Add($rbThemePureWhite) | Out-Null

$rbThemeGraphiteMonoLight = [System.Windows.Controls.RadioButton]::new()
$rbThemeGraphiteMonoLight.GroupName = 'ThemeSelection'
$rbThemeGraphiteMonoLight.Content = 'Graphite Mono Light'
$rbThemeGraphiteMonoLight.Visibility = 'Collapsed'
$themeStack.Children.Add($rbThemeGraphiteMonoLight) | Out-Null

$rbThemeGraphiteMonoDark = [System.Windows.Controls.RadioButton]::new()
$rbThemeGraphiteMonoDark.GroupName = 'ThemeSelection'
$rbThemeGraphiteMonoDark.Content = 'Graphite Mono Dark'
$rbThemeGraphiteMonoDark.Visibility = 'Collapsed'
$themeStack.Children.Add($rbThemeGraphiteMonoDark) | Out-Null

$rbThemeSignalEmberLight = [System.Windows.Controls.RadioButton]::new()
$rbThemeSignalEmberLight.GroupName = 'ThemeSelection'
$rbThemeSignalEmberLight.Content = 'Signal Ember Light'
$rbThemeSignalEmberLight.Visibility = 'Collapsed'
$themeStack.Children.Add($rbThemeSignalEmberLight) | Out-Null

$rbThemeSignalEmberDark = [System.Windows.Controls.RadioButton]::new()
$rbThemeSignalEmberDark.GroupName = 'ThemeSelection'
$rbThemeSignalEmberDark.Content = 'Signal Ember Dark'
$rbThemeSignalEmberDark.Visibility = 'Collapsed'
$themeStack.Children.Add($rbThemeSignalEmberDark) | Out-Null

$rbThemeAzureBlueLight = [System.Windows.Controls.RadioButton]::new()
$rbThemeAzureBlueLight.GroupName = 'ThemeSelection'
$rbThemeAzureBlueLight.Content = 'Azure Blue Light'
$rbThemeAzureBlueLight.Visibility = 'Collapsed'
$themeStack.Children.Add($rbThemeAzureBlueLight) | Out-Null

$rbThemeAzureBlueDark = [System.Windows.Controls.RadioButton]::new()
$rbThemeAzureBlueDark.GroupName = 'ThemeSelection'
$rbThemeAzureBlueDark.Content = 'Azure Blue Dark'
$rbThemeAzureBlueDark.Visibility = 'Collapsed'
$themeStack.Children.Add($rbThemeAzureBlueDark) | Out-Null

$rbThemeSystem = [System.Windows.Controls.RadioButton]::new()
$rbThemeSystem.GroupName = 'ThemeSelection'
$rbThemeSystem.Content = 'Match System'
$rbThemeSystem.Visibility = 'Collapsed'
$themeStack.Children.Add($rbThemeSystem) | Out-Null

$savedRawTheme = ([string]$script:Settings.Theme).Trim()
$currResolvedTheme = Resolve-AppTheme $savedRawTheme
$script:SuppressThemeSync = $true
if ($savedRawTheme -match '(?i)^system$') {
    $themeFamilyCombo.SelectedItem = 'Graphite Mono'
    $themeModeSystemBtn.IsChecked = $true
    $rbThemeSystem.IsChecked = $true
} elseif ($currResolvedTheme -eq 'PureWhite') {
    $themeFamilyCombo.SelectedItem = 'Pure'
    $themeModeLightBtn.IsChecked = $true
    $rbThemePureWhite.IsChecked = $true
} elseif ($currResolvedTheme -eq 'GraphiteMonoLight') {
    $themeFamilyCombo.SelectedItem = 'Graphite Mono'
    $themeModeLightBtn.IsChecked = $true
    $rbThemeGraphiteMonoLight.IsChecked = $true
} elseif ($currResolvedTheme -eq 'GraphiteMonoDark') {
    $themeFamilyCombo.SelectedItem = 'Graphite Mono'
    $themeModeDarkBtn.IsChecked = $true
    $rbThemeGraphiteMonoDark.IsChecked = $true
} elseif ($currResolvedTheme -eq 'SignalEmberLight') {
    $themeFamilyCombo.SelectedItem = 'Signal Ember'
    $themeModeLightBtn.IsChecked = $true
    $rbThemeSignalEmberLight.IsChecked = $true
} elseif ($currResolvedTheme -eq 'SignalEmberDark') {
    $themeFamilyCombo.SelectedItem = 'Signal Ember'
    $themeModeDarkBtn.IsChecked = $true
    $rbThemeSignalEmberDark.IsChecked = $true
} elseif ($currResolvedTheme -eq 'AzureBlueLight') {
    $themeFamilyCombo.SelectedItem = 'Azure Blue'
    $themeModeLightBtn.IsChecked = $true
    $rbThemeAzureBlueLight.IsChecked = $true
} elseif ($currResolvedTheme -eq 'AzureBlueDark') {
    $themeFamilyCombo.SelectedItem = 'Azure Blue'
    $themeModeDarkBtn.IsChecked = $true
    $rbThemeAzureBlueDark.IsChecked = $true
} else {
    $themeFamilyCombo.SelectedItem = 'Pure'
    $themeModeDarkBtn.IsChecked = $true
    $rbThemePureBlack.IsChecked = $true
}
$script:SuppressThemeSync = $false

$applyCompactThemeSelection = {
    if ($script:SuppressThemeSync) { return }
    $fam = [string]$themeFamilyCombo.SelectedItem
    if ($themeModeSystemBtn.IsChecked -eq $true) {
        $rbThemeSystem.IsChecked = $true
        return
    }
    $isLight = ($themeModeLightBtn.IsChecked -eq $true)
    switch ($fam) {
        'Graphite Mono' {
            if ($isLight) { $rbThemeGraphiteMonoLight.IsChecked = $true } else { $rbThemeGraphiteMonoDark.IsChecked = $true }
        }
        'Signal Ember' {
            if ($isLight) { $rbThemeSignalEmberLight.IsChecked = $true } else { $rbThemeSignalEmberDark.IsChecked = $true }
        }
        'Azure Blue' {
            if ($isLight) { $rbThemeAzureBlueLight.IsChecked = $true } else { $rbThemeAzureBlueDark.IsChecked = $true }
        }
        default {
            if ($isLight) { $rbThemePureWhite.IsChecked = $true } else { $rbThemePureBlack.IsChecked = $true }
        }
    }
}
$themeFamilyCombo.Add_SelectionChanged({ & $applyCompactThemeSelection })
$themeModeLightBtn.Add_Checked({ & $applyCompactThemeSelection })
$themeModeDarkBtn.Add_Checked({ & $applyCompactThemeSelection })
$themeModeSystemBtn.Add_Checked({ & $applyCompactThemeSelection })

$rbThemePureBlack.Add_Checked({
    $script:Settings.Theme = 'PureBlack'
    Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
    Apply-UITheme 'PureBlack'
})
$rbThemePureWhite.Add_Checked({
    $script:Settings.Theme = 'PureWhite'
    Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
    Apply-UITheme 'PureWhite'
})
$rbThemeGraphiteMonoLight.Add_Checked({
    $script:Settings.Theme = 'GraphiteMonoLight'
    Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
    Apply-UITheme 'GraphiteMonoLight'
})
$rbThemeGraphiteMonoDark.Add_Checked({
    $script:Settings.Theme = 'GraphiteMonoDark'
    Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
    Apply-UITheme 'GraphiteMonoDark'
})
$rbThemeSignalEmberLight.Add_Checked({
    $script:Settings.Theme = 'SignalEmberLight'
    Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
    Apply-UITheme 'SignalEmberLight'
})
$rbThemeSignalEmberDark.Add_Checked({
    $script:Settings.Theme = 'SignalEmberDark'
    Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
    Apply-UITheme 'SignalEmberDark'
})
$rbThemeAzureBlueLight.Add_Checked({
    $script:Settings.Theme = 'AzureBlueLight'
    Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
    Apply-UITheme 'AzureBlueLight'
})
$rbThemeAzureBlueDark.Add_Checked({
    $script:Settings.Theme = 'AzureBlueDark'
    Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
    Apply-UITheme 'AzureBlueDark'
})
$rbThemeSystem.Add_Checked({
    $script:Settings.Theme = 'System'
    Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
    Apply-UITheme 'System'
})

# Card C: Cache Management
$cacheCard = [System.Windows.Controls.Border]::new()
$cacheCard.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBg)
$cacheCard.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBorder)
$cacheCard.BorderThickness = [System.Windows.Thickness]::new(1)
$cacheCard.CornerRadius = [System.Windows.CornerRadius]::new(8)
$cacheCard.Padding = [System.Windows.Thickness]::new(18)
$cacheCard.Margin = [System.Windows.Thickness]::new(0, 0, 0, 16)
$optContent.Children.Add($cacheCard) | Out-Null

$cacheStack = [System.Windows.Controls.StackPanel]::new()
$cacheCard.Child = $cacheStack

$cacheTitle = New-Label 'Cache Management' 15 $script:Palette.TextPrimary $true
$cacheStack.Children.Add($cacheTitle) | Out-Null

$cachePathRow = [System.Windows.Controls.DockPanel]::new()
$cachePathRow.Margin = [System.Windows.Thickness]::new(0, 8, 0, 4)
$cacheStack.Children.Add($cachePathRow) | Out-Null

$browseStack = [System.Windows.Controls.StackPanel]::new()
$browseStack.Orientation = 'Horizontal'
[System.Windows.Controls.DockPanel]::SetDock($browseStack, 'Right')

$browseCacheBtn = [System.Windows.Controls.Button]::new()
$browseCacheBtn.Content = 'Browse...'
$browseCacheBtn.Padding = [System.Windows.Thickness]::new(10, 2, 10, 2)
$browseCacheBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
$browseCacheBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBorder)
$browseCacheBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$browseCacheBtn.Cursor = [System.Windows.Input.Cursors]::Hand

$browseStack.Children.Add($browseCacheBtn) | Out-Null
$cachePathRow.Children.Add($browseStack) | Out-Null

$cachePathLabel = New-Label ('Cache Folder: ' + $script:CacheDirectory) 12 $script:Palette.TextSecondary
$cachePathRow.Children.Add($cachePathLabel) | Out-Null

$browseCacheBtn.Add_Click({
    $dlg = [System.Windows.Forms.FolderBrowserDialog]::new()
    $dlg.Description = 'Select Cache Storage Directory (Dedicated non-OS drive recommended)'
    $dlg.SelectedPath = $script:CacheDirectory
    $dlg.ShowNewFolderButton = $true
    if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK -and $dlg.SelectedPath) {
        $check = Test-CacheDirectorySafety -Path $dlg.SelectedPath
        if (-not $check.IsValid) {
            [System.Windows.MessageBox]::Show(($check.Issues -join "`n"), 'Invalid Cache Path', [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Error) | Out-Null
            return
        }
        if ($check.Warnings.Count -gt 0) {
            $msg = ($check.Warnings -join "`n`n") + "`n`nDo you want to use this directory?"
            $c = [System.Windows.MessageBox]::Show($msg, 'Cache Path Notice', [System.Windows.MessageBoxButton]::YesNo, [System.Windows.MessageBoxImage]::Warning)
            if ($c -ne [System.Windows.MessageBoxResult]::Yes) {
                return
            }
        }
        $script:CacheDirectory = $dlg.SelectedPath
        $script:Settings.CacheDirectory = $dlg.SelectedPath
        Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
        $script:OptionsCacheCleanupSummary = ''
        $cachePathLabel.Text = 'Cache Folder: ' + $script:CacheDirectory
        Update-CacheUsageDisplay

        $accounts = @(Get-CloudAccounts)
        $mountedCount = 0
        foreach ($acc in $accounts) {
            $st = Get-VirtualDriveStatus -AccountId $acc.Id -ProviderId $acc.ProviderId
            if ($st -and $st.IsMounted) { $mountedCount++ }
        }
        if ($mountedCount -gt 0) {
            [System.Windows.MessageBox]::Show(
                "The cache folder has been changed to:`n$($dlg.SelectedPath)`n`n" +
                "Notice: Active mounted drives ($mountedCount drive(s)) will continue using their current cache folder until they are remounted or the application is restarted.",
                'Cache Folder Changed',
                [System.Windows.MessageBoxButton]::OK,
                [System.Windows.MessageBoxImage]::Information
            ) | Out-Null
        }
    }
})

$cacheQuotaRow = [System.Windows.Controls.StackPanel]::new()
$cacheQuotaRow.Orientation = 'Horizontal'
$cacheQuotaRow.Margin = [System.Windows.Thickness]::new(0, 4, 0, 8)
$cacheStack.Children.Add($cacheQuotaRow) | Out-Null

$cacheQuotaLabel = New-Label 'Default Per-Drive Cache Limit: ' 12 $script:Palette.TextPrimary
$cacheQuotaLabel.VerticalAlignment = 'Center'
$cacheQuotaRow.Children.Add($cacheQuotaLabel) | Out-Null

$cacheQuotaCombo = [System.Windows.Controls.ComboBox]::new()
$cacheQuotaCombo.Width = 100
$cacheQuotaCombo.Height = 26
$cacheQuotaCombo.VerticalContentAlignment = 'Center'
foreach ($sz in @(10, 20, 50, 100, 200)) {
    [void]$cacheQuotaCombo.Items.Add("$($sz) GB")
}
$currQuota = if ($script:Settings.CacheMaxGigabytes) { $script:Settings.CacheMaxGigabytes } else { 20 }
if (-not ($cacheQuotaCombo.Items -contains "$($currQuota) GB")) {
    [void]$cacheQuotaCombo.Items.Add("$($currQuota) GB")
}
$cacheQuotaCombo.SelectedItem = "$($currQuota) GB"
$cacheQuotaCombo.Add_SelectionChanged({
    if ($cacheQuotaCombo.SelectedItem) {
        $val = [int]($cacheQuotaCombo.SelectedItem.ToString().Replace(' GB', '').Trim())
        $script:Settings.CacheMaxGigabytes = $val
        Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
    }
})
$cacheQuotaRow.Children.Add($cacheQuotaCombo) | Out-Null

# Post-Transfer Cache Retention Policy
$cachePolicyTitle = New-Label 'Post-Transfer Cache Cleanup Policy:' 12 $script:Palette.TextPrimary $true
$cachePolicyTitle.Margin = [System.Windows.Thickness]::new(0, 6, 0, 4)
$cacheStack.Children.Add($cachePolicyTitle) | Out-Null

$rbCacheKeep = [System.Windows.Controls.RadioButton]::new()
$rbCacheKeep.GroupName = 'PostTransferCache'
$rbCacheKeep.Content = 'Keep verified write cache for up to 45 minutes'
$rbCacheKeep.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$rbCacheKeep.Margin = [System.Windows.Thickness]::new(0, 2, 0, 4)
$rbCacheKeep.Cursor = [System.Windows.Input.Cursors]::Hand
$rbCacheKeep.IsChecked = ($script:Settings.PostTransferCachePolicy -eq 'KeepCache')
$rbCacheKeep.Add_Checked({
    $script:Settings.PostTransferCachePolicy = 'KeepCache'
    Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
})
$cacheStack.Children.Add($rbCacheKeep) | Out-Null

$rbCacheImmediate = [System.Windows.Controls.RadioButton]::new()
$rbCacheImmediate.GroupName = 'PostTransferCache'
$rbCacheImmediate.Content = 'Remove staged files after the cloud confirms the upload (active mounts may take up to 5 minutes)'
$rbCacheImmediate.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$rbCacheImmediate.Margin = [System.Windows.Thickness]::new(0, 2, 0, 4)
$rbCacheImmediate.Cursor = [System.Windows.Input.Cursors]::Hand
$rbCacheImmediate.IsChecked = ($script:Settings.PostTransferCachePolicy -eq 'RemoveAfterVerifiedUpload')
$rbCacheImmediate.Add_Checked({
    $script:Settings.PostTransferCachePolicy = 'RemoveAfterVerifiedUpload'
    Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
})
$cacheStack.Children.Add($rbCacheImmediate) | Out-Null

$cacheCustomRow = [System.Windows.Controls.StackPanel]::new()
$cacheCustomRow.Orientation = 'Horizontal'
$cacheCustomRow.Margin = [System.Windows.Thickness]::new(0, 2, 0, 8)

$rbCacheCustom = [System.Windows.Controls.RadioButton]::new()
$rbCacheCustom.GroupName = 'PostTransferCache'
$rbCacheCustom.Content = 'Custom retention time: '
$rbCacheCustom.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$rbCacheCustom.VerticalAlignment = 'Center'
$rbCacheCustom.Cursor = [System.Windows.Input.Cursors]::Hand
$rbCacheCustom.IsChecked = ($script:Settings.PostTransferCachePolicy -eq 'CustomRetention')
$rbCacheCustom.Add_Checked({
    $script:Settings.PostTransferCachePolicy = 'CustomRetention'
    Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
})
$cacheCustomRow.Children.Add($rbCacheCustom) | Out-Null

$txtCacheCustomMin = [System.Windows.Controls.TextBox]::new()
$txtCacheCustomMin.Width = 50
$txtCacheCustomMin.Height = 24
$txtCacheCustomMin.Text = if ($script:Settings.PostTransferRetentionMinutes) { [string]$script:Settings.PostTransferRetentionMinutes } else { '60' }
$txtCacheCustomMin.VerticalContentAlignment = 'Center'
$txtCacheCustomMin.Add_TextChanged({
    [int]$parsedMin = 60
    if ([int]::TryParse($txtCacheCustomMin.Text, [ref]$parsedMin) -and $parsedMin -gt 0) {
        $script:Settings.PostTransferRetentionMinutes = $parsedMin
        if ($rbCacheCustom.IsChecked -eq $true) {
            Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
        }
    }
})
$cacheCustomRow.Children.Add($txtCacheCustomMin) | Out-Null

$lblMinSuffix = New-Label ' minutes' 11 $script:Palette.TextSecondary
$lblMinSuffix.VerticalAlignment = 'Center'
$lblMinSuffix.Margin = [System.Windows.Thickness]::new(4, 0, 0, 0)
$cacheCustomRow.Children.Add($lblMinSuffix) | Out-Null

$cacheStack.Children.Add($cacheCustomRow) | Out-Null

$cacheUsageLabel = New-Label 'Checking cache status...' 12 $script:Palette.TextSecondary
$cacheUsageLabel.Margin = [System.Windows.Thickness]::new(0, 0, 0, 12)
$cacheStack.Children.Add($cacheUsageLabel) | Out-Null

$cacheActionStack = [System.Windows.Controls.StackPanel]::new()
$cacheActionStack.Orientation = 'Horizontal'
$cacheStack.Children.Add($cacheActionStack) | Out-Null

$cleanCacheBtn = [System.Windows.Controls.Button]::new()
$cleanCacheBtn.Content = 'Clean Cache'
$cleanCacheBtn.Padding = [System.Windows.Thickness]::new(14, 6, 14, 6)
$cleanCacheBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
$cleanCacheBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBorder)
$cleanCacheBtn.BorderThickness = [System.Windows.Thickness]::new(1)
$cleanCacheBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$cleanCacheBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$cleanCacheBtn.Margin = [System.Windows.Thickness]::new(0, 0, 8, 0)
$cleanCacheBtn.Add_Click({
    $confirm = [System.Windows.MessageBox]::Show(
        "Are you sure you want to clean the local cache directory?`n`n" +
        "$([char]0x2022) In-use files and pending uploads will be safely protected and preserved.`n" +
        "$([char]0x2022) Files stored remotely on Google Drive and TeraBox will NOT be affected.`n`n" +
        "Target directory:`n$($script:CacheDirectory)",
        'Clean Local Cache',
        [System.Windows.MessageBoxButton]::YesNo,
        [System.Windows.MessageBoxImage]::Question
    )
    if ($confirm -ne [System.Windows.MessageBoxResult]::Yes) {
        return
    }
    if ($script:OptionsCacheCleanupWorker) {
        $cacheUsageLabel.Text = 'Cache cleanup is already running in the background.'
        return
    }
    try {
        $script:OptionsCacheCleanupSummary = ''
        $script:OptionsCacheCleanupWorker = Start-CacheUiOperation `
            -SourceRoot $PSScriptRoot -CacheDirectory ([string]$script:CacheDirectory) -Action Clean
        $script:OptionsCacheCleanupButton = $cleanCacheBtn
        $cleanCacheBtn.IsEnabled = $false
        $cacheUsageLabel.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextSecondary)
        $cacheUsageLabel.Text = 'Cleaning eligible cache files in the background...'
    } catch {
        $script:OptionsCacheCleanupWorker = $null
        $script:OptionsCacheCleanupButton = $null
        $cacheUsageLabel.Text = 'Background cache cleanup could not start; no files were changed.'
        $cacheUsageLabel.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#F87171')
    }
})

$inspectCacheBtn = [System.Windows.Controls.Button]::new()
$inspectCacheBtn.Content = 'Inspect Cache Files...'
$inspectCacheBtn.Padding = [System.Windows.Thickness]::new(14, 6, 14, 6)
$inspectCacheBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
$inspectCacheBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBorder)
$inspectCacheBtn.BorderThickness = [System.Windows.Thickness]::new(1)
$inspectCacheBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$inspectCacheBtn.FontWeight = [System.Windows.FontWeights]::SemiBold
$inspectCacheBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$inspectCacheBtn.Margin = [System.Windows.Thickness]::new(0, 0, 8, 0)
$inspectCacheBtn.Add_Click({
    Show-CacheInspectorModal $script:MainWindow
})
$cacheActionStack.Children.Add($inspectCacheBtn) | Out-Null

$cacheActionStack.Children.Add($cleanCacheBtn) | Out-Null

$openCacheBtn = [System.Windows.Controls.Button]::new()
$openCacheBtn.Content = 'Open Cache Folder'
$openCacheBtn.Padding = [System.Windows.Thickness]::new(14, 6, 14, 6)
$openCacheBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
$openCacheBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBorder)
$openCacheBtn.BorderThickness = [System.Windows.Thickness]::new(1)
$openCacheBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextSecondary)
$openCacheBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$openCacheBtn.Add_Click({
    try {
        if (-not (Test-Path -LiteralPath $script:CacheDirectory)) {
            New-Item -ItemType Directory -Path $script:CacheDirectory -Force | Out-Null
        }
        Start-ExplorerWindow $script:CacheDirectory
    } catch {
        [System.Windows.MessageBox]::Show("Unable to open cache folder '$($script:CacheDirectory)': $($_.Exception.Message)", 'Cache Folder Error', [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Warning) | Out-Null
    }
})
$cacheActionStack.Children.Add($openCacheBtn) | Out-Null


# Card D: Notifications & Alerts
$notifyCard = [System.Windows.Controls.Border]::new()
$notifyCard.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBg)
$notifyCard.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBorder)
$notifyCard.BorderThickness = [System.Windows.Thickness]::new(1)
$notifyCard.CornerRadius = [System.Windows.CornerRadius]::new(8)
$notifyCard.Padding = [System.Windows.Thickness]::new(18)
$notifyCard.Margin = [System.Windows.Thickness]::new(0, 0, 0, 16)
$optContent.Children.Add($notifyCard) | Out-Null

$notifyStack = [System.Windows.Controls.StackPanel]::new()
$notifyCard.Child = $notifyStack

$notifyTitle = New-Label 'Notifications & Alerts' 15 $script:Palette.TextPrimary $true
$notifyStack.Children.Add($notifyTitle) | Out-Null

$notifyDesc = New-Label 'Configure desktop balloon alerts for background file and folder transfers, prevent spam with smart grouping, or temporarily snooze notifications.' 11 $script:Palette.TextSecondary
$notifyDesc.Margin = [System.Windows.Thickness]::new(0, 4, 0, 12)
$notifyStack.Children.Add($notifyDesc) | Out-Null

# Master switch
$optNotifyMasterChk = [System.Windows.Controls.CheckBox]::new()
$optNotifyMasterChk.Content = 'Enable desktop transfer notifications'
$optNotifyMasterChk.IsChecked = [bool]$script:Settings.EnableNotifications
$optNotifyMasterChk.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$optNotifyMasterChk.Margin = [System.Windows.Thickness]::new(0, 4, 0, 6)
$optNotifyMasterChk.Cursor = [System.Windows.Input.Cursors]::Hand
$optNotifyMasterChk.Add_Checked({
    $script:Settings.EnableNotifications = $true
    Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
    Update-NotificationSettingsUI
})
$optNotifyMasterChk.Add_Unchecked({
    $script:Settings.EnableNotifications = $false
    Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
    Update-NotificationSettingsUI
})
$notifyStack.Children.Add($optNotifyMasterChk) | Out-Null

# Start notification
$optNotifyStartChk = [System.Windows.Controls.CheckBox]::new()
$optNotifyStartChk.Content = 'Notify when background upload starts'
$optNotifyStartChk.IsChecked = [bool]$script:Settings.NotifyOnUploadStart
$optNotifyStartChk.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$optNotifyStartChk.Margin = [System.Windows.Thickness]::new(20, 2, 0, 6)
$optNotifyStartChk.Cursor = [System.Windows.Input.Cursors]::Hand
$optNotifyStartChk.Add_Checked({
    $script:Settings.NotifyOnUploadStart = $true
    Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
})
$optNotifyStartChk.Add_Unchecked({
    $script:Settings.NotifyOnUploadStart = $false
    Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
})
$notifyStack.Children.Add($optNotifyStartChk) | Out-Null

# Complete notification
$optNotifyCompleteChk = [System.Windows.Controls.CheckBox]::new()
$optNotifyCompleteChk.Content = 'Notify when upload finishes remotely and is confirmed on cloud'
$optNotifyCompleteChk.IsChecked = [bool]$script:Settings.NotifyOnUploadComplete
$optNotifyCompleteChk.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$optNotifyCompleteChk.Margin = [System.Windows.Thickness]::new(20, 2, 0, 6)
$optNotifyCompleteChk.Cursor = [System.Windows.Input.Cursors]::Hand
$optNotifyCompleteChk.Add_Checked({
    $script:Settings.NotifyOnUploadComplete = $true
    Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
})
$optNotifyCompleteChk.Add_Unchecked({
    $script:Settings.NotifyOnUploadComplete = $false
    Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
})
$notifyStack.Children.Add($optNotifyCompleteChk) | Out-Null

# Group folder uploads
$optNotifyGroupFolderChk = [System.Windows.Controls.CheckBox]::new()
$optNotifyGroupFolderChk.Content = 'Smart folder grouping (summarize full folder instead of file-by-file spam)'
$optNotifyGroupFolderChk.IsChecked = [bool]$script:Settings.GroupFolderUploads
$optNotifyGroupFolderChk.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$optNotifyGroupFolderChk.Margin = [System.Windows.Thickness]::new(20, 2, 0, 10)
$optNotifyGroupFolderChk.Cursor = [System.Windows.Input.Cursors]::Hand
$optNotifyGroupFolderChk.Add_Checked({
    $script:Settings.GroupFolderUploads = $true
    Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
})
$optNotifyGroupFolderChk.Add_Unchecked({
    $script:Settings.GroupFolderUploads = $false
    Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
})
$notifyStack.Children.Add($optNotifyGroupFolderChk) | Out-Null

# Only notify full folder uploads
$optNotifyOnlyFullFolderChk = [System.Windows.Controls.CheckBox]::new()
$optNotifyOnlyFullFolderChk.Content = 'Only announce folder upload when every item inside is transferred (file-by-file otherwise)'
$optNotifyOnlyFullFolderChk.IsChecked = if ($script:Settings.Contains('NotifyOnlyFullFolder')) { [bool]$script:Settings.NotifyOnlyFullFolder } else { $true }
$optNotifyOnlyFullFolderChk.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$optNotifyOnlyFullFolderChk.Margin = [System.Windows.Thickness]::new(20, 2, 0, 6)
$optNotifyOnlyFullFolderChk.Cursor = [System.Windows.Input.Cursors]::Hand
$optNotifyOnlyFullFolderChk.Add_Checked({
    $script:Settings.NotifyOnlyFullFolder = $true
    Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
})
$optNotifyOnlyFullFolderChk.Add_Unchecked({
    $script:Settings.NotifyOnlyFullFolder = $false
    Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
})
$notifyStack.Children.Add($optNotifyOnlyFullFolderChk) | Out-Null

# Background sync resume notification
$optNotifyBackgroundSyncChk = [System.Windows.Controls.CheckBox]::new()
$optNotifyBackgroundSyncChk.Content = 'Notify when resuming background upload from previous session'
$optNotifyBackgroundSyncChk.IsChecked = if ($script:Settings.Contains('NotifyOnBackgroundSync')) { [bool]$script:Settings.NotifyOnBackgroundSync } else { $true }
$optNotifyBackgroundSyncChk.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$optNotifyBackgroundSyncChk.Margin = [System.Windows.Thickness]::new(20, 2, 0, 10)
$optNotifyBackgroundSyncChk.Cursor = [System.Windows.Input.Cursors]::Hand
$optNotifyBackgroundSyncChk.Add_Checked({
    $script:Settings.NotifyOnBackgroundSync = $true
    Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
})
$optNotifyBackgroundSyncChk.Add_Unchecked({
    $script:Settings.NotifyOnBackgroundSync = $false
    Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
})
$notifyStack.Children.Add($optNotifyBackgroundSyncChk) | Out-Null

# Snooze Controls Row
$snoozeHeader = New-Label 'Snooze Notifications:' 12 $script:Palette.TextPrimary $true
$snoozeHeader.Margin = [System.Windows.Thickness]::new(0, 4, 0, 4)
$notifyStack.Children.Add($snoozeHeader) | Out-Null

$snoozeRow = [System.Windows.Controls.StackPanel]::new()
$snoozeRow.Orientation = 'Horizontal'
$snoozeRow.Margin = [System.Windows.Thickness]::new(0, 0, 0, 8)
$notifyStack.Children.Add($snoozeRow) | Out-Null

function New-SnoozeButton([string]$Label, [int]$Minutes) {
    $btn = [System.Windows.Controls.Button]::new()
    $btn.Content = $Label
    $btn.Padding = [System.Windows.Thickness]::new(10, 4, 10, 4)
    $btn.Margin = [System.Windows.Thickness]::new(0, 0, 8, 0)
    $btn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
    $btn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBorder)
    $btn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
    $btn.Cursor = [System.Windows.Input.Cursors]::Hand
    $btn.Add_Click({
        Set-NotificationSnooze -Minutes $Minutes -Settings $script:Settings | Out-Null
        Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
        Update-NotificationSettingsUI
    })
    return $btn
}

$snoozeRow.Children.Add((New-SnoozeButton '15 Mins' 15)) | Out-Null
$snoozeRow.Children.Add((New-SnoozeButton '1 Hour' 60)) | Out-Null
$snoozeRow.Children.Add((New-SnoozeButton '4 Hours' 240)) | Out-Null
$snoozeRow.Children.Add((New-SnoozeButton 'Clear Snooze' 0)) | Out-Null

$optNotifySnoozeStatusText = New-Label '' 11 $script:Palette.TextSecondary
$optNotifySnoozeStatusText.Margin = [System.Windows.Thickness]::new(0, 2, 0, 4)
$notifyStack.Children.Add($optNotifySnoozeStatusText) | Out-Null

function Update-NotificationSettingsUI {
    $isSnoozed = Test-NotificationsSnoozed $script:Settings
    $optNotifyStartChk.IsEnabled = [bool]$script:Settings.EnableNotifications
    $optNotifyCompleteChk.IsEnabled = [bool]$script:Settings.EnableNotifications
    $optNotifyGroupFolderChk.IsEnabled = [bool]$script:Settings.EnableNotifications
    if ($null -ne $optNotifyOnlyFullFolderChk) { $optNotifyOnlyFullFolderChk.IsEnabled = [bool]$script:Settings.EnableNotifications }
    if ($null -ne $optNotifyBackgroundSyncChk) { $optNotifyBackgroundSyncChk.IsEnabled = [bool]$script:Settings.EnableNotifications }
    if (-not $script:Settings.EnableNotifications) {
        $optNotifySnoozeStatusText.Text = 'Desktop notifications are currently disabled.'
        $optNotifySnoozeStatusText.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextSecondary)
    } elseif ($isSnoozed) {
        $untilStr = if ($script:Settings.NotificationSnoozeUntilUtc) {
            try { ([DateTime]$script:Settings.NotificationSnoozeUntilUtc).ToLocalTime().ToString('HH:mm:ss') } catch { 'active' }
        } else { 'active' }
        $optNotifySnoozeStatusText.Text = "Notifications snoozed until $untilStr local time."
        $optNotifySnoozeStatusText.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#F59E0B')
    } else {
        $optNotifySnoozeStatusText.Text = 'Desktop notifications are active.'
        $optNotifySnoozeStatusText.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#10B981')
    }
}
Update-NotificationSettingsUI

# Card E: Bandwidth & Network Management
$bwCard = [System.Windows.Controls.Border]::new()
$bwCard.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBg)
$bwCard.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBorder)
$bwCard.BorderThickness = [System.Windows.Thickness]::new(1)
$bwCard.CornerRadius = [System.Windows.CornerRadius]::new(8)
$bwCard.Padding = [System.Windows.Thickness]::new(18)
$bwCard.Margin = [System.Windows.Thickness]::new(0, 0, 0, 16)
$optContent.Children.Add($bwCard) | Out-Null

$bwStack = [System.Windows.Controls.StackPanel]::new()
$bwCard.Child = $bwStack

$bwTitle = New-Label 'Bandwidth & Network Management' 15 $script:Palette.TextPrimary $true
$bwStack.Children.Add($bwTitle) | Out-Null

$bwDesc = New-Label 'Control upload rate limits across virtual drives and adapt traffic during network congestion or gaming.' 11 $script:Palette.TextSecondary
$bwDesc.Margin = [System.Windows.Thickness]::new(0, 4, 0, 12)
$bwStack.Children.Add($bwDesc) | Out-Null

# Radio 1: Unlimited (Default)
$rbBwUnlimited = [System.Windows.Controls.RadioButton]::new()
$rbBwUnlimited.GroupName = 'BandwidthPolicy'
$rbBwUnlimited.Content = 'Unlimited (Default - Upload at maximum available wire speed without idle gaps)'
$rbBwUnlimited.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$rbBwUnlimited.Margin = [System.Windows.Thickness]::new(0, 2, 0, 6)
$rbBwUnlimited.Cursor = [System.Windows.Input.Cursors]::Hand
$rbBwUnlimited.IsChecked = (-not $script:Settings.BandwidthPolicy -or $script:Settings.BandwidthPolicy -eq 'Unlimited')
$rbBwUnlimited.Add_Checked({
    $script:Settings.BandwidthPolicy = 'Unlimited'
    Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
    if (Get-Command Set-AllVirtualDrivesBandwidthLimit -ErrorAction SilentlyContinue) {
        Set-AllVirtualDrivesBandwidthLimit -Rate 'off' | Out-Null
    }
})
$bwStack.Children.Add($rbBwUnlimited) | Out-Null

# Radio 2: Limited Bandwidth
$bwLimitedRow = [System.Windows.Controls.StackPanel]::new()
$bwLimitedRow.Orientation = 'Horizontal'
$bwLimitedRow.Margin = [System.Windows.Thickness]::new(0, 2, 0, 6)

$rbBwLimited = [System.Windows.Controls.RadioButton]::new()
$rbBwLimited.GroupName = 'BandwidthPolicy'
$rbBwLimited.Content = 'Limited Bandwidth: '
$rbBwLimited.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$rbBwLimited.VerticalAlignment = 'Center'
$rbBwLimited.Cursor = [System.Windows.Input.Cursors]::Hand
$rbBwLimited.IsChecked = ($script:Settings.BandwidthPolicy -eq 'Limited' -or $script:Settings.BandwidthPolicy -eq 'Custom')

$comboBwPreset = [System.Windows.Controls.ComboBox]::new()
$comboBwPreset.Width = 100
$comboBwPreset.Height = 24
$comboBwPreset.VerticalContentAlignment = 'Center'
$comboBwPreset.Margin = [System.Windows.Thickness]::new(6, 0, 6, 0)
$bwPresetList = @('256 KB/s', '512 KB/s', '1 MB/s', '2 MB/s', '5 MB/s', '10 MB/s', 'Custom')
foreach ($p in $bwPresetList) { [void]$comboBwPreset.Items.Add($p) }
$savedPreset = if ($script:Settings.Contains('BandwidthLimitPreset') -and $script:Settings.BandwidthLimitPreset) { [string]$script:Settings.BandwidthLimitPreset } else { '5 MB/s' }
if ($script:Settings.BandwidthPolicy -eq 'Custom') { $savedPreset = 'Custom' }
$comboBwPreset.SelectedItem = $savedPreset

$txtBwLimit = [System.Windows.Controls.TextBox]::new()
$txtBwLimit.Width = 50
$txtBwLimit.Height = 24
$txtBwLimit.Text = if ($script:Settings.CustomUploadLimitValue) { [string]$script:Settings.CustomUploadLimitValue } else { '5' }
$txtBwLimit.VerticalContentAlignment = 'Center'
$txtBwLimit.Margin = [System.Windows.Thickness]::new(0, 0, 4, 0)

$comboBwUnit = [System.Windows.Controls.ComboBox]::new()
$comboBwUnit.Width = 70
$comboBwUnit.Height = 24
$comboBwUnit.VerticalContentAlignment = 'Center'
[void]$comboBwUnit.Items.Add('MB/s')
[void]$comboBwUnit.Items.Add('KB/s')
$comboBwUnit.SelectedItem = if ($script:Settings.CustomUploadLimitUnit) { $script:Settings.CustomUploadLimitUnit } else { 'MB/s' }

$updateCustomControlsVisibility = {
    $isCustom = ($comboBwPreset.SelectedItem -and $comboBwPreset.SelectedItem.ToString() -eq 'Custom')
    $vis = if ($isCustom) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    $txtBwLimit.Visibility = $vis
    $comboBwUnit.Visibility = $vis
}
& $updateCustomControlsVisibility

$applyLimitedRate = {
    $script:Settings.BandwidthPolicy = 'Limited'
    if ($comboBwPreset.SelectedItem) {
        $script:Settings.BandwidthLimitPreset = $comboBwPreset.SelectedItem.ToString()
    }
    Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
    if (Get-Command Get-EffectiveBandwidthLimitRate -ErrorAction SilentlyContinue) {
        $rate = Get-EffectiveBandwidthLimitRate $script:Settings
        if (Get-Command Set-AllVirtualDrivesBandwidthLimit -ErrorAction SilentlyContinue) {
            Set-AllVirtualDrivesBandwidthLimit -Rate $rate | Out-Null
        }
    }
}

$rbBwLimited.Add_Checked({
    & $applyLimitedRate
})

$comboBwPreset.Add_SelectionChanged({
    & $updateCustomControlsVisibility
    if ($rbBwLimited.IsChecked -eq $true -and $comboBwPreset.SelectedItem) {
        & $applyLimitedRate
    }
})

$txtBwLimit.Add_TextChanged({
    [int]$parsedVal = 5
    if ([int]::TryParse($txtBwLimit.Text, [ref]$parsedVal) -and $parsedVal -gt 0) {
        $script:Settings.CustomUploadLimitValue = $parsedVal
        if ($rbBwLimited.IsChecked -eq $true -and $comboBwPreset.SelectedItem -and $comboBwPreset.SelectedItem.ToString() -eq 'Custom') {
            & $applyLimitedRate
        }
    }
})

$comboBwUnit.Add_SelectionChanged({
    if ($comboBwUnit.SelectedItem) {
        $script:Settings.CustomUploadLimitUnit = $comboBwUnit.SelectedItem.ToString()
        if ($rbBwLimited.IsChecked -eq $true -and $comboBwPreset.SelectedItem -and $comboBwPreset.SelectedItem.ToString() -eq 'Custom') {
            & $applyLimitedRate
        }
    }
})

$bwLimitedRow.Children.Add($rbBwLimited) | Out-Null
$bwLimitedRow.Children.Add($comboBwPreset) | Out-Null
$bwLimitedRow.Children.Add($txtBwLimit) | Out-Null
$bwLimitedRow.Children.Add($comboBwUnit) | Out-Null
$bwStack.Children.Add($bwLimitedRow) | Out-Null

# Radio 3: Minimal Background Network
$rbBwMinimal = [System.Windows.Controls.RadioButton]::new()
$rbBwMinimal.GroupName = 'BandwidthPolicy'
$rbBwMinimal.Content = 'Minimal Background Network (Low-impact sync for gaming, browsing & streaming)'
$rbBwMinimal.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$rbBwMinimal.Margin = [System.Windows.Thickness]::new(0, 2, 0, 6)
$rbBwMinimal.Cursor = [System.Windows.Input.Cursors]::Hand
$rbBwMinimal.IsChecked = ($script:Settings.BandwidthPolicy -eq 'MinimalBackground')
$rbBwMinimal.Add_Checked({
    $script:Settings.BandwidthPolicy = 'MinimalBackground'
    Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
    if (Get-Command Set-AllVirtualDrivesBandwidthLimit -ErrorAction SilentlyContinue) {
        Set-AllVirtualDrivesBandwidthLimit -Rate '256k' | Out-Null
    }
})
$bwStack.Children.Add($rbBwMinimal) | Out-Null

# Radio 4: Adaptive Throttling
$rbBwAdaptive = [System.Windows.Controls.RadioButton]::new()
$rbBwAdaptive.GroupName = 'BandwidthPolicy'
$rbBwAdaptive.Content = 'Adaptive Throttling (Automatically throttle background uploads based on latency)'
$rbBwAdaptive.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$rbBwAdaptive.Margin = [System.Windows.Thickness]::new(0, 2, 0, 6)
$rbBwAdaptive.Cursor = [System.Windows.Input.Cursors]::Hand
$rbBwAdaptive.IsChecked = ($script:Settings.BandwidthPolicy -eq 'Adaptive')
$rbBwAdaptive.Add_Checked({
    $script:Settings.BandwidthPolicy = 'Adaptive'
    Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
    if (Get-Command Invoke-AdaptiveBandwidthCheck -ErrorAction SilentlyContinue) {
        Invoke-AdaptiveBandwidthCheck | Out-Null
    }
})
$bwStack.Children.Add($rbBwAdaptive) | Out-Null

# Sensitivity & Gaming Options
$bwSensRow = [System.Windows.Controls.StackPanel]::new()
$bwSensRow.Orientation = 'Horizontal'
$bwSensRow.Margin = [System.Windows.Thickness]::new(0, 4, 0, 6)

$lblSens = New-Label 'Adaptive Sensitivity: ' 11 $script:Palette.TextSecondary
$lblSens.VerticalAlignment = 'Center'
$bwSensRow.Children.Add($lblSens) | Out-Null

$comboSens = [System.Windows.Controls.ComboBox]::new()
$comboSens.Width = 120
$comboSens.Height = 24
$comboSens.VerticalContentAlignment = 'Center'
[void]$comboSens.Items.Add('Conservative')
[void]$comboSens.Items.Add('Balanced')
[void]$comboSens.Items.Add('Aggressive')
$comboSens.SelectedItem = if ($script:Settings.AdaptiveSensitivity) { $script:Settings.AdaptiveSensitivity } else { 'Balanced' }
$comboSens.Add_SelectionChanged({
    if ($comboSens.SelectedItem) {
        $script:Settings.AdaptiveSensitivity = $comboSens.SelectedItem.ToString()
        Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
    }
})
$bwSensRow.Children.Add($comboSens) | Out-Null
$bwStack.Children.Add($bwSensRow) | Out-Null

$chkBwGaming = [System.Windows.Controls.CheckBox]::new()
$chkBwGaming.Content = 'Detect gaming & conferencing apps to reduce background traffic automatically'
$chkBwGaming.IsChecked = [bool]$script:Settings.DetectGamingTraffic
$chkBwGaming.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$chkBwGaming.Margin = [System.Windows.Thickness]::new(0, 4, 0, 8)
$chkBwGaming.Cursor = [System.Windows.Input.Cursors]::Hand
$chkBwGaming.Add_Checked({
    $script:Settings.DetectGamingTraffic = $true
    Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
})
$chkBwGaming.Add_Unchecked({
    $script:Settings.DetectGamingTraffic = $false
    Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
})
$bwStack.Children.Add($chkBwGaming) | Out-Null

# Background & Tray behavior
$chkUploadMinimized = [System.Windows.Controls.CheckBox]::new()
$chkUploadMinimized.Content = 'Continue uploading staged files in background when window is minimized'
$chkUploadMinimized.IsChecked = if ($script:Settings.Contains('ContinueUploadingWhileMinimized')) { [bool]$script:Settings.ContinueUploadingWhileMinimized } else { $true }
$chkUploadMinimized.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$chkUploadMinimized.Margin = [System.Windows.Thickness]::new(0, 2, 0, 4)
$chkUploadMinimized.Cursor = [System.Windows.Input.Cursors]::Hand
$chkUploadMinimized.Add_Checked({
    $script:Settings.ContinueUploadingWhileMinimized = $true
    Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
})
$chkUploadMinimized.Add_Unchecked({
    $script:Settings.ContinueUploadingWhileMinimized = $false
    Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
})
$bwStack.Children.Add($chkUploadMinimized) | Out-Null

$chkRespectTray = [System.Windows.Controls.CheckBox]::new()
$chkRespectTray.Content = 'Enforce bandwidth limits while running in system tray'
$chkRespectTray.IsChecked = if ($script:Settings.Contains('RespectLimitsInTray')) { [bool]$script:Settings.RespectLimitsInTray } else { $true }
$chkRespectTray.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$chkRespectTray.Margin = [System.Windows.Thickness]::new(0, 2, 0, 4)
$chkRespectTray.Cursor = [System.Windows.Input.Cursors]::Hand
$chkRespectTray.Add_Checked({
    $script:Settings.RespectLimitsInTray = $true
    Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
})
$chkRespectTray.Add_Unchecked({
    $script:Settings.RespectLimitsInTray = $false
    Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
})
$bwStack.Children.Add($chkRespectTray) | Out-Null

$chkKeepTransfers = [System.Windows.Controls.CheckBox]::new()
$chkKeepTransfers.Content = 'Keep active transfers running when window is closed to system tray'
$chkKeepTransfers.IsChecked = if ($script:Settings.Contains('KeepTransfersAliveInTray')) { [bool]$script:Settings.KeepTransfersAliveInTray } else { $true }
$chkKeepTransfers.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$chkKeepTransfers.Margin = [System.Windows.Thickness]::new(0, 2, 0, 8)
$chkKeepTransfers.Cursor = [System.Windows.Input.Cursors]::Hand
$chkKeepTransfers.Add_Checked({
    $script:Settings.KeepTransfersAliveInTray = $true
    Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
})
$chkKeepTransfers.Add_Unchecked({
    $script:Settings.KeepTransfersAliveInTray = $false
    Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
})
$bwStack.Children.Add($chkKeepTransfers) | Out-Null

$diagCard = [System.Windows.Controls.Border]::new()
$diagCard.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBg)
$diagCard.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBorder)
$diagCard.BorderThickness = [System.Windows.Thickness]::new(1)
$diagCard.CornerRadius = [System.Windows.CornerRadius]::new(8)
$diagCard.Padding = [System.Windows.Thickness]::new(18)
$diagCard.Margin = [System.Windows.Thickness]::new(0, 0, 0, 16)
$optContent.Children.Add($diagCard) | Out-Null

$diagStack = [System.Windows.Controls.StackPanel]::new()
$diagCard.Child = $diagStack

$diagTitle = New-Label 'Diagnostics & System Health' 15 $script:Palette.TextPrimary $true
$diagStack.Children.Add($diagTitle) | Out-Null

$diagDescLabel = New-Label 'Inspect live process memory, WinFsp virtual filesystem driver status, and active mounts. All diagnostic reports are safe and unredacted secrets are never displayed.' 11 $script:Palette.TextSecondary
$diagDescLabel.Margin = [System.Windows.Thickness]::new(0, 4, 0, 12)
$diagStack.Children.Add($diagDescLabel) | Out-Null

$diagBtnRow = [System.Windows.Controls.StackPanel]::new()
$diagBtnRow.Orientation = 'Horizontal'
$diagStack.Children.Add($diagBtnRow) | Out-Null

$showDiagBtn = [System.Windows.Controls.Button]::new()
$showDiagBtn.Content = 'System Diagnostics'
$showDiagBtn.Padding = [System.Windows.Thickness]::new(14, 6, 14, 6)
$showDiagBtn.Margin = [System.Windows.Thickness]::new(0, 0, 8, 0)
$showDiagBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
$showDiagBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBorder)
$showDiagBtn.BorderThickness = [System.Windows.Thickness]::new(1)
$showDiagBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$showDiagBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$showDiagBtn.Add_Click({
    Show-SystemDiagnosticsModal -Owner $window
})
$diagBtnRow.Children.Add($showDiagBtn) | Out-Null

$trimMemBtn = [System.Windows.Controls.Button]::new()
$trimMemBtn.Content = 'Trim Memory Now'
$trimMemBtn.Padding = [System.Windows.Thickness]::new(14, 6, 14, 6)
$trimMemBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
$trimMemBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBorder)
$trimMemBtn.BorderThickness = [System.Windows.Thickness]::new(1)
$trimMemBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$trimMemBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$trimMemBtn.Add_Click({
    $proc = [System.Diagnostics.Process]::GetCurrentProcess()
    $beforeMb = [Math]::Round($proc.WorkingSet64 / 1MB, 2)
    Invoke-MemoryTrim
    $proc.Refresh()
    $afterMb = [Math]::Round($proc.WorkingSet64 / 1MB, 2)
    $reclaimedMb = [Math]::Round([Math]::Max(0, $beforeMb - $afterMb), 2)
    $diagDescLabel.Text = "Memory working set trimmed from $beforeMb MB to $afterMb MB ($reclaimedMb MB reclaimed). Pages moved to standby list; Windows will page active data back on demand."
    $diagDescLabel.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#4ADE80')
})
$diagBtnRow.Children.Add($trimMemBtn) | Out-Null


# 3. HELP VIEW (Air Live Drive Inspired Documentation & Architecture)
# ------------------------------------------------------------------------------
$helpView = [System.Windows.Controls.DockPanel]::new()
$helpView.Margin = [System.Windows.Thickness]::new(24, 20, 24, 20)
$helpView.Visibility = [System.Windows.Visibility]::Collapsed
$mainArea.Children.Add($helpView) | Out-Null

# Help Header
$helpHeader = [System.Windows.Controls.DockPanel]::new()
[System.Windows.Controls.DockPanel]::SetDock($helpHeader, 'Top')
$helpHeader.Margin = [System.Windows.Thickness]::new(0, 0, 0, 20)
$helpView.Children.Add($helpHeader) | Out-Null

$backFromHelpBtn = [System.Windows.Controls.Button]::new()
$backFromHelpBtn.Content = '< Back to Disks'
$backFromHelpBtn.Padding = [System.Windows.Thickness]::new(14, 6, 14, 6)
$backFromHelpBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
$backFromHelpBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBorder)
$backFromHelpBtn.BorderThickness = [System.Windows.Thickness]::new(1)
$backFromHelpBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$backFromHelpBtn.Cursor = [System.Windows.Input.Cursors]::Hand
[System.Windows.Controls.DockPanel]::SetDock($backFromHelpBtn, 'Right')
$helpHeader.Children.Add($backFromHelpBtn) | Out-Null

$helpTitles = [System.Windows.Controls.StackPanel]::new()
$helpTitle = New-Label 'Help & Information' 22 $script:Palette.TextPrimary $true
$helpSubtitle = New-Label 'Quick start guides, provider details, and security architecture' 12 $script:Palette.TextSecondary
$helpTitles.Children.Add($helpTitle) | Out-Null
$helpTitles.Children.Add($helpSubtitle) | Out-Null
$helpHeader.Children.Add($helpTitles) | Out-Null

$helpScroll = [System.Windows.Controls.ScrollViewer]::new()
$helpScroll.VerticalScrollBarVisibility = 'Auto'
$helpScroll.HorizontalScrollBarVisibility = 'Disabled'
$helpView.Children.Add($helpScroll) | Out-Null

$helpContent = [System.Windows.Controls.StackPanel]::new()
$helpScroll.Content = $helpContent

function New-HelpSectionCard([string]$SectionTitle, [string]$SectionBody) {
    $card = [System.Windows.Controls.Border]::new()
    $card.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBg)
    $card.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBorder)
    $card.BorderThickness = [System.Windows.Thickness]::new(1)
    $card.CornerRadius = [System.Windows.CornerRadius]::new(8)
    $card.Padding = [System.Windows.Thickness]::new(18)
    $card.Margin = [System.Windows.Thickness]::new(0, 0, 0, 16)

    $st = [System.Windows.Controls.StackPanel]::new()
    $card.Child = $st

    $t = New-Label $SectionTitle 15 $script:Palette.TextPrimary $true
    $t.Margin = [System.Windows.Thickness]::new(0, 0, 0, 6)
    $st.Children.Add($t) | Out-Null

    $b = New-Label $SectionBody 12 $script:Palette.TextSecondary
    $st.Children.Add($b) | Out-Null

    return @{ Card = $card; Title = $t; Text = $b }
}

$h1 = New-HelpSectionCard 'Quick Start Guide' "1. Click '+ Add Cloud Disk' to configure a new cloud account.`n2. Authorize Google Drive via standard browser OAuth or sign in to TeraBox.`n3. Select your preferred Windows drive letter (e.g., G: or T:).`n4. Click 'Connect' to mount the drive directly into Windows File Explorer.`n5. Open Windows File Explorer to browse, open, edit, and stream your files seamlessly."
$helpQuickCard = $h1.Card; $helpQuickTitle = $h1.Title; $helpQuickText = $h1.Text
$helpContent.Children.Add($helpQuickCard) | Out-Null

$h2 = New-HelpSectionCard 'Security & DPAPI Encryption' "All credentials, OAuth refresh tokens, and session cookies are protected using Windows Data Protection API (DPAPI). Only your logged-in Windows user account can decrypt them. Tokens and passwords are never logged, never exposed to Task Manager command lines, and never stored in plaintext."
$helpSecCard = $h2.Card; $helpSecTitle = $h2.Title; $helpSecText = $h2.Text
$helpContent.Children.Add($helpSecCard) | Out-Null

$h3 = New-HelpSectionCard 'Supported Providers & Capabilities' "* Google Drive: Full read and write support, streaming media playback, folder creation, multi-account isolation, and automatic token refresh.`n* TeraBox: High-speed browsing, direct video and music streaming via loopback WebDAV bridge, and direct file uploads."
$helpProvCard = $h3.Card; $helpProvTitle = $h3.Title; $helpProvText = $h3.Text
$helpContent.Children.Add($helpProvCard) | Out-Null

$h4 = New-HelpSectionCard 'Lightweight Performance & Resource Footprint' "NS Cloud Drive is designed for minimal resource consumption. Background health checks operate at relaxed intervals (4s visible, 30s minimized), and working set memory is trimmed automatically on minimize to keep idle RAM typically under 15-30 MB."
$helpPerfCard = $h4.Card; $helpPerfTitle = $h4.Title; $helpPerfText = $h4.Text
$helpContent.Children.Add($helpPerfCard) | Out-Null

$script:CurrentAboutVersion = try { Get-NSCloudDriveCurrentVersion } catch { '2.2.12' }
$hAbout = New-HelpSectionCard 'About NS Cloud Drive' "NS Cloud Drive v$($script:CurrentAboutVersion)`nDeveloped by NABORAJ SARKAR`nCopyright $([char]0x00A9) 2026 NABORAJ SARKAR.`nLicense: GNU General Public License v3.0 (GPL-3.0)`n`nCommunity Discussions: https://github.com/naborajs/CloudDrive/discussions/1`nDeveloper Contact: nishant.ns.business@gmail.com`n`nA lightweight virtual filesystem mounting Google Drive, TeraBox, Linux VPS (SSH/SFTP), Proton Drive, MEGA, and S3-compatible storage as native local drives with verified SSD staging, jitter-free transfer telemetry, adaptive bandwidth throttling, and SHA-256 verified updates."
$helpAboutCard = $hAbout.Card; $helpAboutTitle = $hAbout.Title; $helpAboutText = $hAbout.Text
$helpActionRow = [System.Windows.Controls.StackPanel]::new()
$helpActionRow.Orientation = 'Horizontal'
$helpActionRow.Margin = [System.Windows.Thickness]::new(0, 12, 0, 0)
$helpStarBtn = [System.Windows.Controls.Button]::new()
$helpStarBtn.Content = ([string][char]0x2605) + ' Star on GitHub'
$helpStarBtn.Padding = [System.Windows.Thickness]::new(12, 6, 12, 6)
$helpStarBtn.Margin = [System.Windows.Thickness]::new(0, 0, 8, 0)
$helpStarBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
$helpStarBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBorder)
$helpStarBtn.BorderThickness = [System.Windows.Thickness]::new(1)
$helpStarBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$helpStarBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$helpStarBtn.Add_Click({
    try { Start-Process -FilePath 'https://github.com/naborajs/CloudDrive' } catch { }
})
$helpCheckUpdateBtn = [System.Windows.Controls.Button]::new()
$helpCheckUpdateBtn.Content = 'Check for Updates'
$helpCheckUpdateBtn.Padding = [System.Windows.Thickness]::new(12, 6, 12, 6)
$helpCheckUpdateBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
$helpCheckUpdateBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBorder)
$helpCheckUpdateBtn.BorderThickness = [System.Windows.Thickness]::new(1)
$helpCheckUpdateBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$helpCheckUpdateBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$helpCheckUpdateBtn.Margin = [System.Windows.Thickness]::new(0, 0, 8, 0)
$helpCheckUpdateBtn.Add_Click({
    Show-DisksView
    Start-BackgroundUpdateCheck -Force
})
$helpReportProblemBtn = [System.Windows.Controls.Button]::new()
$helpReportProblemBtn.Content = 'Report a Problem'
$helpReportProblemBtn.Padding = [System.Windows.Thickness]::new(12, 6, 12, 6)
$helpReportProblemBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
$helpReportProblemBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBorder)
$helpReportProblemBtn.BorderThickness = [System.Windows.Thickness]::new(1)
$helpReportProblemBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$helpReportProblemBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$helpReportProblemBtn.Add_Click({
    Show-ReportProblemModal -Owner $window
})
$helpActionRow.Children.Add($helpStarBtn) | Out-Null
$helpActionRow.Children.Add($helpCheckUpdateBtn) | Out-Null
$helpActionRow.Children.Add($helpReportProblemBtn) | Out-Null
if ($helpAboutCard.Child -is [System.Windows.Controls.StackPanel]) {
    $helpAboutCard.Child.Children.Add($helpActionRow) | Out-Null
}
$helpContent.Children.Add($helpAboutCard) | Out-Null

$backFromHelpBtn.Add_Click({ Show-DisksView })

# ------------------------------------------------------------------------------
# 4. ANALYTICS VIEW (real measurements only, bounded sampling, no idle work)
# ------------------------------------------------------------------------------
$analyticsView = [System.Windows.Controls.DockPanel]::new()
$analyticsView.Margin = [System.Windows.Thickness]::new(24, 20, 24, 20)
$analyticsView.Visibility = [System.Windows.Visibility]::Collapsed
$mainArea.Children.Add($analyticsView) | Out-Null

$analyticsHeader = [System.Windows.Controls.DockPanel]::new()
[System.Windows.Controls.DockPanel]::SetDock($analyticsHeader, 'Top')
$analyticsHeader.Margin = [System.Windows.Thickness]::new(0, 0, 0, 20)
$analyticsView.Children.Add($analyticsHeader) | Out-Null

$backFromAnalyticsBtn = [System.Windows.Controls.Button]::new()
$backFromAnalyticsBtn.Content = '< Back to Disks'
$backFromAnalyticsBtn.Padding = [System.Windows.Thickness]::new(14, 6, 14, 6)
$backFromAnalyticsBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
$backFromAnalyticsBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBorder)
$backFromAnalyticsBtn.BorderThickness = [System.Windows.Thickness]::new(1)
$backFromAnalyticsBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$backFromAnalyticsBtn.Cursor = [System.Windows.Input.Cursors]::Hand
[System.Windows.Controls.DockPanel]::SetDock($backFromAnalyticsBtn, 'Right')
$analyticsHeader.Children.Add($backFromAnalyticsBtn) | Out-Null

$analyticsTitles = [System.Windows.Controls.StackPanel]::new()
$analyticsTitle = New-Label 'Analytics' 22 $script:Palette.TextPrimary $true
$analyticsSubtitle = New-Label 'On-demand diagnostic dashboard. Zero background polling when idle.' 12 $script:Palette.TextSecondary
$analyticsTitles.Children.Add($analyticsTitle) | Out-Null
$analyticsTitles.Children.Add($analyticsSubtitle) | Out-Null
$analyticsHeader.Children.Add($analyticsTitles) | Out-Null

$analyticsScroll = [System.Windows.Controls.ScrollViewer]::new()
$analyticsScroll.VerticalScrollBarVisibility = 'Auto'
$analyticsScroll.HorizontalScrollBarVisibility = 'Disabled'
$analyticsView.Children.Add($analyticsScroll) | Out-Null

$analyticsContent = [System.Windows.Controls.StackPanel]::new()
$analyticsScroll.Content = $analyticsContent

# Action bar with Get Analytics & Refresh Analytics buttons, Cancel button and collection status
$analyticsActionBar = [System.Windows.Controls.Border]::new()
$analyticsActionBar.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBg)
$analyticsActionBar.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBorder)
$analyticsActionBar.BorderThickness = [System.Windows.Thickness]::new(1)
$analyticsActionBar.CornerRadius = [System.Windows.CornerRadius]::new(8)
$analyticsActionBar.Padding = [System.Windows.Thickness]::new(14, 10, 14, 10)
$analyticsActionBar.Margin = [System.Windows.Thickness]::new(0, 0, 0, 14)

$analyticsActionStack = [System.Windows.Controls.StackPanel]::new()
$analyticsActionBar.Child = $analyticsActionStack

$analyticsBtnRow = [System.Windows.Controls.StackPanel]::new()
$analyticsBtnRow.Orientation = [System.Windows.Controls.Orientation]::Horizontal
$analyticsActionStack.Children.Add($analyticsBtnRow) | Out-Null

$analyticsGetAnalyticsBtn = [System.Windows.Controls.Button]::new()
$analyticsGetAnalyticsBtn.Content = 'Get Analytics'
$analyticsGetAnalyticsBtn.Width = 120
$analyticsGetAnalyticsBtn.Height = 32
$analyticsGetAnalyticsBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.Accent)
$analyticsGetAnalyticsBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#FFFFFF')
$analyticsGetAnalyticsBtn.BorderThickness = [System.Windows.Thickness]::new(0)
$analyticsGetAnalyticsBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$analyticsGetAnalyticsBtn.Margin = [System.Windows.Thickness]::new(0, 0, 8, 0)
$analyticsGetAnalyticsBtn.Add_Click({ Start-AnalyticsCollection })
$analyticsBtnRow.Children.Add($analyticsGetAnalyticsBtn) | Out-Null

$analyticsRefreshAnalyticsBtn = [System.Windows.Controls.Button]::new()
$analyticsRefreshAnalyticsBtn.Content = 'Refresh Analytics'
$analyticsRefreshAnalyticsBtn.Width = 130
$analyticsRefreshAnalyticsBtn.Height = 32
$analyticsRefreshAnalyticsBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
$analyticsRefreshAnalyticsBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBorder)
$analyticsRefreshAnalyticsBtn.BorderThickness = [System.Windows.Thickness]::new(1)
$analyticsRefreshAnalyticsBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$analyticsRefreshAnalyticsBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$analyticsRefreshAnalyticsBtn.Margin = [System.Windows.Thickness]::new(0, 0, 8, 0)
$analyticsRefreshAnalyticsBtn.Add_Click({ Start-AnalyticsCollection })
$analyticsBtnRow.Children.Add($analyticsRefreshAnalyticsBtn) | Out-Null

$analyticsCancelBtn = [System.Windows.Controls.Button]::new()
$analyticsCancelBtn.Content = [string][char]0x2715 + ' Cancel'
$analyticsCancelBtn.Width = 90
$analyticsCancelBtn.Height = 32
$analyticsCancelBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
$analyticsCancelBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBorder)
$analyticsCancelBtn.BorderThickness = [System.Windows.Thickness]::new(1)
$analyticsCancelBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.Danger)
$analyticsCancelBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$analyticsCancelBtn.Margin = [System.Windows.Thickness]::new(0, 0, 8, 0)
$analyticsCancelBtn.Visibility = [System.Windows.Visibility]::Collapsed
$analyticsCancelBtn.Add_Click({
    Stop-AnalyticsCollection
    $analyticsCollectionStatus.Text = 'Status: Collection cancelled by user.'
})
$analyticsBtnRow.Children.Add($analyticsCancelBtn) | Out-Null

$analyticsCollectionStatus = New-Label 'Status: Ready (idle). Click Get Analytics to gather metrics.' 11 $script:Palette.TextSecondary
$analyticsCollectionStatus.Margin = [System.Windows.Thickness]::new(0, 6, 0, 2)
$analyticsActionStack.Children.Add($analyticsCollectionStatus) | Out-Null

$analyticsCollectionErrors = New-Label '' 11 $script:Palette.Danger
$analyticsCollectionErrors.Visibility = [System.Windows.Visibility]::Collapsed
$analyticsActionStack.Children.Add($analyticsCollectionErrors) | Out-Null

$analyticsContent.Children.Add($analyticsActionBar) | Out-Null

function New-AnalyticsCard([string]$SectionTitle, [string]$AccentColor) {
    $card = [System.Windows.Controls.Border]::new()
    $card.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBg)
    $card.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBorder)
    $card.BorderThickness = [System.Windows.Thickness]::new(1)
    $card.CornerRadius = [System.Windows.CornerRadius]::new(8)
    $card.Padding = [System.Windows.Thickness]::new(18)
    $card.Margin = [System.Windows.Thickness]::new(0, 0, 0, 16)

    $st = [System.Windows.Controls.StackPanel]::new()
    $card.Child = $st

    $accent = [System.Windows.Controls.Border]::new()
    $accent.Height = 3
    $accent.CornerRadius = [System.Windows.CornerRadius]::new(2)
    $accent.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($AccentColor)
    $accent.Margin = [System.Windows.Thickness]::new(0, 0, 0, 12)
    $st.Children.Add($accent) | Out-Null

    $t = New-Label $SectionTitle 15 $script:Palette.TextPrimary $true
    $t.Margin = [System.Windows.Thickness]::new(0, 0, 0, 10)
    $st.Children.Add($t) | Out-Null

    return @{ Card = $card; Stack = $st; Title = $t; Accent = $accent }
}

function New-AnalyticsRow([System.Windows.Controls.StackPanel]$Parent, [string]$LabelText) {
    $rowLabel = New-Label $LabelText 12 $script:Palette.TextSecondary
    $rowLabel.Margin = [System.Windows.Thickness]::new(0, 2, 0, 2)
    $Parent.Children.Add($rowLabel) | Out-Null
    return $rowLabel
}

function New-AnalyticsStatCard([string]$Title, [string]$Icon, [string]$AccentColor) {
    $card = [System.Windows.Controls.Border]::new()
    $card.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBg)
    $card.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBorder)
    $card.BorderThickness = [System.Windows.Thickness]::new(1)
    $card.CornerRadius = [System.Windows.CornerRadius]::new(8)
    $card.Padding = [System.Windows.Thickness]::new(14, 12, 14, 12)
    $card.Margin = [System.Windows.Thickness]::new(0, 0, 8, 0)

    $st = [System.Windows.Controls.StackPanel]::new()
    $card.Child = $st

    $hdr = [System.Windows.Controls.DockPanel]::new()
    $hdr.Margin = [System.Windows.Thickness]::new(0, 0, 0, 6)

    $badge = [System.Windows.Controls.Border]::new()
    $badge.CornerRadius = [System.Windows.CornerRadius]::new(4)
    $badge.Padding = [System.Windows.Thickness]::new(6, 2, 6, 2)
    $badge.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
    [System.Windows.Controls.DockPanel]::SetDock($badge, 'Right')
    $badgeTxt = [System.Windows.Controls.TextBlock]::new()
    $badgeTxt.Text = 'Idle'
    $badgeTxt.FontSize = 10
    $badgeTxt.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextMuted)
    $badgeTxt.FontWeight = [System.Windows.FontWeights]::SemiBold
    $badge.Child = $badgeTxt
    $hdr.Children.Add($badge) | Out-Null

    $tRow = [System.Windows.Controls.StackPanel]::new()
    $tRow.Orientation = [System.Windows.Controls.Orientation]::Horizontal
    $ic = [System.Windows.Controls.TextBlock]::new()
    $ic.Text = $Icon
    $ic.FontSize = 12
    $ic.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($AccentColor)
    $ic.FontWeight = [System.Windows.FontWeights]::Bold
    $ic.Margin = [System.Windows.Thickness]::new(0, 0, 6, 0)
    $tRow.Children.Add($ic) | Out-Null
    $tl = [System.Windows.Controls.TextBlock]::new()
    $tl.Text = $Title
    $tl.FontSize = 11
    $tl.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextSecondary)
    $tl.FontWeight = [System.Windows.FontWeights]::SemiBold
    $tRow.Children.Add($tl) | Out-Null
    $hdr.Children.Add($tRow) | Out-Null
    $st.Children.Add($hdr) | Out-Null

    $val = [System.Windows.Controls.TextBlock]::new()
    $val.Text = '--'
    $val.FontSize = 17
    $val.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
    $val.FontWeight = [System.Windows.FontWeights]::Bold
    $val.Margin = [System.Windows.Thickness]::new(0, 2, 0, 2)
    $st.Children.Add($val) | Out-Null

    $sub = [System.Windows.Controls.TextBlock]::new()
    $sub.Text = 'Not yet collected'
    $sub.FontSize = 10
    $sub.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextMuted)
    $sub.TextWrapping = [System.Windows.TextWrapping]::Wrap
    $st.Children.Add($sub) | Out-Null

    return @{ Card = $card; Value = $val; Subtitle = $sub; Badge = $badge; BadgeText = $badgeTxt; Accent = $AccentColor }
}

# On-Demand Landing Card (displayed before any snapshot is collected)
$analyticsLandingCard = [System.Windows.Controls.Border]::new()
$analyticsLandingCard.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBg)
$analyticsLandingCard.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBorder)
$analyticsLandingCard.BorderThickness = [System.Windows.Thickness]::new(1)
$analyticsLandingCard.CornerRadius = [System.Windows.CornerRadius]::new(8)
$analyticsLandingCard.Padding = [System.Windows.Thickness]::new(24)
$analyticsLandingCard.Margin = [System.Windows.Thickness]::new(0, 0, 0, 16)

$alStack = [System.Windows.Controls.StackPanel]::new()
$alStack.HorizontalAlignment = 'Center'
$analyticsLandingCard.Child = $alStack

$alIcon = New-Label ([string][char]0x2197) 32 $script:Palette.Accent $true
$alIcon.HorizontalAlignment = 'Center'
$alIcon.Margin = [System.Windows.Thickness]::new(0, 0, 0, 8)
$alStack.Children.Add($alIcon) | Out-Null

$alTitle = New-Label 'On-Demand Cloud & System Analytics' 16 $script:Palette.TextPrimary $true
$alTitle.HorizontalAlignment = 'Center'
$alTitle.Margin = [System.Windows.Thickness]::new(0, 0, 0, 6)
$alStack.Children.Add($alTitle) | Out-Null

$alDesc = New-Label "Click 'Get Analytics' above to gather a real-time snapshot of account health, cloud quotas, local cache allocation, background transfer queues, and system resources.`n`nDiagnostics operate strictly on-demand with zero background polling to ensure minimal CPU and battery usage." 12 $script:Palette.TextSecondary $false
$alDesc.TextWrapping = [System.Windows.TextWrapping]::Wrap
$alDesc.MaxWidth = 520
$alDesc.TextAlignment = [System.Windows.TextAlignment]::Center
$alDesc.Margin = [System.Windows.Thickness]::new(0, 0, 0, 16)
$alStack.Children.Add($alDesc) | Out-Null

$alActionBtn = [System.Windows.Controls.Button]::new()
$alActionBtn.Content = 'Get Analytics Now'
$alActionBtn.Padding = [System.Windows.Thickness]::new(18, 8, 18, 8)
$alActionBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.Accent)
$alActionBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#FFFFFF')
$alActionBtn.BorderThickness = [System.Windows.Thickness]::new(0)
$alActionBtn.FontWeight = [System.Windows.FontWeights]::SemiBold
$alActionBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$alActionBtn.HorizontalAlignment = 'Center'
$alActionBtn.Add_Click({ Start-AnalyticsCollection })
$alStack.Children.Add($alActionBtn) | Out-Null

$analyticsContent.Children.Add($analyticsLandingCard) | Out-Null

# 4-Column Summary Stat Grid
$analyticsSummaryGrid = [System.Windows.Controls.Grid]::new()
$analyticsSummaryGrid.Margin = [System.Windows.Thickness]::new(0, 0, 0, 14)
$analyticsSummaryGrid.Visibility = [System.Windows.Visibility]::Collapsed

for ($i = 0; $i -lt 4; $i++) {
    $col = [System.Windows.Controls.ColumnDefinition]::new()
    $col.Width = [System.Windows.GridLength]::new(1, [System.Windows.GridUnitType]::Star)
    $analyticsSummaryGrid.ColumnDefinitions.Add($col)
}

$statMounts = New-AnalyticsStatCard 'Drive Mounts' ([string][char]0x25CF) '#3B82F6'
[System.Windows.Controls.Grid]::SetColumn($statMounts.Card, 0)
$analyticsSummaryGrid.Children.Add($statMounts.Card) | Out-Null

$statTransfers = New-AnalyticsStatCard 'Active Transfers' ([string][char]0x2192) '#8B5CF6'
[System.Windows.Controls.Grid]::SetColumn($statTransfers.Card, 1)
$analyticsSummaryGrid.Children.Add($statTransfers.Card) | Out-Null

$statCache = New-AnalyticsStatCard 'SSD Local Cache' ([string][char]0x25A0) '#10B981'
[System.Windows.Controls.Grid]::SetColumn($statCache.Card, 2)
$analyticsSummaryGrid.Children.Add($statCache.Card) | Out-Null

$statNetwork = New-AnalyticsStatCard 'Network Latency' ([string][char]0x2197) '#06B6D4'
[System.Windows.Controls.Grid]::SetColumn($statNetwork.Card, 3)
$analyticsSummaryGrid.Children.Add($statNetwork.Card) | Out-Null

$analyticsContent.Children.Add($analyticsSummaryGrid) | Out-Null

# Card 1: Cloud accounts and mounts
$overviewCard = New-AnalyticsCard 'Cloud accounts and mounts' '#3B82F6'
$overviewCard.Card.Visibility = [System.Windows.Visibility]::Collapsed
$analyticsContent.Children.Add($overviewCard.Card) | Out-Null

$analyticsAccounts = New-AnalyticsRow $overviewCard.Stack 'Cloud accounts: Not yet collected.'
$analyticsMounts = New-AnalyticsRow $overviewCard.Stack 'Active mounted drives: Not yet collected.'
$analyticsAccounts.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#2563EB')
$analyticsMounts.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#16A34A')

$analyticsMountsBreakdownStack = [System.Windows.Controls.StackPanel]::new()
$analyticsMountsBreakdownStack.Margin = [System.Windows.Thickness]::new(0, 8, 0, 0)
$overviewCard.Stack.Children.Add($analyticsMountsBreakdownStack) | Out-Null

# Card 2: Network & latency diagnostics
$analyticsNetworkCard = New-AnalyticsCard 'Network & latency diagnostics' '#06B6D4'
$analyticsNetworkCard.Card.Visibility = [System.Windows.Visibility]::Collapsed
$analyticsContent.Children.Add($analyticsNetworkCard.Card) | Out-Null

$analyticsUploadSpeedRow = New-AnalyticsRow $analyticsNetworkCard.Stack 'Upload Throughput: Idle (0 B/s)'
$analyticsDownloadSpeedRow = New-AnalyticsRow $analyticsNetworkCard.Stack 'Download Throughput: On-demand streaming active (0 B/s idle)'
$analyticsPingRow = New-AnalyticsRow $analyticsNetworkCard.Stack 'Network Latency (Ping): Not yet measured'

$analyticsLatencyChartStack = [System.Windows.Controls.StackPanel]::new()
$analyticsLatencyChartStack.Margin = [System.Windows.Thickness]::new(0, 8, 0, 8)
$analyticsNetworkCard.Stack.Children.Add($analyticsLatencyChartStack) | Out-Null

$anExplBorder = [System.Windows.Controls.Border]::new()
$anExplBorder.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
$anExplBorder.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBorder)
$anExplBorder.BorderThickness = [System.Windows.Thickness]::new(1)
$anExplBorder.CornerRadius = [System.Windows.CornerRadius]::new(6)
$anExplBorder.Padding = [System.Windows.Thickness]::new(10, 8, 10, 8)
$anExplBorder.Margin = [System.Windows.Thickness]::new(0, 4, 0, 0)

$anExplText = New-Label ("Measurement Distinction: Network Ping measures raw IP ICMP round-trip latency. " +
    "Provider Response Time measures HTTP API TLS negotiation and server authentication. " +
    "Transfer Speed measures actual network streaming throughput. Local SSD Staging measures internal high-speed disk writes.") 11 $script:Palette.TextSecondary $false
$anExplText.TextWrapping = [System.Windows.TextWrapping]::Wrap
$anExplBorder.Child = $anExplText
$analyticsNetworkCard.Stack.Children.Add($anExplBorder) | Out-Null

# Card 3: Local SSD cache & staging diagnostics
$analyticsCacheCard = New-AnalyticsCard 'Local SSD cache & staging diagnostics' '#10B981'
$analyticsCacheCard.Card.Visibility = [System.Windows.Visibility]::Collapsed
$analyticsContent.Children.Add($analyticsCacheCard.Card) | Out-Null

$analyticsCacheDirRow = New-AnalyticsRow $analyticsCacheCard.Stack 'Cache Location: D:\CloudCache'
$analyticsCacheUsageRow = New-AnalyticsRow $analyticsCacheCard.Stack 'Cache Footprint: Calculating...'
$analyticsCacheProgressBar = [System.Windows.Controls.ProgressBar]::new()
$analyticsCacheProgressBar.Height = 8
$analyticsCacheProgressBar.Margin = [System.Windows.Thickness]::new(0, 4, 0, 6)
$analyticsCacheProgressBar.Minimum = 0
$analyticsCacheProgressBar.Maximum = 100
$analyticsCacheProgressBar.Value = 0
$analyticsCacheProgressBar.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#10B981')
$analyticsCacheProgressBar.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.InputBorder)
$analyticsCacheProgressBar.BorderThickness = [System.Windows.Thickness]::new(0)
$analyticsCacheCard.Stack.Children.Add($analyticsCacheProgressBar) | Out-Null

$analyticsCachePendingRow = New-AnalyticsRow $analyticsCacheCard.Stack 'Pending Staged Uploads: 0 pending files (0 B)'
$analyticsCacheTtlRow = New-AnalyticsRow $analyticsCacheCard.Stack ("Inactivity TTL: <1 GB: 5m " + [char]0x2022 + " 1-3 GB: 20m " + [char]0x2022 + " >3 GB: 45m " + [char]0x2022 + " In-Use Lock Protected")

# Card 4: Cloud storage
$storageCard = New-AnalyticsCard 'Cloud storage' '#F59E0B'
$storageCard.Card.Visibility = [System.Windows.Visibility]::Collapsed
$analyticsContent.Children.Add($storageCard.Card) | Out-Null

$analyticsStorageSummary = New-AnalyticsRow $storageCard.Stack 'Storage: Not yet collected'
$analyticsStorageSummary.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#B45309')
$analyticsStorageChart = [System.Windows.Controls.StackPanel]::new()
$storageCard.Stack.Children.Add($analyticsStorageChart) | Out-Null

$analyticsStorageTimestamp = New-Label '' 10 $script:Palette.TextMuted $false
$analyticsStorageTimestamp.Margin = [System.Windows.Thickness]::new(0, 4, 0, 0)
$storageCard.Stack.Children.Add($analyticsStorageTimestamp) | Out-Null

# Card 5: App resources (live)
$resourceCard = New-AnalyticsCard 'App resources (live)' '#14B8A6'
$resourceCard.Card.Visibility = [System.Windows.Visibility]::Collapsed
$analyticsContent.Children.Add($resourceCard.Card) | Out-Null

$analyticsAppRam = New-AnalyticsRow $resourceCard.Stack 'App RAM: Not yet collected.'
$analyticsAppCpu = New-AnalyticsRow $resourceCard.Stack 'App CPU: Not yet collected.'
$analyticsNetwork = New-AnalyticsRow $resourceCard.Stack 'Transfer speed: Unavailable (no active transfer telemetry).'
$analyticsAppProcessDetails = New-AnalyticsRow $resourceCard.Stack 'Process: Architecture x64'

$analyticsAppRam.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#0F766E')
$analyticsAppCpu.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#0F766E')
$analyticsNetwork.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#0F766E')
$analyticsAppProcessDetails.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextMuted)

# Card 6: Live transfers and staging queue
$analyticsTransferCard = New-AnalyticsCard 'Live transfers and staging queue' '#8B5CF6'
$analyticsTransferCard.Card.Visibility = [System.Windows.Visibility]::Collapsed
$analyticsContent.Children.Add($analyticsTransferCard.Card) | Out-Null

# Card 7: Local Monthly & Yearly Loop Recap (100% local history, zero cloud tracking)
$analyticsRecapCard = New-AnalyticsCard 'Loop Recap (Local History)' '#3B82F6'
$analyticsContent.Children.Add($analyticsRecapCard.Card) | Out-Null

$recapHeaderDock = [System.Windows.Controls.DockPanel]::new()
$recapHeaderDock.Margin = [System.Windows.Thickness]::new(0, 0, 0, 8)
$analyticsRecapCard.Stack.Children.Add($recapHeaderDock) | Out-Null

$recapBtnsPanel = [System.Windows.Controls.StackPanel]::new()
$recapBtnsPanel.Orientation = 'Horizontal'
$recapBtnsPanel.VerticalAlignment = 'Center'
[System.Windows.Controls.DockPanel]::SetDock($recapBtnsPanel, 'Right')
$recapHeaderDock.Children.Add($recapBtnsPanel) | Out-Null

$recapMonthBtn = [System.Windows.Controls.Button]::new()
$recapMonthBtn.Content = 'This Month'
$recapMonthBtn.Padding = [System.Windows.Thickness]::new(10, 4, 10, 4)
$recapMonthBtn.Margin = [System.Windows.Thickness]::new(0, 0, 6, 0)
$recapMonthBtn.FontSize = 11
$recapMonthBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$recapMonthBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.Accent)
$recapMonthBtn.Foreground = [System.Windows.Media.Brushes]::White
$recapMonthBtn.BorderThickness = [System.Windows.Thickness]::new(0)
$recapBtnsPanel.Children.Add($recapMonthBtn) | Out-Null

$recapYearBtn = [System.Windows.Controls.Button]::new()
$recapYearBtn.Content = 'This Year'
$recapYearBtn.Padding = [System.Windows.Thickness]::new(10, 4, 10, 4)
$recapYearBtn.FontSize = 11
$recapYearBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$recapYearBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
$recapYearBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$recapYearBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBorder)
$recapYearBtn.BorderThickness = [System.Windows.Thickness]::new(1)
$recapBtnsPanel.Children.Add($recapYearBtn) | Out-Null

$recapLoopImg = New-LoopMascotImage -Pose 'monthly-recap' -Size 44 -DecodeWidth 96
$recapLoopImg.Margin = [System.Windows.Thickness]::new(0, 0, 10, 0)
[System.Windows.Controls.DockPanel]::SetDock($recapLoopImg, 'Left')
$recapHeaderDock.Children.Add($recapLoopImg) | Out-Null

$recapTitleStack = [System.Windows.Controls.StackPanel]::new()
$recapTitleStack.VerticalAlignment = 'Center'
$recapHeadline = New-Label 'Monthly Loop Recap' 13 $script:Palette.TextPrimary $true
$recapSubline = New-Label '100% local backup & savings summary.' 10.5 $script:Palette.TextSecondary
$recapTitleStack.Children.Add($recapHeadline) | Out-Null
$recapTitleStack.Children.Add($recapSubline) | Out-Null
$recapHeaderDock.Children.Add($recapTitleStack) | Out-Null

$recapSummaryText = New-AnalyticsRow $analyticsRecapCard.Stack 'No completed transfers recorded for this period yet.'
$script:RecapPeriod = 'month'

function Update-AnalyticsLoopRecap {
    param([string]$Period = $script:RecapPeriod)
    try {
        if (-not (Get-Command Get-LocalRecapSummary -ErrorAction SilentlyContinue)) { return }
        $script:RecapPeriod = $Period
        $r = Get-LocalRecapSummary -Period $Period
        Set-LoopMascotPose -ImageControl $recapLoopImg -Pose ([string]$r.Pose)
        $recapHeadline.Text = if ($Period -eq 'month') { "Monthly Loop Recap ($($r.Label))" } else { "Yearly Loop Recap ($($r.Label))" }
        $recapSubline.Text = "Top drive: $($r.TopProvider) | Active days: $($r.ActiveDays)"
        $bStr = Format-RecapBytes -Bytes ([int64]$r.BytesProtected)
        $dStr = Format-RecapBytes -Bytes ([int64]$r.DuplicatesSaved)
        $cStr = Format-RecapBytes -Bytes ([int64]$r.CacheFreedBytes)
        $recapSummaryText.Text = "Protected: $($r.FilesProtected) files ($bStr)  |  Duplicates skipped: $($r.DuplicatesSkipped) ($dStr saved)  |  Cache freed: $cStr"
        $isMonth = ($Period -eq 'month')
        $recapMonthBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($(if ($isMonth) { $script:Palette.Accent } else { $script:Palette.ButtonBg }))
        $recapMonthBtn.Foreground = if ($isMonth) { [System.Windows.Media.Brushes]::White } else { [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary) }
        $recapYearBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($(if (-not $isMonth) { $script:Palette.Accent } else { $script:Palette.ButtonBg }))
        $recapYearBtn.Foreground = if (-not $isMonth) { [System.Windows.Media.Brushes]::White } else { [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary) }
    } catch { }
}

$recapMonthBtn.Add_Click({ Update-AnalyticsLoopRecap -Period 'month' })
$recapYearBtn.Add_Click({ Update-AnalyticsLoopRecap -Period 'year' })
Update-AnalyticsLoopRecap -Period 'month'

# Card 7b: Weekly Bandwidth & Local Usage Ledger (coalesced writes, zero server calls)
$analyticsBwCard = New-AnalyticsCard 'Weekly Bandwidth (Local Ledger)' '#10B981'
$analyticsContent.Children.Add($analyticsBwCard.Card) | Out-Null

$bwMetricsLine = New-AnalyticsRow $analyticsBwCard.Stack 'Uploaded: 0 B  |  Downloaded: 0 B  |  7-day Total: 0 B  |  Peak: --'
$bwBarsGrid = [System.Windows.Controls.Primitives.UniformGrid]::new()
$bwBarsGrid.Columns = 7
$bwBarsGrid.Margin = [System.Windows.Thickness]::new(0, 8, 0, 2)
$analyticsBwCard.Stack.Children.Add($bwBarsGrid) | Out-Null
$script:AnalyticsBwBarItems = @()
for ($bi = 0; $bi -lt 7; $bi++) {
    $colStack = [System.Windows.Controls.StackPanel]::new()
    $colStack.Margin = [System.Windows.Thickness]::new(3, 0, 3, 0)
    $barHost = [System.Windows.Controls.Border]::new()
    $barHost.Height = 44
    $barHost.CornerRadius = [System.Windows.CornerRadius]::new(4)
    $barHost.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
    $barHost.VerticalAlignment = 'Bottom'
    $barFill = [System.Windows.Controls.Border]::new()
    $barFill.Height = 3
    $barFill.CornerRadius = [System.Windows.CornerRadius]::new(4)
    $barFill.VerticalAlignment = 'Bottom'
    $barFill.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.Accent)
    $barHost.Child = $barFill
    $colLbl = New-Label '--' 9.5 $script:Palette.TextMuted
    $colLbl.HorizontalAlignment = 'Center'
    $colLbl.Margin = [System.Windows.Thickness]::new(0, 3, 0, 0)
    $colStack.Children.Add($barHost) | Out-Null
    $colStack.Children.Add($colLbl) | Out-Null
    $bwBarsGrid.Children.Add($colStack) | Out-Null
    $script:AnalyticsBwBarItems += @{ Host = $barHost; Fill = $barFill; Label = $colLbl }
}

$bwStorageNote = New-Label 'Stored locally in usage-ledger.json (flushed at most every 5 min when changed). Zero filenames or paths saved.' 10 $script:Palette.TextSecondary
$bwStorageNote.Margin = [System.Windows.Thickness]::new(0, 6, 0, 0)
$bwStorageNote.TextWrapping = 'Wrap'
$analyticsBwCard.Stack.Children.Add($bwStorageNote) | Out-Null

function Update-AnalyticsBandwidthCard {
    try {
        if (-not (Get-Command Get-UsageWeeklySnapshot -ErrorAction SilentlyContinue)) { return }
        if (Get-Command Get-ProtectedSavedSummary -ErrorAction SilentlyContinue) {
            $sum = Get-ProtectedSavedSummary -Settings $script:Settings
            if ($sum) {
                Update-UsageStorageMetrics -VerifiedBackedUpBytes ([int64]$sum.TotalBackedUpBytes) -DuplicatesSavedBytes ([int64]$sum.DuplicatesSavedBytes) -CacheReclaimedBytes ([int64]$sum.CacheReclaimedBytes)
            }
        }
        $snap = Get-UsageWeeklySnapshot
        $uTxt = Format-UsageBytes -Bytes ([int64]$snap.WeekUploadedBytes)
        $dTxt = Format-UsageBytes -Bytes ([int64]$snap.WeekDownloadedBytes)
        $tTxt = Format-UsageBytes -Bytes ([int64]$snap.WeekTotalBytes)
        $pTxt = if ($snap.PeakDayBytes -gt 0) { "$($snap.PeakDay) ($(Format-UsageBytes -Bytes ([int64]$snap.PeakDayBytes)))" } else { '--' }
        $bwMetricsLine.Text = "Uploaded: $uTxt  |  Downloaded: $dTxt  |  7-day Total: $tTxt  |  Peak: $pTxt"

        $maxDay = [int64]1
        foreach ($pt in $snap.DailySeries) {
            if ([int64]$pt.TotalBytes -gt $maxDay) { $maxDay = [int64]$pt.TotalBytes }
        }
        for ($i = 0; $i -lt 7 -and $i -lt $snap.DailySeries.Count; $i++) {
            $pt = $snap.DailySeries[$i]
            $item = $script:AnalyticsBwBarItems[$i]
            $item.Label.Text = [string]$pt.Label
            $ratio = if ($pt.TotalBytes -gt 0) { [Math]::Min(1.0, ([double]$pt.TotalBytes / [double]$maxDay)) } else { 0.0 }
            $item.Fill.Height = [Math]::Max(3.0, [Math]::Round(42.0 * $ratio, 1))
            $item.Fill.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($(if ($pt.TotalBytes -gt 0) { $script:Palette.Accent } else { $script:Palette.CardBorder }))
            $item.Host.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
            $item.Label.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextMuted)
        }
    } catch { }
}
Update-AnalyticsBandwidthCard

$analyticsTransferRoute = New-Label ("Source: Local SSD Cache (D:\CloudCache) " + [char]0x2192 + " Destination: Cloud Storage") 12 $script:Palette.TextPrimary $true
$analyticsTransferRoute.Margin = [System.Windows.Thickness]::new(0, 0, 0, 6)
$analyticsTransferCard.Stack.Children.Add($analyticsTransferRoute) | Out-Null

$atHeaderRow = [System.Windows.Controls.DockPanel]::new()
$atHeaderRow.Margin = [System.Windows.Thickness]::new(0, 2, 0, 4)

$analyticsTransferFileName = New-Label ("Idle " + [char]0x2022 + " No active background transfers") 13 $script:Palette.TextPrimary $true
[System.Windows.Controls.DockPanel]::SetDock($analyticsTransferFileName, 'Left')
$atHeaderRow.Children.Add($analyticsTransferFileName) | Out-Null

$analyticsTransferEta = New-Label 'Status: Idle' 12 '#8B5CF6' $true
[System.Windows.Controls.DockPanel]::SetDock($analyticsTransferEta, 'Right')
$analyticsTransferEta.HorizontalAlignment = 'Right'
$atHeaderRow.Children.Add($analyticsTransferEta) | Out-Null
$analyticsTransferCard.Stack.Children.Add($atHeaderRow) | Out-Null

$analyticsTransferProgressBar = [System.Windows.Controls.ProgressBar]::new()
$analyticsTransferProgressBar.Height = 8
$analyticsTransferProgressBar.Margin = [System.Windows.Thickness]::new(0, 6, 0, 8)
$analyticsTransferProgressBar.Minimum = 0
$analyticsTransferProgressBar.Maximum = 100
$analyticsTransferProgressBar.Value = 100
$analyticsTransferProgressBar.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#8B5CF6')
$analyticsTransferProgressBar.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBorder)
$analyticsTransferProgressBar.BorderThickness = [System.Windows.Thickness]::new(0)
$analyticsTransferCard.Stack.Children.Add($analyticsTransferProgressBar) | Out-Null

$analyticsTransferDetails = New-Label ("SSD Cache and Cloud remotes are synchronized " + [char]0x2022 + " Network uplink idle (0 B/s).") 11 $script:Palette.TextSecondary $false
$analyticsTransferDetails.Margin = [System.Windows.Thickness]::new(0, 0, 0, 10)
$analyticsTransferCard.Stack.Children.Add($analyticsTransferDetails) | Out-Null

$atControlsRow = [System.Windows.Controls.StackPanel]::new()
$atControlsRow.Orientation = [System.Windows.Controls.Orientation]::Horizontal
$atControlsRow.Margin = [System.Windows.Thickness]::new(0, 0, 0, 10)

$analyticsTransferPauseBtn = [System.Windows.Controls.Button]::new()
$analyticsTransferPauseBtn.Content = [string][char]0x23F8 + ' Pause Upload'
$analyticsTransferPauseBtn.Padding = [System.Windows.Thickness]::new(12, 5, 12, 5)
$analyticsTransferPauseBtn.Margin = [System.Windows.Thickness]::new(0, 0, 8, 0)
$analyticsTransferPauseBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
$analyticsTransferPauseBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBorder)
$analyticsTransferPauseBtn.BorderThickness = [System.Windows.Thickness]::new(1)
$analyticsTransferPauseBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$analyticsTransferPauseBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$analyticsTransferPauseBtn.IsEnabled = $false
$analyticsTransferPauseBtn.Add_Click({ Toggle-ActiveTransferPause })
$atControlsRow.Children.Add($analyticsTransferPauseBtn) | Out-Null

$analyticsTransferCancelBtn = [System.Windows.Controls.Button]::new()
$analyticsTransferCancelBtn.Content = [string][char]0x2715 + ' Cancel Transfer'
$analyticsTransferCancelBtn.Padding = [System.Windows.Thickness]::new(12, 5, 12, 5)
$analyticsTransferCancelBtn.Margin = [System.Windows.Thickness]::new(0, 0, 8, 0)
$analyticsTransferCancelBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
$analyticsTransferCancelBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBorder)
$analyticsTransferCancelBtn.BorderThickness = [System.Windows.Thickness]::new(1)
$analyticsTransferCancelBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$analyticsTransferCancelBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$analyticsTransferCancelBtn.IsEnabled = $false
$analyticsTransferCancelBtn.Add_Click({ Stop-ActiveTransfer })
$atControlsRow.Children.Add($analyticsTransferCancelBtn) | Out-Null

$analyticsTransferOpenCacheBtn = [System.Windows.Controls.Button]::new()
$analyticsTransferOpenCacheBtn.Content = 'Open Staging Cache in Explorer'
$analyticsTransferOpenCacheBtn.Padding = [System.Windows.Thickness]::new(12, 5, 12, 5)
$analyticsTransferOpenCacheBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
$analyticsTransferOpenCacheBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBorder)
$analyticsTransferOpenCacheBtn.BorderThickness = [System.Windows.Thickness]::new(1)
$analyticsTransferOpenCacheBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$analyticsTransferOpenCacheBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$analyticsTransferOpenCacheBtn.Add_Click({ Open-StagingCacheFolder })
$atControlsRow.Children.Add($analyticsTransferOpenCacheBtn) | Out-Null

$analyticsTransferCard.Stack.Children.Add($atControlsRow) | Out-Null

$analyticsTransferQueueStack = [System.Windows.Controls.StackPanel]::new()
$analyticsTransferCard.Stack.Children.Add($analyticsTransferQueueStack) | Out-Null

$atNoteBorder = [System.Windows.Controls.Border]::new()
$atNoteBorder.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
$atNoteBorder.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBorder)
$atNoteBorder.BorderThickness = [System.Windows.Thickness]::new(1)
$atNoteBorder.CornerRadius = [System.Windows.CornerRadius]::new(6)
$atNoteBorder.Padding = [System.Windows.Thickness]::new(10, 8, 10, 8)
$atNoteBorder.Margin = [System.Windows.Thickness]::new(0, 4, 0, 0)

$atNoteText = New-Label "How Staging Works: Large files copied to virtual drives write instantly to your local SSD cache (D:\CloudCache), so Windows Explorer never freezes. Files then stream sequentially to cloud storage in the background at your actual Internet uplink speed." 11 $script:Palette.TextSecondary $false
$atNoteText.TextWrapping = [System.Windows.TextWrapping]::Wrap
$atNoteBorder.Child = $atNoteText
$analyticsTransferCard.Stack.Children.Add($atNoteBorder) | Out-Null

$script:AnalyticsCpuBaseline = @{}
$script:AnalyticsStorageWorker = $null
$script:AnalyticsStorageLastStarted = [DateTime]::MinValue
$script:AnalyticsPendingUploadWorker = $null
$script:AnalyticsPendingUploadSnapshot = $null
$script:AnalyticsPendingUploadLastStarted = [DateTime]::MinValue
$script:AnalyticsPendingUploadLastCompleted = [DateTime]::MinValue
$script:AnalyticsCollectionInProgress = $false
$script:AnalyticsSnapshotCollected = $false
$script:AnalyticsLastCollectionTime = $null
$script:AnalyticsLastCollectionDurationMs = 0
$script:AnalyticsCollectionWatchdogTimer = $null
$script:AnalyticsCollectionStartTime = [DateTime]::MinValue
$script:AnalyticsCollectionStartCpu = [TimeSpan]::Zero

function Format-AnalyticsBytes([int64]$Bytes) {
    if ($Bytes -ge 1GB) { return ('{0:N2} GB' -f ($Bytes / 1GB)) }
    if ($Bytes -ge 1MB) { return ('{0:N1} MB' -f ($Bytes / 1MB)) }
    return ('{0:N0} KB' -f ($Bytes / 1KB))
}

function Set-AnalyticsStorageDisplay([object[]]$StorageRecords) {
    $analyticsStorageChart.Children.Clear()
    $validRecords = @($StorageRecords | Where-Object { $_ -and $_.TotalBytes -gt 0 -and $_.UsedBytes -ge 0 })
    if ($validRecords.Count -eq 0) {
        $analyticsStorageSummary.Text = 'Used and remaining storage: Unavailable (no verified provider quota data).'
        $analyticsStorageChart.Children.Add((New-AnalyticsRow $analyticsStorageChart 'Storage chart: Unavailable.')) | Out-Null
        return
    }

    $totalUsed = [int64]0
    $totalCapacity = [int64]0
    foreach ($record in $validRecords) {
        $totalUsed += [int64]$record.UsedBytes
        $totalCapacity += [int64]$record.TotalBytes
    }
    $remaining = [Math]::Max([int64]0, $totalCapacity - $totalUsed)
    $analyticsStorageSummary.Text = "Used: $(Format-AnalyticsBytes $totalUsed)   Remaining: $(Format-AnalyticsBytes $remaining)   ($($validRecords.Count) verified account(s))"
    $analyticsStorageTimestamp.Text = "Measured at: $([DateTime]::Now.ToString('HH:mm:ss')) (verified provider quota check)"

    foreach ($record in $validRecords) {
        $row = [System.Windows.Controls.StackPanel]::new()
        $row.Margin = [System.Windows.Thickness]::new(0, 4, 0, 4)
        $identity = [System.Collections.Generic.List[string]]::new()
        if ($record.ProviderId) { $identity.Add([string]$record.ProviderId) }
        if ($record.Name) { $identity.Add([string]$record.Name) }
        if ($record.Email) { $identity.Add([string]$record.Email) }
        if ($record.DriveLetter) { $identity.Add(([string]$record.DriveLetter).TrimEnd(':') + ':') }
        if ($null -ne $record.ResponseMilliseconds) { $identity.Add("$($record.ResponseMilliseconds) ms response") }
        $accountLabel = if ($identity.Count -gt 0) { [string]::Join(' | ', $identity) } else { 'Verified account' }
        $label = New-Label ("{0}`n{1} used of {2}" -f $accountLabel, (Format-AnalyticsBytes ([int64]$record.UsedBytes)), (Format-AnalyticsBytes ([int64]$record.TotalBytes))) 11 $script:Palette.TextSecondary
        $row.Children.Add($label) | Out-Null
        $bar = [System.Windows.Controls.ProgressBar]::new()
        $bar.Height = 7
        $bar.Minimum = 0
        $bar.Maximum = 100
        $bar.Value = [Math]::Min(100, [Math]::Max(0, ([double]$record.UsedBytes / [double]$record.TotalBytes) * 100))
        $bar.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.Accent)
        $bar.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.InputBorder)
        $bar.BorderThickness = [System.Windows.Thickness]::new(0)
        $row.Children.Add($bar) | Out-Null
        $analyticsStorageChart.Children.Add($row) | Out-Null
    }
}

function Start-AnalyticsStorageWorker([switch]$Force) {
    if ($script:AnalyticsStorageWorker -or
        (-not $Force -and ([DateTime]::UtcNow - $script:AnalyticsStorageLastStarted).TotalSeconds -lt 30)) { return }
    $script:AnalyticsStorageLastStarted = [DateTime]::UtcNow
    $analyticsStorageSummary.Text = 'Checking verified provider storage quotas...'
    try {
        $script:AnalyticsStorageWorker = Start-NSBackgroundOperation -ArgumentList @($PSScriptRoot) -ScriptBlock {
            param([string]$sourceRoot)
            $ErrorActionPreference = 'Stop'
            . (Join-Path $sourceRoot 'models\ConnectionState.ps1')
            . (Join-Path $sourceRoot 'services\SettingsManager.ps1')
            . (Join-Path $sourceRoot 'providers\GoogleDriveProvider.ps1')
            . (Join-Path $sourceRoot 'providers\TeraBoxProvider.ps1')
            . (Join-Path $sourceRoot 'providers\VpsProvider.ps1')
            . (Join-Path $sourceRoot 'providers\ProtonDriveProvider.ps1')
            . (Join-Path $sourceRoot 'providers\MegaProvider.ps1')
            . (Join-Path $sourceRoot 'providers\S3Provider.ps1')

            $records = [System.Collections.Generic.List[object]]::new()
            $errors = [System.Collections.Generic.List[string]]::new()
            $verifiedAccountCount = 0
            $accounts = @(Get-CloudAccounts)
            $savedAccountCount = $accounts.Count
            if ($accounts.Count -eq 0) {
                $accounts = @(
                    [pscustomobject]@{ Id = ''; ProviderId = 'gdrive'; DisplayName = 'Google Drive'; AccountEmail = ''; DriveLetter = (Get-PreferredDriveLetter 'gdrive') },
                    [pscustomobject]@{ Id = ''; ProviderId = 'terabox'; DisplayName = 'TeraBox'; AccountEmail = ''; DriveLetter = (Get-PreferredDriveLetter 'terabox') },
                    [pscustomobject]@{ Id = ''; ProviderId = 'vps'; DisplayName = 'VPS Remote'; AccountEmail = ''; DriveLetter = (Get-PreferredDriveLetter 'vps') },
                    [pscustomobject]@{ Id = ''; ProviderId = 'proton'; DisplayName = 'Proton Drive'; AccountEmail = ''; DriveLetter = (Get-PreferredDriveLetter 'proton') },
                    [pscustomobject]@{ Id = ''; ProviderId = 'mega'; DisplayName = 'MEGA'; AccountEmail = ''; DriveLetter = (Get-PreferredDriveLetter 'mega') },
                    [pscustomobject]@{ Id = ''; ProviderId = 's3'; DisplayName = 'S3 Storage'; AccountEmail = ''; DriveLetter = (Get-PreferredDriveLetter 's3') }
                )
            }
            foreach ($account in $accounts) {
                try {
                    $responseTimer = [System.Diagnostics.Stopwatch]::StartNew()
                    $check = Test-CloudProviderBackendSession -ProviderId $account.ProviderId -AccountId ([string]$account.Id)
                    $responseTimer.Stop()
                    if (-not $check -or -not $check.IsValid -or -not $check.UserInfo) { continue }
                    if ($account.ProviderId -eq 'gdrive' -and -not (Get-SafeProperty $check 'IdentityVerified' $false)) { continue }
                    $verifiedAccountCount++
                    $total = [int64](Get-SafeProperty $check.UserInfo 'QuotaTotal' (Get-SafeProperty $check.UserInfo 'QuotaTotalBytes' 0))
                    $used = [int64](Get-SafeProperty $check.UserInfo 'QuotaUsed' (Get-SafeProperty $check.UserInfo 'QuotaUsedBytes' -1))
                    if ($total -le 0 -or $used -lt 0) { continue }
                    $providerName = switch ([string]$account.ProviderId) {
                        'gdrive' { 'Google Drive' }
                        'terabox' { 'TeraBox' }
                        'vps' { 'VPS Remote' }
                        'proton' { 'Proton Drive' }
                        'mega' { 'MEGA' }
                        's3' { 'S3 Storage' }
                        default { [string]$account.ProviderId }
                    }
                    $verifiedName = if ($account.ProviderId -eq 'gdrive') {
                        [string](Get-SafeProperty $check.UserInfo 'DisplayName' '')
                    } else {
                        [string](Get-SafeProperty $check.UserInfo 'UserName' '')
                    }
                    $email = [string](Get-SafeProperty $check.UserInfo 'EmailAddress' '')
                    if (-not $verifiedName) { $verifiedName = [string]$account.DisplayName }
                    if (-not $email) { $email = [string]$account.AccountEmail }
                    $records.Add([pscustomobject]@{
                        AccountId = [string]$account.Id
                        ProviderId = $providerName
                        Name = $verifiedName
                        Email = $email
                        DriveLetter = [string]$account.DriveLetter
                        ResponseMilliseconds = [int]$responseTimer.ElapsedMilliseconds
                        UsedBytes = $used
                        TotalBytes = $total
                    })
                } catch {
                    $errors.Add((Format-SanitizedDiagnosticMessage ([string]$_.Exception.Message)))
                }
            }
            return [pscustomobject]@{
                Records = @($records.ToArray())
                Errors = @($errors.ToArray())
                AccountCount = if ($savedAccountCount -gt 0) { $savedAccountCount } else { $verifiedAccountCount }
            }
        }
    } catch {
        $script:AnalyticsStorageWorker = $null
        $analyticsStorageSummary.Text = "Used and remaining storage: Unavailable. $(Format-SanitizedDiagnosticMessage ([string]$_.Exception.Message))"
        $analyticsStorageChart.Children.Clear()
    }
}

function Stop-AnalyticsStorageWorker {
    if ($script:AnalyticsStorageWorker) {
        Stop-NSBackgroundOperation $script:AnalyticsStorageWorker
        $script:AnalyticsStorageWorker = $null
    }
}

function Update-AnalyticsPendingUploadsDisplay {
    [CmdletBinding()]
    param([AllowNull()][object]$Snapshot = $script:AnalyticsPendingUploadSnapshot)

    if (-not $Snapshot) {
        $analyticsCachePendingRow.Text = if ($script:AnalyticsPendingUploadWorker) {
            'Pending Staged Uploads: scanning local staged state in the background...'
        } else {
            'Pending Staged Uploads: unavailable; refresh Analytics to retry the local scan.'
        }
        $analyticsCachePendingRow.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextSecondary)
        return
    }
    if (-not [bool](Get-SafeProperty $Snapshot 'Success' $false)) {
        $analyticsCachePendingRow.Text = 'Pending Staged Uploads: unavailable; refresh Analytics to retry the local scan.'
        $analyticsCachePendingRow.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextSecondary)
        return
    }

    $count = [int](Get-SafeProperty $Snapshot 'Count' 0)
    $bytes = [int64](Get-SafeProperty $Snapshot 'Bytes' 0L)
    if ($count -gt 0) {
        $analyticsCachePendingRow.Text = "Pending Staged Uploads: $count file(s) ($(Format-AnalyticsBytes $bytes)) staged for cloud upload"
        $analyticsCachePendingRow.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#D97706')
    } else {
        $analyticsCachePendingRow.Text = "Pending Staged Uploads: 0 pending files (0 B) " + [char]0x2022 + ' Local SSD staging clean'
        $analyticsCachePendingRow.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextSecondary)
    }
}

function Start-AnalyticsPendingUploadWorker {
    if ($script:AnalyticsPendingUploadWorker -or
        -not (Get-Command Start-NSBackgroundOperation -ErrorAction SilentlyContinue)) { return $false }
    $cacheDir = if ($script:Settings.CacheDirectory) { [string]$script:Settings.CacheDirectory } else { 'D:\CloudCache' }
    try {
        $script:AnalyticsPendingUploadWorker = Start-NSBackgroundOperation `
            -ArgumentList @($PSScriptRoot, $cacheDir) `
            -ScriptBlock {
                param([string]$sourceRoot, [string]$cacheDirectory)
                $ErrorActionPreference = 'Stop'
                try {
                    . (Join-Path $sourceRoot 'models\ConnectionState.ps1')
                    . (Join-Path $sourceRoot 'services\SettingsManager.ps1')
                    . (Join-Path $sourceRoot 'services\VirtualDriveManager.ps1')
                    . (Join-Path $sourceRoot 'services\CloudTransferManager.ps1')
                    $items = @(Get-VirtualDrivePendingUploads -CacheDirectory $cacheDirectory)
                    $bytes = 0L
                    foreach ($item in $items) {
                        if ($item.Length) { $bytes += [int64]$item.Length }
                    }
                    return [pscustomobject]@{ Success = $true; Count = [int]$items.Count; Bytes = $bytes }
                } catch {
                    return [pscustomobject]@{ Success = $false; Count = 0; Bytes = 0L }
                }
            }
        $script:AnalyticsPendingUploadLastStarted = [DateTime]::UtcNow
        return $true
    } catch {
        $script:AnalyticsPendingUploadWorker = $null
        $script:AnalyticsPendingUploadSnapshot = [pscustomobject]@{ Success = $false; Count = 0; Bytes = 0L }
        $script:AnalyticsPendingUploadLastCompleted = [DateTime]::UtcNow
        return $false
    }
}

function Complete-AnalyticsPendingUploadWorker {
    if (-not $script:AnalyticsPendingUploadWorker -or
        -not (Test-NSBackgroundOperationCompleted $script:AnalyticsPendingUploadWorker)) { return $false }
    $worker = $script:AnalyticsPendingUploadWorker
    $script:AnalyticsPendingUploadWorker = $null
    try {
        $completed = Complete-NSBackgroundOperation $worker
        if ($completed.HadErrors -or $completed.Output.Count -eq 0) {
            $script:AnalyticsPendingUploadSnapshot = [pscustomobject]@{ Success = $false; Count = 0; Bytes = 0L }
        } else {
            $script:AnalyticsPendingUploadSnapshot = $completed.Output[-1]
        }
        $script:AnalyticsPendingUploadLastCompleted = [DateTime]::UtcNow
        if ($script:CurrentView -eq 'Analytics') { Update-AnalyticsPendingUploadsDisplay }
        return [bool](Get-SafeProperty $script:AnalyticsPendingUploadSnapshot 'Success' $false)
    } catch {
        $script:AnalyticsPendingUploadSnapshot = [pscustomobject]@{ Success = $false; Count = 0; Bytes = 0L }
        $script:AnalyticsPendingUploadLastCompleted = [DateTime]::UtcNow
        if ($script:CurrentView -eq 'Analytics') { Update-AnalyticsPendingUploadsDisplay }
        return $false
    }
}

function Stop-AnalyticsPendingUploadWorker {
    if (-not $script:AnalyticsPendingUploadWorker) { return }
    if (Test-NSBackgroundOperationCompleted $script:AnalyticsPendingUploadWorker) {
        [void](Complete-AnalyticsPendingUploadWorker)
    } else {
        try { Stop-NSBackgroundOperation $script:AnalyticsPendingUploadWorker } catch { }
        $script:AnalyticsPendingUploadWorker = $null
    }
}

function Get-AnalyticsPendingUploadSnapshot {
    $ageSeconds = ([DateTime]::UtcNow - $script:AnalyticsPendingUploadLastCompleted).TotalSeconds
    if ((-not $script:AnalyticsPendingUploadSnapshot -or $ageSeconds -ge 60) -and
        -not $script:AnalyticsPendingUploadWorker) {
        [void](Start-AnalyticsPendingUploadWorker)
    }
    return $script:AnalyticsPendingUploadSnapshot
}

function Update-AnalyticsMetrics {
    if ($script:CurrentView -ne 'Analytics') { return }
    $nowUtc = [DateTime]::UtcNow
    $accounts = @()
    $mountedDriveLetters = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $activeMountStatuses = @()

    try {
        $accounts = @(Get-CloudAccounts)
        $analyticsAccounts.Text = "Saved cloud accounts: $($accounts.Count)."

        foreach ($account in $accounts) {
            $letter = ([string]$account.DriveLetter).TrimEnd(':').TrimEnd('\')
            $status = Get-CachedUiDriveStatus -ProviderId ([string]$account.ProviderId) -AccountId ([string]$account.Id) -DriveLetter $letter
            if ($status -and $status.IsMounted -and $letter) {
                if ($mountedDriveLetters.Add($letter)) {
                    $activeMountStatuses += [pscustomobject]@{
                        Letter = $letter
                        Account = $account
                        Status = $status
                    }
                }
            }
        }
        foreach ($providerId in @('gdrive', 'terabox', 'vps', 'proton', 'mega', 's3')) {
            $status = Get-CachedUiDriveStatus -ProviderId $providerId
            $letter = ([string]$status.DriveLetter).TrimEnd(':').TrimEnd('\')
            if ($status -and $status.IsMounted -and $letter) {
                if ($mountedDriveLetters.Add($letter)) {
                    $activeMountStatuses += [pscustomobject]@{
                        Letter = $letter
                        Account = $null
                        Status = $status
                    }
                }
            }
        }
        $analyticsMounts.Text = "Active mounted drives: $($mountedDriveLetters.Count)."

        # Render mounts breakdown
        $analyticsMountsBreakdownStack.Children.Clear()
        if ($activeMountStatuses.Count -eq 0) {
            $noMountsLbl = New-Label "No virtual drives currently mounted. Go to Disks to mount cloud drives." 11 $script:Palette.TextMuted $false
            $analyticsMountsBreakdownStack.Children.Add($noMountsLbl) | Out-Null
        } else {
            foreach ($ms in $activeMountStatuses) {
                $mRow = [System.Windows.Controls.DockPanel]::new()
                $mRow.Margin = [System.Windows.Thickness]::new(0, 3, 0, 3)

                # Drive letter badge
                $lBadge = [System.Windows.Controls.Border]::new()
                $lBadge.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#2563EB')
                $lBadge.CornerRadius = [System.Windows.CornerRadius]::new(4)
                $lBadge.Padding = [System.Windows.Thickness]::new(6, 2, 6, 2)
                $lBadge.Margin = [System.Windows.Thickness]::new(0, 0, 8, 0)
                $lBadgeTxt = New-Label "$($ms.Letter):" 11 '#FFFFFF' $true
                $lBadge.Child = $lBadgeTxt
                [System.Windows.Controls.DockPanel]::SetDock($lBadge, 'Left')
                $mRow.Children.Add($lBadge) | Out-Null

                # Status indicator
                $isResponsive = $false
                try {
                    $isResponsive = [System.IO.Directory]::Exists("$($ms.Letter):\")
                } catch { }
                $hBadge = [System.Windows.Controls.Border]::new()
                $hBadge.CornerRadius = [System.Windows.CornerRadius]::new(4)
                $hBadge.Padding = [System.Windows.Thickness]::new(6, 2, 6, 2)
                $hColor = if ($isResponsive) { '#15803D' } else { '#D97706' }
                $hText = if ($isResponsive) { ([string][char]0x25CF + ' Healthy (Active)') } else { ([string][char]0x25B2 + ' Degraded') }
                $hBadgeTxt = New-Label $hText 10 $hColor $true
                $hBadge.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
                $hBadge.Child = $hBadgeTxt
                [System.Windows.Controls.DockPanel]::SetDock($hBadge, 'Right')
                $mRow.Children.Add($hBadge) | Out-Null

                # Account info
                $accName = if ($ms.Account -and $ms.Account.DisplayName) { [string]$ms.Account.DisplayName } else { 'Cloud Drive' }
                $accProv = if ($ms.Account -and $ms.Account.ProviderId) { [string]$ms.Account.ProviderId } else { 'Virtual Drive' }
                $accEmail = if ($ms.Account -and $ms.Account.AccountEmail) { " ($($ms.Account.AccountEmail))" } else { '' }
                $mDetails = New-Label ("$accName$accEmail " + [char]0x2022 + " $accProv " + [char]0x2022 + " Local Disk (WinFsp NTFS)") 11 $script:Palette.TextPrimary $false
                $mRow.Children.Add($mDetails) | Out-Null

                $analyticsMountsBreakdownStack.Children.Add($mRow) | Out-Null
            }
        }
    } catch {
        $analyticsAccounts.Text = 'Cloud accounts: Unavailable.'
        $analyticsMounts.Text = 'Active mounted drives: Unavailable.'
    }

    $appProc = $null
    try {
        $appProc = [System.Diagnostics.Process]::GetCurrentProcess()
        $cpuPct = Get-AnalyticsCpuPercent -Process $appProc -Now $nowUtc -Cores ([Math]::Max(1, [System.Environment]::ProcessorCount))
        $workingSetMb = [Math]::Round($appProc.WorkingSet64 / 1MB, 1)
        $privateMb = [Math]::Round($appProc.PrivateMemorySize64 / 1MB, 1)
        $analyticsAppRam.Text = "App RAM: $workingSetMb MB working set; $privateMb MB private memory."
        $analyticsAppCpu.Text = if ($null -ne $cpuPct) { "App CPU: $cpuPct% of all logical cores." } else { 'App CPU: sampling; value appears on the next refresh.' }

        $rcloneProcs = @(Get-Process -Name 'rclone' -ErrorAction SilentlyContinue)
        $rcloneMemMb = 0.0
        foreach ($rp in $rcloneProcs) {
            try { $rcloneMemMb += ($rp.WorkingSet64 / 1MB) } catch { }
        }
        $rcloneMemMb = [Math]::Round($rcloneMemMb, 1)
        $analyticsAppProcessDetails.Text = "Architecture: x64 " + [char]0x2022 + " PID: $($appProc.Id) " + [char]0x2022 +
            " Threads: $($appProc.Threads.Count) " + [char]0x2022 + " Handles: $($appProc.HandleCount) " + [char]0x2022 +
            " Rclone Daemons: $($rcloneProcs.Count) active ($rcloneMemMb MB RAM)"
    } catch {
        $analyticsAppRam.Text = 'App RAM: Unavailable.'
        $analyticsAppCpu.Text = 'App CPU: Unavailable.'
    } finally {
        if ($appProc) { $appProc.Dispose() }
    }

    # Update network transfer telemetry honestly from live VFS and streaming state
    $totalSpeed = 0.0
    $totalInProgress = 0
    $totalQueued = 0
    $totalCacheBytes = 0L

    try {
        foreach ($letter in $mountedDriveLetters) {
            $vfs = Get-VirtualDriveVfsStats -DriveLetter $letter
            if ($vfs.IsActive) {
                $totalSpeed += $vfs.TransferSpeed
                $totalInProgress += $vfs.UploadsInProgress
                $totalQueued += $vfs.UploadsQueued
                $totalCacheBytes += [int64]$vfs.CacheBytesUsed
            }
        }

        # Check active cloud transfer job if any
        if ($script:ActiveTransferJobId) {
            $jobSt = Get-CloudTransferStatus -JobId $script:ActiveTransferJobId
            if ($jobSt -and ($jobSt.Status -eq 'Running' -or $jobSt.Status -eq 'Uploading to provider')) {
                $totalSpeed += $jobSt.SmoothedSpeed
                $totalInProgress++
            }
        }

        $lat = if (Get-Command Measure-NetworkLatencyProbe -ErrorAction SilentlyContinue) { Measure-NetworkLatencyProbe } else { $null }
        $latText = if ($null -ne $lat -and $lat -ge 0) { "$lat ms ping" } else { "Ping N/A" }
        $bwPolicy = if ($script:Settings.BandwidthPolicy) { $script:Settings.BandwidthPolicy } else { 'Adaptive' }
        $effectiveRate = if (Get-Command Get-EffectiveBandwidthLimitRate -ErrorAction SilentlyContinue) { Get-EffectiveBandwidthLimitRate $script:Settings } else { 'off' }
        $rateDesc = if ($effectiveRate -eq 'off' -or -not $effectiveRate) { 'Unlimited' } else { "$effectiveRate" }

        $tp = Format-TransferThroughput -BytesPerSec $totalSpeed
        if ($totalInProgress -gt 0 -or $totalQueued -gt 0) {
            $analyticsNetwork.Text = "Transfer speed: $tp ($totalInProgress uploading, $totalQueued queued) $([char]0x2022) $latText $([char]0x2022) Limit: $rateDesc ($bwPolicy)."
        } elseif ($totalSpeed -gt 0) {
            $analyticsNetwork.Text = "Transfer speed: $tp (Idle) $([char]0x2022) $latText $([char]0x2022) Limit: $rateDesc ($bwPolicy)."
        } else {
            $analyticsNetwork.Text = "Transfer speed: 0 B/s (Idle) $([char]0x2022) $latText $([char]0x2022) Limit: $rateDesc ($bwPolicy)."
        }

        $analyticsUploadSpeedRow.Text = "Upload Throughput: $tp (Limit: $rateDesc " + [char]0x2022 + " Policy: $bwPolicy)"
        $analyticsDownloadSpeedRow.Text = "Download Throughput: On-demand cloud streaming active (0 B/s idle)"
        $analyticsPingRow.Text = "Network Latency (Ping): $latText (Target: Internet gateway / DNS probe)"

        # Update Summary Stat Cards
        $statMounts.Value.Text = "$($mountedDriveLetters.Count) / $($accounts.Count) Active"
        $statMounts.Subtitle.Text = "All mounted drives responsive"
        $statMounts.BadgeText.Text = if ($mountedDriveLetters.Count -gt 0) { [string][char]0x25CF + ' Healthy' } else { 'Idle' }
        $mountBadgeColor = if ($mountedDriveLetters.Count -gt 0) { '#15803D' } else { $script:Palette.TextMuted }
        $statMounts.BadgeText.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($mountBadgeColor)

        $statTransfers.Value.Text = "$totalInProgress Active " + [char]0x2022 + " $totalQueued Queued"
        $statTransfers.Subtitle.Text = if ($totalInProgress -gt 0) { "Transferring at $tp" } else { "Transfer queue idle" }
        $statTransfers.BadgeText.Text = if ($totalInProgress -gt 0) { 'Uploading' } else { 'Idle' }
        $xferBadgeColor = if ($totalInProgress -gt 0) { '#8B5CF6' } else { $script:Palette.TextMuted }
        $statTransfers.BadgeText.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($xferBadgeColor)

        $statNetwork.Value.Text = "$tp " + [char]0x2022 + " $latText"
        $statNetwork.Subtitle.Text = "Limit: $rateDesc ($bwPolicy)"
        $statNetwork.BadgeText.Text = if ($null -ne $lat -and $lat -lt 80) { [string][char]0x25CF + ' Optimal' } else { 'Normal' }
        $statNetwork.BadgeText.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#0D9488')
    } catch {
        $analyticsNetwork.Text = "Transfer speed: Unavailable (no active transfer telemetry)."
    }

    # Update Local SSD Cache diagnostics
    try {
        $cacheDir = if ($script:Settings.CacheDirectory) { [string]$script:Settings.CacheDirectory } else { 'D:\CloudCache' }
        $cacheQuotaGb = if ($script:Settings.CacheMaxGigabytes) { [int]$script:Settings.CacheMaxGigabytes } else { 20 }
        $quotaBytes = [int64]$cacheQuotaGb * 1GB
        $cacheDriveRoot = [System.IO.Path]::GetPathRoot($cacheDir)
        $hostFreeGb = 0.0
        try {
            $dInfo = [System.IO.DriveInfo]::new($cacheDriveRoot)
            $hostFreeGb = [Math]::Round($dInfo.AvailableFreeSpace / 1GB, 1)
        } catch { }

        $pressure = if ($quotaBytes -gt 0) { [Math]::Round(($totalCacheBytes / [double]$quotaBytes) * 100, 1) } else { 0.0 }
        $analyticsCacheDirRow.Text = "Cache Location: $cacheDir (Host Volume $cacheDriveRoot " + [char]0x2022 + " $hostFreeGb GB free disk space)"
        $analyticsCacheUsageRow.Text = "Cache Footprint: $(Format-AnalyticsBytes $totalCacheBytes) used of $cacheQuotaGb.00 GB quota ($pressure% utilized)"
        $analyticsCacheProgressBar.Value = [Math]::Min(100, [Math]::Max(0, $pressure))

        $statCache.Value.Text = "$([Math]::Round($totalCacheBytes / 1GB, 2)) GB / $cacheQuotaGb GB"
        $statCache.Subtitle.Text = "$pressure% Quota Pressure " + [char]0x2022 + " $hostFreeGb GB Host Free"
        $statCache.BadgeText.Text = if ($pressure -ge 85.0) { 'Warning' } else { 'Normal' }
        $cacheBadgeColor = if ($pressure -ge 85.0) { '#D97706' } else { '#15803D' }
        $statCache.BadgeText.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($cacheBadgeColor)

        # Check pending staged uploads
        $pendingSnapshot = Get-AnalyticsPendingUploadSnapshot
        Update-AnalyticsPendingUploadsDisplay -Snapshot $pendingSnapshot
    } catch {
        $analyticsCacheUsageRow.Text = 'Cache Footprint: Unavailable.'
    }

    if ($script:AnalyticsStorageWorker -and (Test-NSBackgroundOperationCompleted $script:AnalyticsStorageWorker)) {
        try {
            $completed = Complete-NSBackgroundOperation $script:AnalyticsStorageWorker
            $script:AnalyticsStorageWorker = $null
            if ($completed.HadErrors) {
                $analyticsStorageSummary.Text = 'Used and remaining storage: Unavailable (provider measurement failed).'
                $analyticsStorageChart.Children.Clear()
            } else {
                $storageResult = if ($completed.Output.Count -gt 0) { $completed.Output[-1] } else { $null }
                if (-not $storageResult) {
                    $analyticsStorageSummary.Text = 'Used and remaining storage: Unavailable (provider returned no quota data).'
                    $analyticsStorageChart.Children.Clear()
                } else {
                    $script:AnalyticsStorageRecords = @($storageResult.Records)
                    if ($accounts.Count -eq 0) {
                        $analyticsAccounts.Text = "Cloud accounts: $($storageResult.AccountCount) verified legacy provider session(s)."
                    }
                    Set-AnalyticsStorageDisplay @($storageResult.Records)
                    if ($storageResult.Errors.Count -gt 0 -and $storageResult.Records.Count -gt 0) {
                        $analyticsStorageSummary.Text += " Some provider checks were unavailable: $($storageResult.Errors[0])"
                    } elseif ($storageResult.Errors.Count -gt 0 -and $storageResult.Records.Count -eq 0) {
                        $analyticsStorageSummary.Text = "Used and remaining storage: Unavailable. $($storageResult.Errors[0])"
                    }

                    # Render provider latency comparison
                    $analyticsLatencyChartStack.Children.Clear()
                    foreach ($rec in @($storageResult.Records)) {
                        if ($null -ne $rec.ResponseMilliseconds) {
                            $latRow = [System.Windows.Controls.DockPanel]::new()
                            $latRow.Margin = [System.Windows.Thickness]::new(0, 2, 0, 2)
                            $provTitle = New-Label "$($rec.ProviderId) ($($rec.Name)) API Latency:" 11 $script:Palette.TextSecondary $false
                            [System.Windows.Controls.DockPanel]::SetDock($provTitle, 'Left')
                            $latRow.Children.Add($provTitle) | Out-Null
                            $provMs = New-Label "$($rec.ResponseMilliseconds) ms (HTTP API round-trip)" 11 '#06B6D4' $true
                            [System.Windows.Controls.DockPanel]::SetDock($provMs, 'Right')
                            $provMs.HorizontalAlignment = 'Right'
                            $latRow.Children.Add($provMs) | Out-Null
                            $analyticsLatencyChartStack.Children.Add($latRow) | Out-Null
                        }
                    }
                }
            }
        } catch {
            $script:AnalyticsStorageWorker = $null
            $analyticsStorageSummary.Text = 'Used and remaining storage: Unavailable (provider measurement failed).'
            $analyticsStorageChart.Children.Clear()
        }
    } elseif ($script:AnalyticsStorageWorker -and
        ([DateTime]::UtcNow - $script:AnalyticsStorageLastStarted).TotalSeconds -gt 30) {
        Stop-AnalyticsStorageWorker
        $analyticsStorageSummary.Text = 'Used and remaining storage: Unavailable (provider request timed out).'
        $analyticsStorageChart.Children.Clear()
    }
}

function Get-AnalyticsCpuPercent($Process, [DateTime]$Now, [int]$Cores = 1) {
    if ($null -eq $Process) { return $null }
    try {
        $pid = [int]$Process.Id
        $cpuTimes = $Process.TotalProcessorTime
        $previous = $null
        if ($script:AnalyticsCpuBaseline.ContainsKey($pid)) { $previous = $script:AnalyticsCpuBaseline[$pid] }
        $script:AnalyticsCpuBaseline[$pid] = @{ Cpu = $cpuTimes; At = $Now }
        if (-not $previous) { return $null }
        $cpuDelta = ($cpuTimes - $previous.Cpu).TotalSeconds
        $wallDelta = ($Now - $previous.At).TotalSeconds
        if ($wallDelta -le 0) { return $null }
        return [Math]::Round([Math]::Min(100, ($cpuDelta / ($wallDelta * $cores)) * 100), 1)
    } catch { return $null }
}

function Show-AnalyticsView {
    $script:CurrentView = 'Analytics'
    $disksView.Visibility = [System.Windows.Visibility]::Collapsed
    $optionsView.Visibility = [System.Windows.Visibility]::Collapsed
    $helpView.Visibility = [System.Windows.Visibility]::Collapsed
    $leaderboardView.Visibility = [System.Windows.Visibility]::Collapsed
    $analyticsView.Visibility = [System.Windows.Visibility]::Visible
    $logsView.Visibility = [System.Windows.Visibility]::Collapsed
    Stop-LogsViewLoad
    if (Get-Command Update-AnalyticsBandwidthCard -ErrorAction SilentlyContinue) { Update-AnalyticsBandwidthCard }
    Update-NavActiveState

    # If no snapshot has been captured, show landing card and hide diagnostic cards.
    # If a snapshot was already collected in this session, keep it displayed without starting collection.
    if (-not $script:AnalyticsSnapshotCollected) {
        if ($analyticsLandingCard) { $analyticsLandingCard.Visibility = [System.Windows.Visibility]::Visible }
        if ($analyticsSummaryGrid) { $analyticsSummaryGrid.Visibility = [System.Windows.Visibility]::Collapsed }
        if ($overviewCard -and $overviewCard.Card) { $overviewCard.Card.Visibility = [System.Windows.Visibility]::Collapsed }
        if ($analyticsNetworkCard -and $analyticsNetworkCard.Card) { $analyticsNetworkCard.Card.Visibility = [System.Windows.Visibility]::Collapsed }
        if ($analyticsCacheCard -and $analyticsCacheCard.Card) { $analyticsCacheCard.Card.Visibility = [System.Windows.Visibility]::Collapsed }
        if ($storageCard -and $storageCard.Card) { $storageCard.Card.Visibility = [System.Windows.Visibility]::Collapsed }
        if ($resourceCard -and $resourceCard.Card) { $resourceCard.Card.Visibility = [System.Windows.Visibility]::Collapsed }
        if ($analyticsTransferCard -and $analyticsTransferCard.Card) { $analyticsTransferCard.Card.Visibility = [System.Windows.Visibility]::Collapsed }
    } else {
        if ($analyticsLandingCard) { $analyticsLandingCard.Visibility = [System.Windows.Visibility]::Collapsed }
        if ($analyticsSummaryGrid) { $analyticsSummaryGrid.Visibility = [System.Windows.Visibility]::Visible }
        if ($overviewCard -and $overviewCard.Card) { $overviewCard.Card.Visibility = [System.Windows.Visibility]::Visible }
        if ($analyticsNetworkCard -and $analyticsNetworkCard.Card) { $analyticsNetworkCard.Card.Visibility = [System.Windows.Visibility]::Visible }
        if ($analyticsCacheCard -and $analyticsCacheCard.Card) { $analyticsCacheCard.Card.Visibility = [System.Windows.Visibility]::Visible }
        if ($storageCard -and $storageCard.Card) { $storageCard.Card.Visibility = [System.Windows.Visibility]::Visible }
        if ($resourceCard -and $resourceCard.Card) { $resourceCard.Card.Visibility = [System.Windows.Visibility]::Visible }
        $timeStr = if ($script:AnalyticsLastCollectionTime) { $script:AnalyticsLastCollectionTime.ToLocalTime().ToString('HH:mm:ss') } else { 'earlier' }
        $analyticsCollectionStatus.Text = "Status: Snapshot from $timeStr (collected in $($script:AnalyticsLastCollectionDurationMs) ms). Zero background polling."
    }
}

function Stop-AnalyticsCollection {
    Stop-AnalyticsStorageWorker
    Stop-AnalyticsPendingUploadWorker
    $script:AnalyticsCollectionInProgress = $false
    if ($script:AnalyticsCollectionWatchdogTimer) {
        try { $script:AnalyticsCollectionWatchdogTimer.Stop() } catch { }
        $script:AnalyticsCollectionWatchdogTimer = $null
    }
    if ($analyticsGetAnalyticsBtn) { $analyticsGetAnalyticsBtn.IsEnabled = $true }
    if ($analyticsRefreshAnalyticsBtn) { $analyticsRefreshAnalyticsBtn.IsEnabled = $true }
    if ($analyticsCancelBtn) { $analyticsCancelBtn.Visibility = [System.Windows.Visibility]::Collapsed }
}

function Start-AnalyticsCollection {
    if ($script:AnalyticsCollectionInProgress) { return }
    $script:AnalyticsCollectionInProgress = $true
    if ($analyticsGetAnalyticsBtn) { $analyticsGetAnalyticsBtn.IsEnabled = $false }
    if ($analyticsRefreshAnalyticsBtn) { $analyticsRefreshAnalyticsBtn.IsEnabled = $false }
    if ($analyticsCancelBtn) { $analyticsCancelBtn.Visibility = [System.Windows.Visibility]::Visible }
    $analyticsCollectionStatus.Text = 'Status: Collecting analytics on demand...'
    $analyticsCollectionErrors.Visibility = [System.Windows.Visibility]::Collapsed
    $analyticsCollectionErrors.Text = ''

    if ($analyticsLandingCard) { $analyticsLandingCard.Visibility = [System.Windows.Visibility]::Collapsed }
    if ($analyticsSummaryGrid) { $analyticsSummaryGrid.Visibility = [System.Windows.Visibility]::Visible }
    if ($overviewCard -and $overviewCard.Card) { $overviewCard.Card.Visibility = [System.Windows.Visibility]::Visible }
    if ($analyticsNetworkCard -and $analyticsNetworkCard.Card) { $analyticsNetworkCard.Card.Visibility = [System.Windows.Visibility]::Visible }
    if ($analyticsCacheCard -and $analyticsCacheCard.Card) { $analyticsCacheCard.Card.Visibility = [System.Windows.Visibility]::Visible }
    if ($storageCard -and $storageCard.Card) { $storageCard.Card.Visibility = [System.Windows.Visibility]::Visible }
    if ($resourceCard -and $resourceCard.Card) { $resourceCard.Card.Visibility = [System.Windows.Visibility]::Visible }

    $collectStopwatch = [System.Diagnostics.Stopwatch]::StartNew()
    $script:AnalyticsCollectionStartTime = [DateTime]::UtcNow
    try {
        $p = [System.Diagnostics.Process]::GetCurrentProcess()
        $script:AnalyticsCollectionStartCpu = $p.TotalProcessorTime
        $p.Dispose()
    } catch {
        $script:AnalyticsCollectionStartCpu = [TimeSpan]::Zero
    }

    Update-AnalyticsMetrics
    Start-AnalyticsStorageWorker -Force

    $script:AnalyticsCollectionWatchdogTimer = [System.Windows.Threading.DispatcherTimer]::new()
    $script:AnalyticsCollectionWatchdogTimer.Interval = [TimeSpan]::FromMilliseconds(400)
    $script:AnalyticsCollectionWatchdogTimer.Add_Tick({
        try {
            if ($script:CurrentView -ne 'Analytics' -or -not $script:AnalyticsCollectionInProgress) {
                Stop-AnalyticsCollection
                return
            }

            $done = $false
            $pendingUploadScanDone = $true
            if ($script:AnalyticsPendingUploadWorker) {
                if (Test-NSBackgroundOperationCompleted $script:AnalyticsPendingUploadWorker) {
                    [void](Complete-AnalyticsPendingUploadWorker)
                } elseif (([DateTime]::UtcNow - $script:AnalyticsPendingUploadLastStarted).TotalSeconds -gt 30) {
                    Stop-AnalyticsPendingUploadWorker
                    $script:AnalyticsPendingUploadSnapshot = [pscustomobject]@{ Success = $false; Count = 0; Bytes = 0L }
                    $script:AnalyticsPendingUploadLastCompleted = [DateTime]::UtcNow
                    Update-AnalyticsPendingUploadsDisplay
                } else {
                    $pendingUploadScanDone = $false
                }
            }
            if ($script:AnalyticsStorageWorker) {
                if (Test-NSBackgroundOperationCompleted $script:AnalyticsStorageWorker) {
                    try {
                        $completed = Complete-NSBackgroundOperation $script:AnalyticsStorageWorker
                        $script:AnalyticsStorageWorker = $null
                        if ($completed.HadErrors) {
                            $analyticsStorageSummary.Text = 'Used and remaining storage: Unavailable (provider measurement failed).'
                            $analyticsStorageChart.Children.Clear()
                        } else {
                            $storageResult = if ($completed.Output.Count -gt 0) { $completed.Output[-1] } else { $null }
                            if (-not $storageResult) {
                                $analyticsStorageSummary.Text = 'Used and remaining storage: Unavailable (provider returned no quota data).'
                                $analyticsStorageChart.Children.Clear()
                            } else {
                                $script:AnalyticsStorageRecords = @($storageResult.Records)
                                Set-AnalyticsStorageDisplay @($storageResult.Records)
                                if ($storageResult.Errors.Count -gt 0 -and $storageResult.Records.Count -gt 0) {
                                    $analyticsStorageSummary.Text += " Some provider checks were unavailable: $($storageResult.Errors[0])"
                                } elseif ($storageResult.Errors.Count -gt 0 -and $storageResult.Records.Count -eq 0) {
                                    $analyticsStorageSummary.Text = "Used and remaining storage: Unavailable. $($storageResult.Errors[0])"
                                }

                                # Render provider API latencies
                                $analyticsLatencyChartStack.Children.Clear()
                                foreach ($rec in @($storageResult.Records)) {
                                    if ($null -ne $rec.ResponseMilliseconds) {
                                        $latRow = [System.Windows.Controls.DockPanel]::new()
                                        $latRow.Margin = [System.Windows.Thickness]::new(0, 2, 0, 2)
                                        $provTitle = New-Label "$($rec.ProviderId) ($($rec.Name)) API Latency:" 11 $script:Palette.TextSecondary $false
                                        [System.Windows.Controls.DockPanel]::SetDock($provTitle, 'Left')
                                        $latRow.Children.Add($provTitle) | Out-Null
                                        $provMs = New-Label "$($rec.ResponseMilliseconds) ms (HTTP API round-trip)" 11 '#06B6D4' $true
                                        [System.Windows.Controls.DockPanel]::SetDock($provMs, 'Right')
                                        $provMs.HorizontalAlignment = 'Right'
                                        $latRow.Children.Add($provMs) | Out-Null
                                        $analyticsLatencyChartStack.Children.Add($latRow) | Out-Null
                                    }
                                }
                            }
                        }
                    } catch {
                        $script:AnalyticsStorageWorker = $null
                        $analyticsStorageSummary.Text = 'Used and remaining storage: Unavailable (provider measurement failed).'
                        $analyticsStorageChart.Children.Clear()
                    }
                    $done = $true
                } elseif (([DateTime]::UtcNow - $script:AnalyticsStorageLastStarted).TotalSeconds -gt 30) {
                    Stop-AnalyticsStorageWorker
                    $analyticsStorageSummary.Text = 'Used and remaining storage: Unavailable (provider request timed out).'
                    $analyticsStorageChart.Children.Clear()
                    $done = $true
                }
            } else {
                $done = $true
            }

            if ($done -and $pendingUploadScanDone) {
                $collectStopwatch.Stop()
                $script:AnalyticsSnapshotCollected = $true
                $script:AnalyticsLastCollectionTime = [DateTime]::UtcNow
                $script:AnalyticsLastCollectionDurationMs = [int]$collectStopwatch.ElapsedMilliseconds

                # Calculate measured CPU over collection duration
                try {
                    $endProc = [System.Diagnostics.Process]::GetCurrentProcess()
                    $endCpu = $endProc.TotalProcessorTime
                    $wallSeconds = ($script:AnalyticsLastCollectionTime - $script:AnalyticsCollectionStartTime).TotalSeconds
                    $cpuSeconds = ($endCpu - $script:AnalyticsCollectionStartCpu).TotalSeconds
                    $cores = [Math]::Max(1, [System.Environment]::ProcessorCount)
                    if ($wallSeconds -gt 0) {
                        $measuredCpu = [Math]::Round([Math]::Max(0.0, [Math]::Min(100.0, ($cpuSeconds / ($wallSeconds * $cores)) * 100.0)), 1)
                        $analyticsAppCpu.Text = "App CPU: $measuredCpu% of all logical cores (sampled over $($wallSeconds.ToString('0.0'))s collection snapshot)."
                    }
                    $endProc.Dispose()
                } catch { }

                $analyticsCollectionStatus.Text = "Status: Snapshot captured at $([DateTime]::Now.ToString('HH:mm:ss')) in $($script:AnalyticsLastCollectionDurationMs) ms. Zero background polling."
                Stop-AnalyticsCollection
            }
        } catch {
            Stop-AnalyticsCollection
        }
    })
    $script:AnalyticsCollectionWatchdogTimer.Start()
}


# ------------------------------------------------------------------------------
# 5. LOGS VIEW (bounded local application events + honest privacy notice)
# ------------------------------------------------------------------------------
$logsView = [System.Windows.Controls.DockPanel]::new()
$logsView.Margin = [System.Windows.Thickness]::new(24, 20, 24, 20)
$logsView.Visibility = [System.Windows.Visibility]::Collapsed
$mainArea.Children.Add($logsView) | Out-Null

$logsHeader = [System.Windows.Controls.DockPanel]::new()
[System.Windows.Controls.DockPanel]::SetDock($logsHeader, 'Top')
$logsHeader.Margin = [System.Windows.Thickness]::new(0, 0, 0, 16)
$logsView.Children.Add($logsHeader) | Out-Null

$backFromLogsBtn = [System.Windows.Controls.Button]::new()
$backFromLogsBtn.Content = '< Back to Disks'
$backFromLogsBtn.Padding = [System.Windows.Thickness]::new(14, 6, 14, 6)
$backFromLogsBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
$backFromLogsBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBorder)
$backFromLogsBtn.BorderThickness = [System.Windows.Thickness]::new(1)
$backFromLogsBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$backFromLogsBtn.Cursor = [System.Windows.Input.Cursors]::Hand
[System.Windows.Controls.DockPanel]::SetDock($backFromLogsBtn, 'Right')
$logsHeader.Children.Add($backFromLogsBtn) | Out-Null

$logsTitles = [System.Windows.Controls.StackPanel]::new()
$logsTitle = New-Label 'Logs' 22 $script:Palette.TextPrimary $true
$logsSubtitle = New-Label 'Bounded record of mount, restore, and reconnect events stored locally on this machine.' 12 $script:Palette.TextSecondary
$logsTitles.Children.Add($logsTitle) | Out-Null
$logsTitles.Children.Add($logsSubtitle) | Out-Null
$logsHeader.Children.Add($logsTitles) | Out-Null

# Filter bar
$logsFilterBar = [System.Windows.Controls.DockPanel]::new()
[System.Windows.Controls.DockPanel]::SetDock($logsFilterBar, 'Top')
$logsFilterBar.Margin = [System.Windows.Thickness]::new(0, 0, 0, 10)
$logsView.Children.Add($logsFilterBar) | Out-Null

$logsButtons = [System.Windows.Controls.StackPanel]::new()
$logsButtons.Orientation = 'Horizontal'
[System.Windows.Controls.DockPanel]::SetDock($logsButtons, 'Left')
$logsFilterBar.Children.Add($logsButtons) | Out-Null

$logsRefreshBtn = [System.Windows.Controls.Button]::new()
$logsRefreshBtn.Content = 'Refresh'
$logsRefreshBtn.Padding = [System.Windows.Thickness]::new(12, 5, 12, 5)
$logsRefreshBtn.Margin = [System.Windows.Thickness]::new(0, 0, 8, 0)
$logsRefreshBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$logsButtons.Children.Add($logsRefreshBtn) | Out-Null

$logsNewerBtn = [System.Windows.Controls.Button]::new()
$logsNewerBtn.Content = 'Newer entries'
$logsNewerBtn.Padding = [System.Windows.Thickness]::new(12, 5, 12, 5)
$logsNewerBtn.Margin = [System.Windows.Thickness]::new(0, 0, 8, 0)
$logsNewerBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$logsNewerBtn.IsEnabled = $false
$logsButtons.Children.Add($logsNewerBtn) | Out-Null

$logsOlderBtn = [System.Windows.Controls.Button]::new()
$logsOlderBtn.Content = 'Older entries'
$logsOlderBtn.Padding = [System.Windows.Thickness]::new(12, 5, 12, 5)
$logsOlderBtn.Margin = [System.Windows.Thickness]::new(0, 0, 8, 0)
$logsOlderBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$logsOlderBtn.IsEnabled = $false
$logsButtons.Children.Add($logsOlderBtn) | Out-Null

$logsOpenFolderBtn = [System.Windows.Controls.Button]::new()
$logsOpenFolderBtn.Content = 'Open logs folder'
$logsOpenFolderBtn.Padding = [System.Windows.Thickness]::new(12, 5, 12, 5)
$logsOpenFolderBtn.Margin = [System.Windows.Thickness]::new(0, 0, 8, 0)
$logsOpenFolderBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$logsButtons.Children.Add($logsOpenFolderBtn) | Out-Null

$logsClearBtn = [System.Windows.Controls.Button]::new()
$logsClearBtn.Content = 'Clear logs'
$logsClearBtn.Padding = [System.Windows.Thickness]::new(12, 5, 12, 5)
$logsClearBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$logsButtons.Children.Add($logsClearBtn) | Out-Null

$logsFilterStack = [System.Windows.Controls.StackPanel]::new()
$logsFilterStack.Orientation = 'Horizontal'
[System.Windows.Controls.DockPanel]::SetDock($logsFilterStack, 'Right')
$logsFilterBar.Children.Add($logsFilterStack) | Out-Null

$logsSeverityLabel = New-Label 'Severity:' 11 $script:Palette.TextSecondary
$logsSeverityLabel.VerticalAlignment = 'Center'
$logsSeverityLabel.Margin = [System.Windows.Thickness]::new(0, 0, 6, 0)
$logsFilterStack.Children.Add($logsSeverityLabel) | Out-Null

$logsSeverityCombo = [System.Windows.Controls.ComboBox]::new()
$logsSeverityCombo.Width = 130
$logsSeverityCombo.Margin = [System.Windows.Thickness]::new(0, 0, 14, 0)
foreach ($item in @('All severities', 'Info', 'Warning', 'Error')) { [void]$logsSeverityCombo.Items.Add($item) }
$logsSeverityCombo.SelectedIndex = 0
$logsFilterStack.Children.Add($logsSeverityCombo) | Out-Null

$logsAccountLabel = New-Label 'Account:' 11 $script:Palette.TextSecondary
$logsAccountLabel.VerticalAlignment = 'Center'
$logsAccountLabel.Margin = [System.Windows.Thickness]::new(0, 0, 6, 0)
$logsFilterStack.Children.Add($logsAccountLabel) | Out-Null

$logsAccountCombo = [System.Windows.Controls.ComboBox]::new()
$logsAccountCombo.Width = 220
$logsAccountCombo.SelectedIndex = 0
$logsFilterStack.Children.Add($logsAccountCombo) | Out-Null

$logsSearchLabel = New-Label 'Search:' 11 $script:Palette.TextSecondary
$logsSearchLabel.VerticalAlignment = 'Center'
$logsSearchLabel.Margin = [System.Windows.Thickness]::new(14, 0, 6, 0)
$logsFilterStack.Children.Add($logsSearchLabel) | Out-Null

$logsSearchBox = [System.Windows.Controls.TextBox]::new()
$logsSearchBox.Width = 150
$logsSearchBox.Height = 26
$logsSearchBox.VerticalContentAlignment = 'Center'
$logsSearchBox.ToolTip = 'Search the current log page'
$logsFilterStack.Children.Add($logsSearchBox) | Out-Null

# Event list card
$logsListCard = [System.Windows.Controls.Border]::new()
$logsListCard.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBg)
$logsListCard.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBorder)
$logsListCard.BorderThickness = [System.Windows.Thickness]::new(1)
$logsListCard.CornerRadius = [System.Windows.CornerRadius]::new(8)
$logsListCard.Padding = [System.Windows.Thickness]::new(14)
$logsListCard.Margin = [System.Windows.Thickness]::new(0, 0, 0, 16)
[System.Windows.Controls.DockPanel]::SetDock($logsListCard, 'Top')
$logsView.Children.Add($logsListCard) | Out-Null

$logsListStack = [System.Windows.Controls.StackPanel]::new()
$logsListCard.Child = $logsListStack

$logsStatusLine = New-Label 'Showing 0 entries.' 11 $script:Palette.TextMuted
$logsStatusLine.Margin = [System.Windows.Thickness]::new(0, 0, 0, 8)
$logsListStack.Children.Add($logsStatusLine) | Out-Null

$logsEmptyLoopBar = [System.Windows.Controls.StackPanel]::new()
$logsEmptyLoopBar.Orientation = 'Horizontal'
$logsEmptyLoopBar.Margin = [System.Windows.Thickness]::new(0, 0, 0, 8)
$logsEmptyLoopImg = New-LoopMascotImage -Pose 'bug-hunt' -Size 34 -DecodeWidth 96
$logsEmptyLoopImg.Margin = [System.Windows.Thickness]::new(0, 0, 8, 0)
$logsEmptyLoopBar.Children.Add($logsEmptyLoopImg) | Out-Null
$logsEmptyLoopTxt = New-Label 'No log entries yet. Loop records mounts, updates, and reconnect events locally here.' 11 $script:Palette.TextSecondary
$logsEmptyLoopTxt.VerticalAlignment = 'Center'
$logsEmptyLoopTxt.TextWrapping = 'Wrap'
$logsEmptyLoopBar.Children.Add($logsEmptyLoopTxt) | Out-Null
$logsListStack.Children.Add($logsEmptyLoopBar) | Out-Null

$logsTextBox = [System.Windows.Controls.TextBox]::new()
$logsTextBox.IsReadOnly = $true
$logsTextBox.VerticalScrollBarVisibility = 'Auto'
$logsTextBox.HorizontalScrollBarVisibility = 'Auto'
$logsTextBox.FontFamily = 'Consolas, Courier New'
$logsTextBox.FontSize = 11
$logsTextBox.MinHeight = 220
$logsTextBox.MaxHeight = 330
$logsTextBox.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.InputBg)
$logsTextBox.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.InputBorder)
$logsTextBox.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$logsTextBox.Text = 'No log entries yet. Mount and reconnect events appear here.'
$logsListStack.Children.Add($logsTextBox) | Out-Null

# Privacy / retention notice card
$logsPrivacyCard = [System.Windows.Controls.Border]::new()
$logsPrivacyCard.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBg)
$logsPrivacyCard.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBorder)
$logsPrivacyCard.BorderThickness = [System.Windows.Thickness]::new(1)
$logsPrivacyCard.CornerRadius = [System.Windows.CornerRadius]::new(8)
$logsPrivacyCard.Padding = [System.Windows.Thickness]::new(14)
$logsView.Children.Add($logsPrivacyCard) | Out-Null

$logsPrivacyStack = [System.Windows.Controls.StackPanel]::new()
$logsPrivacyCard.Child = $logsPrivacyStack

$logsPrivacyTitle = New-Label 'Privacy and retention' 14 $script:Palette.TextPrimary $true
$logsPrivacyTitle.Margin = [System.Windows.Thickness]::new(0, 0, 0, 8)
$logsPrivacyStack.Children.Add($logsPrivacyTitle) | Out-Null

function New-PrivacyLine([string]$Text) {
    $tb = New-Label $Text 11 $script:Palette.TextSecondary
    $tb.Margin = [System.Windows.Thickness]::new(0, 2, 0, 2)
    $tb.TextWrapping = 'Wrap'
    return $tb
}
$script:LogsPrivacyLines = @(
    (New-PrivacyLine 'Stored locally: %LOCALAPPDATA%\NSCloudDrive\logs only. application.jsonl and startup-restore.jsonl are event records from this application; rclone-<mount>.log files contain per-mount provider output. Nothing is sent anywhere by NS Cloud Drive itself.'),
    (New-PrivacyLine 'Redaction: every application log message passes a sanitizer before it is written; authorization codes, access and refresh tokens, passwords, and session cookies are replaced with [REDACTED]. Per-mount rclone output is produced by rclone itself and is not reparsed by this application.'),
    (New-PrivacyLine 'Provider access: mounts use the Google Drive API through rclone and the TeraBox bridge service, per the account you configured. NS Cloud Drive does not collect analytics and does not upload your logs.'),
    (New-PrivacyLine 'Retention: bounded storage; application.jsonl rotates at 2 MB keeping one predecessor, and per-mount logs rotate at 5 MB the same way. Clear logs removes both generations of every log file in the folder.')
)
foreach ($line in $script:LogsPrivacyLines) { $logsPrivacyStack.Children.Add($line) | Out-Null }

$script:LogsRenderedEntries = @()
$script:LogsPageOffset = 0
$script:LogsPageSize = 200
$script:LogsHasOlderEntries = $false
$script:LogsFilterUpdateInProgress = $false
$script:LogsSearchText = ''
$script:LogsLoadOperation = $null
$script:LogsLoadStartedAt = $null
$script:LogsLoadTimer = [System.Windows.Threading.DispatcherTimer]::new()
$script:LogsLoadTimer.Interval = [TimeSpan]::FromMilliseconds(100)

function Format-LogsEntryLine($entry) {
    return ("{0} | {1,-7} | {2,-7} | {3,-16} | {4} | {5}" -f `
        $(try { ([string]$entry.timestampUtc) } catch { '' }), `
        $(try { ([string]$entry.severity) } catch { '' }), `
        $(try { [string]$entry.provider } catch { '' }), `
        $(try { [string]$entry.operation } catch { '' }), `
        $(try { if ($null -ne $entry.durationMs -and [int]$entry.durationMs -ge 0) { "$([int]$entry.durationMs) ms" } else { '-' } } catch { '-' }), `
        $(try { [string]$entry.message } catch { '' }))
}

function Render-LogsViewContent {
    $entries = @($script:LogsRenderedEntries)
    $severitySel = if ($logsSeverityCombo.SelectedItem) { [string]$logsSeverityCombo.SelectedItem } else { 'All severities' }
    $accountSel = if ($logsAccountCombo.SelectedItem) { [string]$logsAccountCombo.SelectedItem } else { 'All accounts' }

    # Rebuild the account filter from cached entries (sorted, unique, no PII beyond labels the user chose).
    $accountKeys = [System.Collections.Generic.List[string]]::new()
    $accountKeys.Add('All accounts')
    foreach ($entry in $entries) {
        try {
            $label = ([string]$entry.accountLabel).Trim()
            $id = ([string]$entry.accountId).Trim()
            $value = if ($label) { $label } elseif ($id) { $id } else { '' }
            if ($value -and -not $accountKeys.Contains($value)) { $accountKeys.Add($value) }
        } catch { }
    }
    $script:LogsFilterUpdateInProgress = $true
    try {
        $logsAccountCombo.Items.Clear()
        foreach ($value in $accountKeys) { [void]$logsAccountCombo.Items.Add($value) }
        if ($accountKeys.Contains($accountSel)) { $logsAccountCombo.SelectedItem = $accountSel } else { $logsAccountCombo.SelectedIndex = 0; $accountSel = 'All accounts' }
    } finally {
        $script:LogsFilterUpdateInProgress = $false
    }

    $filtered = [System.Collections.Generic.List[object]]::new()
    foreach ($entry in $entries) {
        try {
            if ($severitySel -ne 'All severities' -and ([string]$entry.severity) -ne $severitySel) { continue }
            if ($accountSel -ne 'All accounts') {
                $label = ([string]$entry.accountLabel).Trim()
                $id = ([string]$entry.accountId).Trim()
                if ($label -ne $accountSel -and $id -ne $accountSel) { continue }
            }
            if ($script:LogsSearchText -and
                (Format-LogsEntryLine $entry).IndexOf($script:LogsSearchText, [System.StringComparison]::OrdinalIgnoreCase) -lt 0) { continue }
            $filtered.Add($entry)
        } catch { }
    }

    $lines = [System.Collections.Generic.List[string]]::new()
    foreach ($entry in $filtered) {
        try { $lines.Add((Format-LogsEntryLine $entry)) } catch { }
    }
    $logsTextBox.Text = if ($lines.Count -gt 0) { [string]::Join([Environment]::NewLine, $lines) } else { 'No matching log entries. Events are written when accounts mount, restore, or reconnect.' }
    if ($logsEmptyLoopBar) {
        $logsEmptyLoopBar.Visibility = if ($lines.Count -gt 0) { [System.Windows.Visibility]::Collapsed } else { [System.Windows.Visibility]::Visible }
    }
    $pageNumber = [int][Math]::Floor($script:LogsPageOffset / $script:LogsPageSize) + 1
    $logsStatusLine.Text = "Page $pageNumber; showing $($filtered.Count) of $($entries.Count) entries (newest first, bounded pages)."
    $logsNewerBtn.IsEnabled = $script:LogsPageOffset -gt 0
    $logsOlderBtn.IsEnabled = $script:LogsHasOlderEntries
}

function Stop-LogsViewLoad {
    $script:LogsLoadTimer.Stop()
    if ($script:LogsLoadOperation) {
        Stop-NSBackgroundOperation $script:LogsLoadOperation
        $script:LogsLoadOperation = $null
    }
    $script:LogsLoadStartedAt = $null
}

function Update-LogsViewContent {
    if ($script:LogsLoadOperation) { return }
    $logsStatusLine.Text = 'Loading recent log entries...'
    $logsTextBox.Text = 'Loading logs...'
    $logsNewerBtn.IsEnabled = $false
    $logsOlderBtn.IsEnabled = $false
    try {
        $script:LogsLoadOperation = Start-NSBackgroundOperation -ArgumentList @(
            $PSScriptRoot, [int]$script:LogsPageSize, [int]$script:LogsPageOffset
        ) -ScriptBlock {
            param([string]$sourceRoot, [int]$pageSize, [int]$skipEntries)
            $ErrorActionPreference = 'Stop'
            . (Join-Path $sourceRoot 'models\ConnectionState.ps1')
            Read-ApplicationLogEntries -MaxEntries ($pageSize + 1) -SkipEntries $skipEntries
        }
        $script:LogsLoadStartedAt = [DateTime]::UtcNow
        $script:LogsLoadTimer.Start()
    } catch {
        $script:LogsLoadOperation = $null
        $script:LogsLoadStartedAt = $null
        $logsStatusLine.Text = 'Log loading failed.'
        $logsTextBox.Text = "Unable to load logs: $(Format-SanitizedDiagnosticMessage ([string]$_.Exception.Message))"
    }
}

$script:LogsLoadTimer.Add_Tick({
    if ($script:CurrentView -ne 'Logs') {
        Stop-LogsViewLoad
        return
    }
    if (-not $script:LogsLoadOperation) {
        $script:LogsLoadTimer.Stop()
        return
    }
    if (-not (Test-NSBackgroundOperationCompleted $script:LogsLoadOperation)) {
        if ($script:LogsLoadStartedAt -and ([DateTime]::UtcNow - $script:LogsLoadStartedAt).TotalSeconds -gt 10) {
            Stop-LogsViewLoad
            $logsStatusLine.Text = 'Log loading timed out.'
            $logsTextBox.Text = 'Unable to load logs: the local log reader exceeded its 10 second limit. Use Refresh to retry.'
        }
        return
    }

    try {
        $completed = Complete-NSBackgroundOperation $script:LogsLoadOperation
        $script:LogsLoadOperation = $null
        $script:LogsLoadStartedAt = $null
        $script:LogsLoadTimer.Stop()
        if ($completed.HadErrors) {
            $message = if ($completed.Errors.Count -gt 0) { [string]$completed.Errors[0].Exception.Message } else { 'The log reader failed.' }
            $logsStatusLine.Text = 'Log loading failed.'
            $logsTextBox.Text = "Unable to load logs: $(Format-SanitizedDiagnosticMessage $message)"
            return
        }
        $loadedEntries = @($completed.Output)
        $script:LogsHasOlderEntries = $loadedEntries.Count -gt $script:LogsPageSize
        if ($script:LogsHasOlderEntries) {
            $loadedEntries = @($loadedEntries | Select-Object -Skip 1)
        }
        $script:LogsRenderedEntries = $loadedEntries
        Render-LogsViewContent
    } catch {
        Stop-LogsViewLoad
        $logsStatusLine.Text = 'Log loading failed.'
        $logsTextBox.Text = "Unable to load logs: $(Format-SanitizedDiagnosticMessage ([string]$_.Exception.Message))"
    }
})

function Show-LogsView {
    $script:CurrentView = 'Logs'
    $disksView.Visibility = [System.Windows.Visibility]::Collapsed
    $optionsView.Visibility = [System.Windows.Visibility]::Collapsed
    $helpView.Visibility = [System.Windows.Visibility]::Collapsed
    $analyticsView.Visibility = [System.Windows.Visibility]::Collapsed
    $leaderboardView.Visibility = [System.Windows.Visibility]::Collapsed
    $logsView.Visibility = [System.Windows.Visibility]::Visible
    Stop-AnalyticsCollection
    $script:AnalyticsStorageLastStarted = [DateTime]::MinValue
    Update-NavActiveState
    $script:LogsPageOffset = 0
    Update-LogsViewContent
}

# ------------------------------------------------------------------------------
# LEADERBOARD VIEW (Phase 1: 100% Local Preview -- Zero Server Calls, Zero Idle RAM)
# ------------------------------------------------------------------------------
$leaderboardView = [System.Windows.Controls.DockPanel]::new()
$leaderboardView.Margin = [System.Windows.Thickness]::new(18, 16, 18, 16)
$leaderboardView.Visibility = [System.Windows.Visibility]::Collapsed
$leaderboardView.LastChildFill = $true
$lbTranslate = [System.Windows.Media.TranslateTransform]::new(0, 0)
$leaderboardView.RenderTransform = $lbTranslate
$mainArea.Children.Add($leaderboardView) | Out-Null

$lbHeader = [System.Windows.Controls.DockPanel]::new()
[System.Windows.Controls.DockPanel]::SetDock($lbHeader, 'Top')
$lbHeader.Margin = [System.Windows.Thickness]::new(0, 0, 0, 14)
$leaderboardView.Children.Add($lbHeader) | Out-Null

$lbBackBtn = [System.Windows.Controls.Button]::new()
$lbBackBtn.Content = 'Back to Disks'
$lbBackBtn.Padding = [System.Windows.Thickness]::new(12, 6, 12, 6)
$lbBackBtn.FontSize = 11.5
$lbBackBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$lbBackBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
$lbBackBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBorder)
$lbBackBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$lbBackBtn.BorderThickness = [System.Windows.Thickness]::new(1)
[System.Windows.Controls.DockPanel]::SetDock($lbBackBtn, 'Right')
$lbHeader.Children.Add($lbBackBtn) | Out-Null

$lbTitleStack = [System.Windows.Controls.StackPanel]::new()
$lbTitleRow = [System.Windows.Controls.StackPanel]::new()
$lbTitleRow.Orientation = 'Horizontal'
$lbMainTitle = New-Label 'Leaderboard' 20 $script:Palette.TextPrimary $true
$lbModeBadge = [System.Windows.Controls.Border]::new()
$lbModeBadge.CornerRadius = [System.Windows.CornerRadius]::new(999)
$lbModeBadge.Padding = [System.Windows.Thickness]::new(8, 2, 8, 2)
$lbModeBadge.Margin = [System.Windows.Thickness]::new(10, 0, 0, 0)
$lbModeBadge.VerticalAlignment = 'Center'
$lbModeBadge.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
$lbModeBadgeTxt = New-Label 'Local Only - Not Shared' 10 $script:Palette.PillWarning $true
$lbModeBadge.Child = $lbModeBadgeTxt
$lbTitleRow.Children.Add($lbMainTitle) | Out-Null
$lbTitleRow.Children.Add($lbModeBadge) | Out-Null
$lbSubTitle = New-Label 'Preview your Bandwidth & Storage cards locally. Zero server calls until Phase 2 opt-in launches.' 11.5 $script:Palette.TextSecondary
$lbSubTitle.Margin = [System.Windows.Thickness]::new(0, 2, 0, 0)
$lbTitleStack.Children.Add($lbTitleRow) | Out-Null
$lbTitleStack.Children.Add($lbSubTitle) | Out-Null
$lbHeader.Children.Add($lbTitleStack) | Out-Null

$lbScroll = [System.Windows.Controls.ScrollViewer]::new()
$lbScroll.VerticalScrollBarVisibility = 'Auto'
$lbContent = [System.Windows.Controls.StackPanel]::new()
$lbScroll.Content = $lbContent
$leaderboardView.Children.Add($lbScroll) | Out-Null

$lbHeroCard = [System.Windows.Controls.Border]::new()
$lbHeroCard.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBg)
$lbHeroCard.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.Accent)
$lbHeroCard.BorderThickness = [System.Windows.Thickness]::new(1.5)
$lbHeroCard.CornerRadius = [System.Windows.CornerRadius]::new(10)
$lbHeroCard.Padding = [System.Windows.Thickness]::new(18, 14, 18, 14)
$lbHeroCard.Margin = [System.Windows.Thickness]::new(0, 0, 0, 14)
$lbContent.Children.Add($lbHeroCard) | Out-Null

$lbHeroDock = [System.Windows.Controls.DockPanel]::new()
$lbHeroCard.Child = $lbHeroDock
$lbHeroImg = New-LoopMascotImage -Pose 'thank-you' -Size 62 -DecodeWidth 128
$lbHeroImg.Margin = [System.Windows.Thickness]::new(0, 0, 14, 0)
[System.Windows.Controls.DockPanel]::SetDock($lbHeroImg, 'Left')
$lbHeroDock.Children.Add($lbHeroImg) | Out-Null

$lbHeroRight = [System.Windows.Controls.StackPanel]::new()
$lbHeroRight.VerticalAlignment = 'Center'
[System.Windows.Controls.DockPanel]::SetDock($lbHeroRight, 'Right')
$lbEditNameBtn = [System.Windows.Controls.Button]::new()
$lbEditNameBtn.Content = 'Change Name in Options'
$lbEditNameBtn.Padding = [System.Windows.Thickness]::new(10, 5, 10, 5)
$lbEditNameBtn.FontSize = 11
$lbEditNameBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$lbEditNameBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
$lbEditNameBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBorder)
$lbEditNameBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$lbEditNameBtn.BorderThickness = [System.Windows.Thickness]::new(1)
$lbHeroRight.Children.Add($lbEditNameBtn) | Out-Null
$lbHeroDock.Children.Add($lbHeroRight) | Out-Null

$lbHeroText = [System.Windows.Controls.StackPanel]::new()
$lbHeroText.VerticalAlignment = 'Center'
$lbAliasLabel = New-Label 'Swift Otter' 16 $script:Palette.TextPrimary $true
$lbHeroMeta = New-Label 'Your personal local card -- change alias anytime in Options > Privacy.' 11 $script:Palette.TextSecondary
$lbHeroStats = New-Label 'Bandwidth: 0 B  |  Verified Storage: 0 B  |  Dedup Saved: 0 B' 11.5 $script:Palette.PillConnected $true
$lbHeroStats.Margin = [System.Windows.Thickness]::new(0, 4, 0, 0)
$lbHeroText.Children.Add($lbAliasLabel) | Out-Null
$lbHeroText.Children.Add($lbHeroMeta) | Out-Null
$lbHeroText.Children.Add($lbHeroStats) | Out-Null
$lbHeroDock.Children.Add($lbHeroText) | Out-Null

$lbBoardsGrid = [System.Windows.Controls.Primitives.UniformGrid]::new()
$lbBoardsGrid.Columns = 2
$lbContent.Children.Add($lbBoardsGrid) | Out-Null

$lbBwCard = [System.Windows.Controls.Border]::new()
$lbBwCard.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBg)
$lbBwCard.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBorder)
$lbBwCard.BorderThickness = [System.Windows.Thickness]::new(1)
$lbBwCard.CornerRadius = [System.Windows.CornerRadius]::new(8)
$lbBwCard.Padding = [System.Windows.Thickness]::new(16)
$lbBwCard.Margin = [System.Windows.Thickness]::new(0, 0, 7, 0)
$lbBwStack = [System.Windows.Controls.StackPanel]::new()
$lbBwCard.Child = $lbBwStack
$lbBwTitle = New-Label 'Bandwidth Transferred' 14 $script:Palette.TextPrimary $true
$lbBwValue = New-Label '0 B' 26 $script:Palette.Accent $true
$lbBwValue.Margin = [System.Windows.Thickness]::new(0, 4, 0, 2)
$lbBwSub = New-Label 'Lifetime local Up + Down total' 11 $script:Palette.TextSecondary
$lbBwTier = New-Label 'Next milestone: 100 MB' 11 $script:Palette.PillMounted $true
$lbBwTier.Margin = [System.Windows.Thickness]::new(0, 8, 0, 0)
$lbBwStack.Children.Add($lbBwTitle) | Out-Null
$lbBwStack.Children.Add($lbBwValue) | Out-Null
$lbBwStack.Children.Add($lbBwSub) | Out-Null
$lbBwStack.Children.Add($lbBwTier) | Out-Null
$lbBoardsGrid.Children.Add($lbBwCard) | Out-Null

$lbStCard = [System.Windows.Controls.Border]::new()
$lbStCard.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBg)
$lbStCard.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBorder)
$lbStCard.BorderThickness = [System.Windows.Thickness]::new(1)
$lbStCard.CornerRadius = [System.Windows.CornerRadius]::new(8)
$lbStCard.Padding = [System.Windows.Thickness]::new(16)
$lbStCard.Margin = [System.Windows.Thickness]::new(7, 0, 0, 0)
$lbStStack = [System.Windows.Controls.StackPanel]::new()
$lbStCard.Child = $lbStStack
$lbStTitle = New-Label 'Storage Managed' 14 $script:Palette.TextPrimary $true
$lbStValue = New-Label '0 B' 26 $script:Palette.PillConnected $true
$lbStValue.Margin = [System.Windows.Thickness]::new(0, 4, 0, 2)
$lbStSub = New-Label 'Verified backed-up bytes across your clouds' 11 $script:Palette.TextSecondary
$lbStTier = New-Label 'Next milestone: 1 GB' 11 $script:Palette.PillMounted $true
$lbStTier.Margin = [System.Windows.Thickness]::new(0, 8, 0, 0)
$lbStStack.Children.Add($lbStTitle) | Out-Null
$lbStStack.Children.Add($lbStValue) | Out-Null
$lbStStack.Children.Add($lbStSub) | Out-Null
$lbStStack.Children.Add($lbStTier) | Out-Null
$lbBoardsGrid.Children.Add($lbStCard) | Out-Null

function Get-NextTierLabel {
    param([int64]$Bytes)
    $tiers = @(
        @{ Name = '100 MB'; Bytes = 104857600L },
        @{ Name = '1 GB'; Bytes = 1073741824L },
        @{ Name = '10 GB'; Bytes = 10737418240L },
        @{ Name = '50 GB'; Bytes = 53687091200L },
        @{ Name = '100 GB'; Bytes = 107374182400L },
        @{ Name = '1 TB'; Bytes = 1099511627776L }
    )
    foreach ($t in $tiers) {
        if ($Bytes -lt [int64]$t.Bytes) { return "Next milestone: $($t.Name)" }
    }
    return 'All tiers unlocked!'
}

function Update-LeaderboardView {
    try {
        if (-not (Get-Command Get-UsageWeeklySnapshot -ErrorAction SilentlyContinue)) { return }
        if (Get-Command Get-ProtectedSavedSummary -ErrorAction SilentlyContinue) {
            $sum = Get-ProtectedSavedSummary -Settings $script:Settings
            if ($sum) {
                Update-UsageStorageMetrics -VerifiedBackedUpBytes ([int64]$sum.TotalBackedUpBytes) -DuplicatesSavedBytes ([int64]$sum.DuplicatesSavedBytes) -CacheReclaimedBytes ([int64]$sum.CacheReclaimedBytes)
            }
        }
        $snap = Get-UsageWeeklySnapshot
        $rawName = if ($script:Settings.Contains('LeaderboardDisplayName')) { [string]$script:Settings['LeaderboardDisplayName'] } else { '' }
        $alias = Get-SafeLeaderboardAlias -RequestedName $rawName
        $optedIn = ($script:Settings.Contains('ShareLeaderboardStats') -and [bool]$script:Settings['ShareLeaderboardStats'])

        $lbAliasLabel.Text = $alias
        $lbModeBadgeTxt.Text = if ($optedIn) { 'Opt-In Saved (Phase 1 Local)' } else { 'Local Only - Not Shared' }
        $bwTotal = [Math]::Max([int64]$snap.LifetimeTotalBytes, [int64]$snap.VerifiedBackedUpBytes)
        $stTotal = [int64]$snap.VerifiedBackedUpBytes
        $lbBwValue.Text = Format-UsageBytes -Bytes $bwTotal
        $lbStValue.Text = Format-UsageBytes -Bytes $stTotal
        $lbBwTier.Text = Get-NextTierLabel -Bytes $bwTotal
        $lbStTier.Text = Get-NextTierLabel -Bytes $stTotal
        $lbHeroStats.Text = "Bandwidth: $(Format-UsageBytes -Bytes $bwTotal)  |  Verified Storage: $(Format-UsageBytes -Bytes $stTotal)  |  Dedup Saved: $(Format-UsageBytes -Bytes ([int64]$snap.DuplicatesSavedBytes))"
    } catch { }
}

function Show-LeaderboardView {
    $script:CurrentView = 'Leaderboard'
    $disksView.Visibility = [System.Windows.Visibility]::Collapsed
    $optionsView.Visibility = [System.Windows.Visibility]::Collapsed
    $helpView.Visibility = [System.Windows.Visibility]::Collapsed
    $analyticsView.Visibility = [System.Windows.Visibility]::Collapsed
    $logsView.Visibility = [System.Windows.Visibility]::Collapsed
    $leaderboardView.Visibility = [System.Windows.Visibility]::Visible
    Stop-AnalyticsCollection
    Stop-LogsViewLoad
    $script:AnalyticsStorageLastStarted = [DateTime]::MinValue
    Update-NavActiveState
    Update-LeaderboardView

    try {
        $ease = [System.Windows.Media.Animation.CubicEase]::new()
        $ease.EasingMode = [System.Windows.Media.Animation.EasingMode]::EaseOut
        $fade = [System.Windows.Media.Animation.DoubleAnimation]::new(0.0, 1.0, [TimeSpan]::FromMilliseconds(220))
        $fade.EasingFunction = $ease
        $slide = [System.Windows.Media.Animation.DoubleAnimation]::new(14.0, 0.0, [TimeSpan]::FromMilliseconds(240))
        $slide.EasingFunction = $ease
        $leaderboardView.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $fade)
        $lbTranslate.BeginAnimation([System.Windows.Media.TranslateTransform]::YProperty, $slide)
    } catch { }
}

$lbBackBtn.Add_Click({ Show-DisksView })
$lbEditNameBtn.Add_Click({ Show-OptionsView })

# ------------------------------------------------------------------------------
# WEEKLY GREETING CARD (Once per ISO week on app open, lightweight WPF entrance)
# ------------------------------------------------------------------------------
$weeklyGreetingOverlay = [System.Windows.Controls.Border]::new()
$weeklyGreetingOverlay.Visibility = [System.Windows.Visibility]::Collapsed
$weeklyGreetingOverlay.HorizontalAlignment = 'Right'
$weeklyGreetingOverlay.VerticalAlignment = 'Bottom'
$weeklyGreetingOverlay.Width = 370
$weeklyGreetingOverlay.Margin = [System.Windows.Thickness]::new(0, 0, 20, 20)
$weeklyGreetingOverlay.CornerRadius = [System.Windows.CornerRadius]::new(12)
$weeklyGreetingOverlay.BorderThickness = [System.Windows.Thickness]::new(1.5)
$weeklyGreetingOverlay.Padding = [System.Windows.Thickness]::new(16, 14, 16, 14)
$weeklyGreetingOverlay.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBg)
$weeklyGreetingOverlay.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.Accent)
[System.Windows.Controls.Panel]::SetZIndex($weeklyGreetingOverlay, 80)
$wgTranslate = [System.Windows.Media.TranslateTransform]::new(0, 0)
$weeklyGreetingOverlay.RenderTransform = $wgTranslate
$mainArea.Children.Add($weeklyGreetingOverlay) | Out-Null

$wgStack = [System.Windows.Controls.StackPanel]::new()
$weeklyGreetingOverlay.Child = $wgStack

$wgTopDock = [System.Windows.Controls.DockPanel]::new()
$wgImg = New-LoopMascotImage -Pose 'monthly-recap' -Size 52 -DecodeWidth 104
$wgImg.Margin = [System.Windows.Thickness]::new(0, 0, 10, 0)
[System.Windows.Controls.DockPanel]::SetDock($wgImg, 'Left')
$wgTopDock.Children.Add($wgImg) | Out-Null

$wgCloseBtn = [System.Windows.Controls.Button]::new()
$wgCloseBtn.Content = 'X'
$wgCloseBtn.Width = 24
$wgCloseBtn.Height = 24
$wgCloseBtn.FontSize = 10.5
$wgCloseBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$wgCloseBtn.Background = [System.Windows.Media.Brushes]::Transparent
$wgCloseBtn.BorderThickness = [System.Windows.Thickness]::new(0)
$wgCloseBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextMuted)
$wgCloseBtn.VerticalAlignment = 'Top'
[System.Windows.Controls.DockPanel]::SetDock($wgCloseBtn, 'Right')
$wgTopDock.Children.Add($wgCloseBtn) | Out-Null

$wgHeadStack = [System.Windows.Controls.StackPanel]::new()
$wgTitle = New-Label 'Your Weekly Cloud Summary' 14 $script:Palette.TextPrimary $true
$wgSubtitle = New-Label '100% local -- zero data leaves your PC.' 10.5 $script:Palette.TextSecondary
$wgHeadStack.Children.Add($wgTitle) | Out-Null
$wgHeadStack.Children.Add($wgSubtitle) | Out-Null
$wgTopDock.Children.Add($wgHeadStack) | Out-Null
$wgStack.Children.Add($wgTopDock) | Out-Null

$wgBody = New-Label 'Storage verified: 0 B  |  Weekly transfer: 0 B' 11.5 $script:Palette.TextPrimary $true
$wgBody.TextWrapping = 'Wrap'
$wgBody.Margin = [System.Windows.Thickness]::new(0, 10, 0, 8)
$wgStack.Children.Add($wgBody) | Out-Null

$wgActions = [System.Windows.Controls.StackPanel]::new()
$wgActions.Orientation = 'Horizontal'
$wgLbBtn = [System.Windows.Controls.Button]::new()
$wgLbBtn.Content = 'Open Leaderboard'
$wgLbBtn.Padding = [System.Windows.Thickness]::new(10, 5, 10, 5)
$wgLbBtn.Margin = [System.Windows.Thickness]::new(0, 0, 8, 0)
$wgLbBtn.FontSize = 11
$wgLbBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$wgLbBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.Accent)
$wgLbBtn.Foreground = [System.Windows.Media.Brushes]::White
$wgLbBtn.BorderThickness = [System.Windows.Thickness]::new(0)
$wgAnBtn = [System.Windows.Controls.Button]::new()
$wgAnBtn.Content = 'Analytics'
$wgAnBtn.Padding = [System.Windows.Thickness]::new(10, 5, 10, 5)
$wgAnBtn.FontSize = 11
$wgAnBtn.Cursor = [System.Windows.Input.Cursors]::Hand
$wgAnBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
$wgAnBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBorder)
$wgAnBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextPrimary)
$wgAnBtn.BorderThickness = [System.Windows.Thickness]::new(1)
$wgActions.Children.Add($wgLbBtn) | Out-Null
$wgActions.Children.Add($wgAnBtn) | Out-Null
$wgStack.Children.Add($wgActions) | Out-Null

function Hide-WeeklyGreetingCard {
    $weeklyGreetingOverlay.Visibility = [System.Windows.Visibility]::Collapsed
}
function Maybe-ShowWeeklyGreetingCard {
    try {
        if (-not (Get-Command Test-ShouldShowWeeklyGreeting -ErrorAction SilentlyContinue)) { return }
        $enabled = if ($script:Settings.Contains('ShowWeeklyGreetingCard')) { [bool]$script:Settings['ShowWeeklyGreetingCard'] } else { $true }
        if (-not (Test-ShouldShowWeeklyGreeting -Enabled $enabled)) { return }
        if (Get-Command Get-ProtectedSavedSummary -ErrorAction SilentlyContinue) {
            $sum = Get-ProtectedSavedSummary -Settings $script:Settings
            if ($sum) {
                Update-UsageStorageMetrics -VerifiedBackedUpBytes ([int64]$sum.TotalBackedUpBytes) -DuplicatesSavedBytes ([int64]$sum.DuplicatesSavedBytes) -CacheReclaimedBytes ([int64]$sum.CacheReclaimedBytes)
            }
        }
        $snap = Get-UsageWeeklySnapshot
        $wgTitle.Text = "Weekly Recap ($($snap.WeekKey))"
        $stTxt = Format-UsageBytes -Bytes ([int64]$snap.VerifiedBackedUpBytes)
        $bwTxt = Format-UsageBytes -Bytes ([int64]$snap.WeekTotalBytes)
        $ddTxt = Format-UsageBytes -Bytes ([int64]$snap.DuplicatesSavedBytes)
        $wgBody.Text = "Verified storage: $stTxt  |  Transferred (7d): $bwTxt  |  Dedup saved: $ddTxt"
        $weeklyGreetingOverlay.Visibility = [System.Windows.Visibility]::Visible
        Mark-WeeklyGreetingShown
        [void](Save-UsageLedger -Force)

        $ease = [System.Windows.Media.Animation.CubicEase]::new()
        $ease.EasingMode = [System.Windows.Media.Animation.EasingMode]::EaseOut
        $fade = [System.Windows.Media.DoubleAnimation]::new(0.0, 1.0, [TimeSpan]::FromMilliseconds(260))
        $fade.EasingFunction = $ease
        $slide = [System.Windows.Media.DoubleAnimation]::new(22.0, 0.0, [TimeSpan]::FromMilliseconds(280))
        $slide.EasingFunction = $ease
        $weeklyGreetingOverlay.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $fade)
        $wgTranslate.BeginAnimation([System.Windows.Media.TranslateTransform]::YProperty, $slide)
    } catch { }
}
$wgCloseBtn.Add_Click({ Hide-WeeklyGreetingCard })
$wgLbBtn.Add_Click({ Hide-WeeklyGreetingCard; Show-LeaderboardView })
$wgAnBtn.Add_Click({ Hide-WeeklyGreetingCard; Show-AnalyticsView })

# ==============================================================================
# SAFE SYSTEM DIAGNOSTICS MODAL
# ==============================================================================
function Show-ReportProblemModal([System.Windows.Window]$Owner = $null) {
    $p = Get-MainThemePalette $script:Settings.Theme
    $bc = [System.Windows.Media.BrushConverter]::new()
    $win = [System.Windows.Window]::new()
    $win.Title = 'NS Cloud Drive - Report a Problem'
    $win.Width = 560
    $win.Height = 560
    $win.MinWidth = 460
    $win.MinHeight = 460
    $win.WindowStartupLocation = 'CenterOwner'
    if ($Owner) { $win.Owner = $Owner }
    $win.Background = $bc.ConvertFromString($p.WindowBg)
    $win.FontFamily = 'Segoe UI'

    $dock = [System.Windows.Controls.DockPanel]::new()
    $dock.Margin = [System.Windows.Thickness]::new(20)
    $win.Content = $dock

    $bBar = [System.Windows.Controls.StackPanel]::new()
    $bBar.Orientation = 'Horizontal'
    $bBar.HorizontalAlignment = 'Right'
    $bBar.Margin = [System.Windows.Thickness]::new(0, 14, 0, 0)
    [System.Windows.Controls.DockPanel]::SetDock($bBar, 'Bottom')
    $dock.Children.Add($bBar) | Out-Null

    $cancelBtn = [System.Windows.Controls.Button]::new()
    $cancelBtn.Content = 'Cancel'
    $cancelBtn.Padding = [System.Windows.Thickness]::new(16, 6, 16, 6)
    $cancelBtn.Margin = [System.Windows.Thickness]::new(0, 0, 8, 0)
    $cancelBtn.Background = $bc.ConvertFromString($p.ButtonBg)
    $cancelBtn.BorderBrush = $bc.ConvertFromString($p.ButtonBorder)
    $cancelBtn.Foreground = $bc.ConvertFromString($p.TextPrimary)
    $cancelBtn.Cursor = [System.Windows.Input.Cursors]::Hand
    $cancelBtn.Add_Click({ $win.Close() })

    $openBtn = [System.Windows.Controls.Button]::new()
    $openBtn.Content = 'Open Pre-Filled GitHub Issue'
    $openBtn.Padding = [System.Windows.Thickness]::new(16, 6, 16, 6)
    $openBtn.Background = $bc.ConvertFromString('#2563EB')
    $openBtn.BorderBrush = $bc.ConvertFromString('#2563EB')
    $openBtn.Foreground = $bc.ConvertFromString('#FFFFFF')
    $openBtn.FontWeight = 'SemiBold'
    $openBtn.Cursor = [System.Windows.Input.Cursors]::Hand

    $bBar.Children.Add($cancelBtn) | Out-Null
    $bBar.Children.Add($openBtn) | Out-Null

    $formScroll = [System.Windows.Controls.ScrollViewer]::new()
    $formScroll.VerticalScrollBarVisibility = 'Auto'
    $formScroll.HorizontalScrollBarVisibility = 'Disabled'
    $dock.Children.Add($formScroll) | Out-Null

    $form = [System.Windows.Controls.StackPanel]::new()
    $formScroll.Content = $form

    $hdr = New-Label 'Report a Problem' 18 $p.TextPrimary $true
    $sub = New-Label 'Opens a pre-filled GitHub issue. Tokens, cookies, emails, IPs, and private paths are stripped automatically.' 11 $p.TextSecondary
    $sub.Margin = [System.Windows.Thickness]::new(0, 2, 0, 12)
    $form.Children.Add($hdr) | Out-Null
    $form.Children.Add($sub) | Out-Null

    $catLbl = New-Label 'Component / Area' 11 $p.TextSecondary $true
    $form.Children.Add($catLbl) | Out-Null
    $catCombo = [System.Windows.Controls.ComboBox]::new()
    $catCombo.Margin = [System.Windows.Thickness]::new(0, 4, 0, 10)
    $catCombo.Padding = [System.Windows.Thickness]::new(6, 4, 6, 4)
    foreach ($cat in (Get-BugReportCategories)) {
        $null = $catCombo.Items.Add($cat)
    }
    $catCombo.SelectedIndex = 0
    $form.Children.Add($catCombo) | Out-Null

    $sumLbl = New-Label 'What happened?' 11 $p.TextSecondary $true
    $form.Children.Add($sumLbl) | Out-Null
    $sumBox = [System.Windows.Controls.TextBox]::new()
    $sumBox.Margin = [System.Windows.Thickness]::new(0, 4, 0, 10)
    $sumBox.Height = 96
    $sumBox.TextWrapping = 'Wrap'
    $sumBox.AcceptsReturn = $true
    $sumBox.VerticalScrollBarVisibility = 'Auto'
    $sumBox.Padding = [System.Windows.Thickness]::new(8)
    $sumBox.Background = $bc.ConvertFromString($p.CardBg)
    $sumBox.BorderBrush = $bc.ConvertFromString($p.CardBorder)
    $sumBox.Foreground = $bc.ConvertFromString($p.TextPrimary)
    $form.Children.Add($sumBox) | Out-Null

    $stepsLbl = New-Label 'Steps to reproduce (optional)' 11 $p.TextSecondary $true
    $form.Children.Add($stepsLbl) | Out-Null
    $stepsBox = [System.Windows.Controls.TextBox]::new()
    $stepsBox.Margin = [System.Windows.Thickness]::new(0, 4, 0, 10)
    $stepsBox.Height = 80
    $stepsBox.TextWrapping = 'Wrap'
    $stepsBox.AcceptsReturn = $true
    $stepsBox.VerticalScrollBarVisibility = 'Auto'
    $stepsBox.Padding = [System.Windows.Thickness]::new(8)
    $stepsBox.Background = $bc.ConvertFromString($p.CardBg)
    $stepsBox.BorderBrush = $bc.ConvertFromString($p.CardBorder)
    $stepsBox.Foreground = $bc.ConvertFromString($p.TextPrimary)
    $form.Children.Add($stepsBox) | Out-Null

    $diagChk = [System.Windows.Controls.CheckBox]::new()
    $diagChk.Content = 'Include redacted diagnostics (version, OS, theme, WinFsp/rclone status, drive counts)'
    $diagChk.IsChecked = $true
    $diagChk.Foreground = $bc.ConvertFromString($p.TextPrimary)
    $diagChk.FontSize = 11.5
    $diagChk.Margin = [System.Windows.Thickness]::new(0, 4, 0, 0)
    $form.Children.Add($diagChk) | Out-Null

    $errLbl = New-Label '' 11 '#F87171' $true
    $errLbl.Margin = [System.Windows.Thickness]::new(0, 8, 0, 0)
    $form.Children.Add($errLbl) | Out-Null

    $openBtn.Add_Click({
        $summaryVal = [string]$sumBox.Text
        if ([string]::IsNullOrWhiteSpace($summaryVal)) {
            $errLbl.Text = 'Please describe what happened before opening GitHub.'
            return
        }
        $ver = try { Get-NSCloudDriveCurrentVersion } catch { '2.2.12' }
        $plat = if ([System.Environment]::OSVersion.Platform -eq [System.PlatformID]::Unix) { 'Linux Desktop' } else { 'Windows Desktop' }
        $winfspOk = $false
        try { $winfspOk = [bool](Test-WinFspInstalled) } catch { }
        $rcloneOk = $false
        try {
            $rp = Find-RcloneBinary
            $rcloneOk = ($null -ne $rp -and $rp -ne '' -and (Test-Path -LiteralPath $rp -PathType Leaf))
        } catch { }
        $compOn = if ($script:Settings.Contains('CompanionEnabled')) { [bool]$script:Settings.CompanionEnabled } else { $true }
        $acctList = @()
        try {
            if (Get-Command 'Get-CachedCloudAccounts' -ErrorAction SilentlyContinue) {
                $acctList = @(Get-CachedCloudAccounts)
            } elseif (Get-Command 'Get-CloudAccounts' -ErrorAction SilentlyContinue) {
                $acctList = @(Get-CloudAccounts)
            }
        } catch { }
        $mountedCount = 0
        foreach ($acct in $acctList) {
            if ($null -eq $acct) { continue }
            $dl = ''
            if ($acct -is [System.Collections.IDictionary] -and $acct.Contains('DriveLetter')) {
                $dl = [string]$acct['DriveLetter']
            } elseif ($null -ne $acct.PSObject.Properties['DriveLetter']) {
                $dl = [string]$acct.DriveLetter
            }
            $dl = $dl.Trim().TrimEnd('\', ':')
            if (-not [string]::IsNullOrWhiteSpace($dl) -and (Test-Path -LiteralPath "${dl}:\")) {
                $mountedCount++
            }
        }
        $wsMb = [int][Math]::Round(([System.Diagnostics.Process]::GetCurrentProcess().WorkingSet64 / 1MB), 0)

        $diagText = ''
        if ($diagChk.IsChecked -eq $true) {
            $diagText = Format-DesktopDiagnosticSnapshot `
                -AppVersion $ver `
                -Theme ([string](Resolve-AppTheme $script:Settings.Theme)) `
                -WinFspInstalled $winfspOk `
                -RcloneFound $rcloneOk `
                -CompanionEnabled $compOn `
                -MountedDriveCount $mountedCount `
                -ConfiguredAccountCount $acctList.Count `
                -WorkingSetMb $wsMb
        }

        $catStr = if ($null -ne $catCombo.SelectedItem) { [string]$catCombo.SelectedItem } else { 'Other' }
        $url = New-GitHubBugReportUrl `
            -Platform $plat `
            -AppVersion $ver `
            -Category $catStr `
            -Summary $summaryVal `
            -Steps ([string]$stepsBox.Text) `
            -Diagnostics $diagText `
            -IncludeDiagnostics ($diagChk.IsChecked -eq $true)

        try {
            Start-Process -FilePath $url | Out-Null
            $win.Close()
        } catch {
            $errLbl.Text = 'Could not launch browser. Visit github.com/naborajs/CloudDrive/issues to submit manually.'
        }
    })

    $null = $win.ShowDialog()
}

function Show-SystemDiagnosticsModal([System.Windows.Window]$Owner = $null) {
    $p = Get-MainThemePalette $script:Settings.Theme
    $diagWin = [System.Windows.Window]::new()
    $diagWin.Title = 'NS Cloud Drive - System Diagnostics'
    $diagWin.Width = 600
    $diagWin.Height = 520
    $diagWin.MinWidth = 520
    $diagWin.MinHeight = 440
    $diagWin.WindowStartupLocation = 'CenterOwner'
    if ($Owner) { $diagWin.Owner = $Owner }
    $diagWin.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.WindowBg)
    $diagWin.FontFamily = 'Segoe UI'

    $dDock = [System.Windows.Controls.DockPanel]::new()
    $dDock.Margin = [System.Windows.Thickness]::new(20)
    $diagWin.Content = $dDock

    # Bottom button bar
    $bBar = [System.Windows.Controls.StackPanel]::new()
    $bBar.Orientation = 'Horizontal'
    $bBar.HorizontalAlignment = 'Right'
    $bBar.Margin = [System.Windows.Thickness]::new(0, 16, 0, 0)
    [System.Windows.Controls.DockPanel]::SetDock($bBar, 'Bottom')
    $dDock.Children.Add($bBar) | Out-Null

    $closeBtn = [System.Windows.Controls.Button]::new()
    $closeBtn.Content = 'Close'
    $closeBtn.Padding = [System.Windows.Thickness]::new(18, 6, 18, 6)
    $closeBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBg)
    $closeBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBorder)
    $closeBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary)
    $closeBtn.Cursor = [System.Windows.Input.Cursors]::Hand
    $closeBtn.Add_Click({ $diagWin.Close() })

    $trimBtn = [System.Windows.Controls.Button]::new()
    $trimBtn.Content = 'Trim Working Set'
    $trimBtn.Padding = [System.Windows.Thickness]::new(14, 6, 14, 6)
    $trimBtn.Margin = [System.Windows.Thickness]::new(0, 0, 10, 0)
    $trimBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBg)
    $trimBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBorder)
    $trimBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary)
    $trimBtn.Cursor = [System.Windows.Input.Cursors]::Hand

    $bBar.Children.Add($trimBtn) | Out-Null
    $bBar.Children.Add($closeBtn) | Out-Null

    # Top Title
    $topStack = [System.Windows.Controls.StackPanel]::new()
    [System.Windows.Controls.DockPanel]::SetDock($topStack, 'Top')
    $topStack.Margin = [System.Windows.Thickness]::new(0, 0, 0, 14)
    $dDock.Children.Add($topStack) | Out-Null

    $t1 = New-Label 'System Diagnostics & Health' 18 $p.TextPrimary $true
    $t2 = New-Label 'Safe process, driver, and mounting metrics. Secrets and tokens are strictly excluded.' 11 $p.TextSecondary
    $topStack.Children.Add($t1) | Out-Null
    $topStack.Children.Add($t2) | Out-Null

    # Center Scroll content
    $dScroll = [System.Windows.Controls.ScrollViewer]::new()
    $dScroll.VerticalScrollBarVisibility = 'Auto'
    $dDock.Children.Add($dScroll) | Out-Null

    $dContent = [System.Windows.Controls.StackPanel]::new()
    $dScroll.Content = $dContent

    function Add-DiagMetric([string]$Category, [hashtable]$Metrics) {
        $card = [System.Windows.Controls.Border]::new()
        $card.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.CardBg)
        $card.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.CardBorder)
        $card.BorderThickness = [System.Windows.Thickness]::new(1)
        $card.CornerRadius = [System.Windows.CornerRadius]::new(6)
        $card.Padding = [System.Windows.Thickness]::new(12, 10, 12, 10)
        $card.Margin = [System.Windows.Thickness]::new(0, 0, 0, 10)

        $st = [System.Windows.Controls.StackPanel]::new()
        $card.Child = $st

        $hdr = New-Label $Category 13 $p.TextPrimary $true
        $hdr.Margin = [System.Windows.Thickness]::new(0, 0, 0, 6)
        $st.Children.Add($hdr) | Out-Null

        foreach ($k in $Metrics.Keys) {
            $row = [System.Windows.Controls.DockPanel]::new()
            $row.Margin = [System.Windows.Thickness]::new(0, 2, 0, 2)
            $kLbl = New-Label $k 11 $p.TextSecondary
            [System.Windows.Controls.DockPanel]::SetDock($kLbl, 'Left')
            $valStr = [string]$Metrics[$k]
            $vColor = if ($valStr -like '*[FAIL]*') { '#F87171' }
                      elseif ($valStr -like '*[WARN]*') { '#FBBF24' }
                      elseif ($valStr -like '*[OK]*') { '#4ADE80' }
                      elseif ($valStr -like '*[INFO]*') { '#60A5FA' }
                      else { $p.TextPrimary }
            $vLbl = New-Label $valStr 11 $vColor $true
            $vLbl.HorizontalAlignment = 'Right'
            $row.Children.Add($kLbl) | Out-Null
            $row.Children.Add($vLbl) | Out-Null
            $st.Children.Add($row) | Out-Null
        }
        $dContent.Children.Add($card) | Out-Null
    }

    $populateData = {
        $dContent.Children.Clear()
        $proc = [System.Diagnostics.Process]::GetCurrentProcess()
        $wsMb = [Math]::Round($proc.WorkingSet64 / 1MB, 2)
        $pmMb = [Math]::Round($proc.PrivateMemorySize64 / 1MB, 2)
        $threads = $proc.Threads.Count

        $cpuDisplay = '0.0%'
        try {
            $t0 = $proc.TotalProcessorTime
            $w0 = [DateTime]::UtcNow
            Start-Sleep -Milliseconds 60
            $proc.Refresh()
            $t1 = $proc.TotalProcessorTime
            $w1 = [DateTime]::UtcNow
            $procMs = ($t1 - $t0).TotalMilliseconds
            $wallMs = ($w1 - $w0).TotalMilliseconds * [Environment]::ProcessorCount
            if ($wallMs -gt 0) {
                $pct = [Math]::Round(($procMs / $wallMs) * 100, 1)
                $cpuDisplay = "$pct%"
            }
        } catch { }

        Add-DiagMetric 'Application Process Health' ([ordered]@{
            'Process ID (PID)' = "[OK] $PID ($($proc.ProcessName))"
            'Working Set RAM' = "$wsMb MB"
            'Private Memory' = "$pmMb MB"
            'Estimated CPU' = $cpuDisplay
            'Active Threads' = $threads
            'Theme Active' = (Resolve-AppTheme $script:Settings.Theme)
        })

        $engineMetrics = [ordered]@{}
        $rcloneProcs = @(Get-Process -Name 'rclone' -ErrorAction SilentlyContinue)
        $cpxProcs = @(Get-Process -Name 'cpx' -ErrorAction SilentlyContinue)
        $bridgeProcs = @(Get-Process -Name 'NSCloudDrive.TeraBoxBridge' -ErrorAction SilentlyContinue)
        $allBridgeProcs = @($cpxProcs) + @($bridgeProcs)
        if ($rcloneProcs.Count -eq 0 -and $allBridgeProcs.Count -eq 0) {
            $engineMetrics['Background Engines'] = '[INFO] No rclone or TeraBox bridge processes currently active'
        } else {
            foreach ($rp in $rcloneProcs) {
                $rpWs = [Math]::Round($rp.WorkingSet64 / 1MB, 1)
                $engineMetrics["rclone Engine (PID $($rp.Id))"] = "[OK] Running ($rpWs MB RAM)"
            }
            foreach ($cp in $allBridgeProcs) {
                $cpWs = [Math]::Round($cp.WorkingSet64 / 1MB, 1)
                $engineMetrics["TeraBox Bridge (PID $($cp.Id))"] = "[OK] Running ($cpWs MB RAM)"
            }
        }
        Add-DiagMetric 'Engine & Subsystem Processes' $engineMetrics

        $winfspStatus = if (Test-WinFspInstalled) { '[OK] Installed & Operational' } else { '[FAIL] Not Detected' }
        $rclonePath = Find-RcloneBinary
        $rcloneStatus = if ($rclonePath -and (Test-Path -LiteralPath $rclonePath -PathType Leaf)) { "[OK] $rclonePath" } else { '[WARN] Not Found' }

        Add-DiagMetric 'Filesystem Subsystem' ([ordered]@{
            'WinFsp Driver' = $winfspStatus
            'rclone Binary' = $rcloneStatus
            'Cache Target' = $script:CacheDirectory
            'Cache Max Quota' = "$($script:Settings.CacheMaxGigabytes) GB"
        })

        try {
            $cacheStats = Get-CacheStatisticsSnapshot
            if ($cacheStats) {
                $cacheMb = [Math]::Round($cacheStats.TotalSizeBytes / 1MB, 1)
                $lockedMb = [Math]::Round($cacheStats.InUseBytes / 1MB, 1)
                $freeGb = [Math]::Round($cacheStats.DriveFreeBytes / 1GB, 1)
                $osNotice = if ($cacheStats.IsSystemDrive) { '[WARN] Cache on Windows OS Drive' } else { '[OK] Cache on Dedicated Volume' }
                Add-DiagMetric 'Cache & Storage Health' ([ordered]@{
                    'Cache Volume' = "$($cacheStats.DriveLetter): ($freeGb GB Free Space)"
                    'Cache Volume Placement' = $osNotice
                    'Total Cached Data' = "$cacheMb MB ($($cacheStats.TotalFileCount) files)"
                    'In-Use Locked Files' = "$lockedMb MB ($($cacheStats.InUseCount) files protected)"
                })
            } else {
                Add-DiagMetric 'Cache & Storage Health' ([ordered]@{
                    'Cache Usage' = '[INFO] A background scan is running; reopen diagnostics to refresh this section.'
                })
            }
        } catch { }

        $gdStatus = Get-VirtualDriveStatus -ProviderId 'gdrive'
        $tbStatus = Get-VirtualDriveStatus -ProviderId 'terabox'
        $mountInfo = [ordered]@{}

        $accounts = @(Get-CloudAccounts)
        if ($accounts -and $accounts.Count -gt 0) {
            foreach ($acc in $accounts) {
                $st = Get-VirtualDriveStatus -AccountId $acc.Id -ProviderId $acc.ProviderId
                $providerName = switch ([string]$acc.ProviderId) {
                    'gdrive' { 'Google Drive' }
                    'terabox' { 'TeraBox' }
                    'vps' { 'VPS Remote' }
                    'proton' { 'Proton Drive' }
                    'mega' { 'MEGA' }
                    's3' { 'S3 Storage' }
                    default { [string]$acc.ProviderId }
                }
                $accKey = "$providerName - $($acc.DisplayName)"
                if ($st -and $st.IsMounted) {
                    $mountInfo[$accKey] = "[OK] Mounted on $($st.DriveLetter):"
                } elseif ($acc.LastError) {
                    $mountInfo[$accKey] = "[FAIL] Error: $($acc.LastError)"
                } else {
                    $mountInfo[$accKey] = '[INFO] Disconnected'
                }
            }
        } else {
            $mountInfo['Cloud Accounts'] = '[INFO] No configured accounts'
        }
        foreach ($providerStatus in @($gdStatus, $tbStatus)) {
            if ($providerStatus.IsMounted) {
                $ownsDrive = @($accounts | Where-Object {
                    ([string]$_.DriveLetter).TrimEnd(':').TrimEnd('') -eq ([string]$providerStatus.DriveLetter).TrimEnd(':').TrimEnd('')
                }).Count -gt 0
                if (-not $ownsDrive) {
                    $mountInfo["Unregistered mount ($($providerStatus.DriveLetter):)"] = '[WARN] Recovery required'
                }
            }
        }
        if ($script:StartupAutoMountError) {
            $mountInfo['Startup Restore Alert'] = "[WARN] $script:StartupAutoMountError"
        }
        Add-DiagMetric 'Mounted Drive Allocations' $mountInfo
    }

    $trimBtn.Add_Click({
        $proc = [System.Diagnostics.Process]::GetCurrentProcess()
        $beforeMb = [Math]::Round($proc.WorkingSet64 / 1MB, 2)
        Invoke-MemoryTrim
        $proc.Refresh()
        $afterMb = [Math]::Round($proc.WorkingSet64 / 1MB, 2)
        $reclaimedMb = [Math]::Round([Math]::Max(0, $beforeMb - $afterMb), 2)
        & $populateData
        [System.Windows.MessageBox]::Show(
            "Working set trimmed from $beforeMb MB to $afterMb MB ($reclaimedMb MB reclaimed).`n`n" +
            "Note: Memory trimming requests Windows to release unreferenced working pages to the standby list. " +
            "If active operations require this data later, Windows will page it back into RAM automatically.",
            'Working Set Memory Trimmed',
            [System.Windows.MessageBoxButton]::OK,
            [System.Windows.MessageBoxImage]::Information
        ) | Out-Null
    })

    & $populateData
    [void](Enable-ModalGlassBackdrop $diagWin)
    $diagWin.ShowDialog() | Out-Null
}

function Show-CacheInspectorModal([System.Windows.Window]$Owner = $null) {
    $p = Get-MainThemePalette $script:Settings.Theme
    $inspWin = [System.Windows.Window]::new()
    $inspWin.Title = 'NS Cloud Drive - Cache Inspector'
    $inspWin.Width = 920
    $inspWin.Height = 640
    $inspWin.MinWidth = 780
    $inspWin.MinHeight = 480
    $inspWin.WindowStartupLocation = 'CenterOwner'
    if ($Owner) { $inspWin.Owner = $Owner }
    $inspWin.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.WindowBg)
    $inspWin.FontFamily = 'Segoe UI'

    $dock = [System.Windows.Controls.DockPanel]::new()
    $dock.Margin = [System.Windows.Thickness]::new(20)
    $inspWin.Content = $dock

    # Bottom bar (Dock=Bottom)
    $bottomGrid = [System.Windows.Controls.Grid]::new()
    $colL = [System.Windows.Controls.ColumnDefinition]::new()
    $colL.Width = [System.Windows.GridLength]::new(1, [System.Windows.GridUnitType]::Star)
    $colR = [System.Windows.Controls.ColumnDefinition]::new()
    $colR.Width = [System.Windows.GridLength]::Auto
    $bottomGrid.ColumnDefinitions.Add($colL) | Out-Null
    $bottomGrid.ColumnDefinitions.Add($colR) | Out-Null
    $bottomGrid.Margin = [System.Windows.Thickness]::new(0, 14, 0, 0)
    [System.Windows.Controls.DockPanel]::SetDock($bottomGrid, 'Bottom')
    $dock.Children.Add($bottomGrid) | Out-Null

    $statusLabel = New-Label "Cache Directory: $($script:CacheDirectory)" 11 $p.TextSecondary
    $statusLabel.VerticalAlignment = 'Center'
    $statusLabel.Margin = [System.Windows.Thickness]::new(0, 0, 12, 0)
    [System.Windows.Controls.Grid]::SetColumn($statusLabel, 0)
    $bottomGrid.Children.Add($statusLabel) | Out-Null

    $btnStack = [System.Windows.Controls.StackPanel]::new()
    $btnStack.Orientation = 'Horizontal'
    [System.Windows.Controls.Grid]::SetColumn($btnStack, 1)
    $bottomGrid.Children.Add($btnStack) | Out-Null

    $cleanAllBtn = [System.Windows.Controls.Button]::new()
    $cleanAllBtn.Content = 'Clean Synced Files'
    $cleanAllBtn.Padding = [System.Windows.Thickness]::new(12, 6, 12, 6)
    $cleanAllBtn.Margin = [System.Windows.Thickness]::new(0, 0, 8, 0)
    $cleanAllBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBg)
    $cleanAllBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBorder)
    $cleanAllBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary)
    $cleanAllBtn.Cursor = [System.Windows.Input.Cursors]::Hand
    $btnStack.Children.Add($cleanAllBtn) | Out-Null

    $openFolderBtn = [System.Windows.Controls.Button]::new()
    $openFolderBtn.Content = 'Open Folder'
    $openFolderBtn.Padding = [System.Windows.Thickness]::new(12, 6, 12, 6)
    $openFolderBtn.Margin = [System.Windows.Thickness]::new(0, 0, 8, 0)
    $openFolderBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBg)
    $openFolderBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBorder)
    $openFolderBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary)
    $openFolderBtn.Cursor = [System.Windows.Input.Cursors]::Hand
    $btnStack.Children.Add($openFolderBtn) | Out-Null

    $refreshBtn = [System.Windows.Controls.Button]::new()
    $refreshBtn.Content = 'Refresh'
    $refreshBtn.Padding = [System.Windows.Thickness]::new(12, 6, 12, 6)
    $refreshBtn.Margin = [System.Windows.Thickness]::new(0, 0, 8, 0)
    $refreshBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBg)
    $refreshBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBorder)
    $refreshBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary)
    $refreshBtn.Cursor = [System.Windows.Input.Cursors]::Hand
    $btnStack.Children.Add($refreshBtn) | Out-Null

    $closeBtn = [System.Windows.Controls.Button]::new()
    $closeBtn.Content = 'Close'
    $closeBtn.Padding = [System.Windows.Thickness]::new(16, 6, 16, 6)
    $closeBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBg)
    $closeBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBorder)
    $closeBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary)
    $closeBtn.Cursor = [System.Windows.Input.Cursors]::Hand
    $btnStack.Children.Add($closeBtn) | Out-Null

    # Top Header + Stats + Filter (Dock=Top)
    $topStack = [System.Windows.Controls.StackPanel]::new()
    $topStack.Margin = [System.Windows.Thickness]::new(0, 0, 0, 12)
    [System.Windows.Controls.DockPanel]::SetDock($topStack, 'Top')
    $dock.Children.Add($topStack) | Out-Null

    $title = New-Label 'Local Cache Inspector' 18 $p.TextPrimary $true
    $subtitle = New-Label ("Detailed breakdown of files cached on local disk ($($script:CacheDirectory)). " + [string][char]0x2022 + " Staged files are protected; safely evict synced files to reclaim disk space.") 11 $p.TextSecondary
    $subtitle.Margin = [System.Windows.Thickness]::new(0, 2, 0, 12)
    $topStack.Children.Add($title) | Out-Null
    $topStack.Children.Add($subtitle) | Out-Null

    # 4 Stat Cards in a Grid
    $statGrid = [System.Windows.Controls.Grid]::new()
    for ($i = 0; $i -lt 4; $i++) {
        $cd = [System.Windows.Controls.ColumnDefinition]::new()
        $cd.Width = [System.Windows.GridLength]::new(1, [System.Windows.GridUnitType]::Star)
        $statGrid.ColumnDefinitions.Add($cd) | Out-Null
    }
    $statGrid.Margin = [System.Windows.Thickness]::new(0, 0, 0, 12)
    $topStack.Children.Add($statGrid) | Out-Null

    $card1Border = [System.Windows.Controls.Border]::new()
    $card1Border.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.CardBg)
    $card1Border.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.CardBorder)
    $card1Border.BorderThickness = [System.Windows.Thickness]::new(1)
    $card1Border.CornerRadius = [System.Windows.CornerRadius]::new(6)
    $card1Border.Padding = [System.Windows.Thickness]::new(10, 8, 10, 8)
    $card1Border.Margin = [System.Windows.Thickness]::new(0, 0, 4, 0)
    [System.Windows.Controls.Grid]::SetColumn($card1Border, 0)
    $card1Sp = [System.Windows.Controls.StackPanel]::new()
    $card1Title = New-Label 'TOTAL CACHE' 10 $p.TextSecondary $false
    $card1Val = New-Label '0 B' 15 $p.TextPrimary $true
    $card1Sub = New-Label "Quota: $($script:Settings.CacheMaxGigabytes) GB" 10 $p.TextSecondary $false
    $card1Sp.Children.Add($card1Title) | Out-Null
    $card1Sp.Children.Add($card1Val) | Out-Null
    $card1Sp.Children.Add($card1Sub) | Out-Null
    $card1Border.Child = $card1Sp
    $statGrid.Children.Add($card1Border) | Out-Null

    $card2Border = [System.Windows.Controls.Border]::new()
    $card2Border.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.CardBg)
    $card2Border.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.CardBorder)
    $card2Border.BorderThickness = [System.Windows.Thickness]::new(1)
    $card2Border.CornerRadius = [System.Windows.CornerRadius]::new(6)
    $card2Border.Padding = [System.Windows.Thickness]::new(10, 8, 10, 8)
    $card2Border.Margin = [System.Windows.Thickness]::new(4, 0, 4, 0)
    [System.Windows.Controls.Grid]::SetColumn($card2Border, 1)
    $card2Sp = [System.Windows.Controls.StackPanel]::new()
    $card2Title = New-Label 'CACHED FILES' 10 $p.TextSecondary $false
    $card2Val = New-Label '0 files' 15 $p.TextPrimary $true
    $card2Sub = New-Label 'Across all accounts' 10 $p.TextSecondary $false
    $card2Sp.Children.Add($card2Title) | Out-Null
    $card2Sp.Children.Add($card2Val) | Out-Null
    $card2Sp.Children.Add($card2Sub) | Out-Null
    $card2Border.Child = $card2Sp
    $statGrid.Children.Add($card2Border) | Out-Null

    $card3Border = [System.Windows.Controls.Border]::new()
    $card3Border.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.CardBg)
    $card3Border.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#D97706')
    $card3Border.BorderThickness = [System.Windows.Thickness]::new(1)
    $card3Border.CornerRadius = [System.Windows.CornerRadius]::new(6)
    $card3Border.Padding = [System.Windows.Thickness]::new(10, 8, 10, 8)
    $card3Border.Margin = [System.Windows.Thickness]::new(4, 0, 4, 0)
    [System.Windows.Controls.Grid]::SetColumn($card3Border, 2)
    $card3Sp = [System.Windows.Controls.StackPanel]::new()
    $card3Title = New-Label 'STAGED / IN-USE' 10 '#F59E0B' $false
    $card3Val = New-Label '0 B' 15 $p.TextPrimary $true
    $card3Sub = New-Label '0 files active' 10 $p.TextSecondary $false
    $card3Sp.Children.Add($card3Title) | Out-Null
    $card3Sp.Children.Add($card3Val) | Out-Null
    $card3Sp.Children.Add($card3Sub) | Out-Null
    $card3Border.Child = $card3Sp
    $statGrid.Children.Add($card3Border) | Out-Null

    $card4Border = [System.Windows.Controls.Border]::new()
    $card4Border.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.CardBg)
    $card4Border.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#059669')
    $card4Border.BorderThickness = [System.Windows.Thickness]::new(1)
    $card4Border.CornerRadius = [System.Windows.CornerRadius]::new(6)
    $card4Border.Padding = [System.Windows.Thickness]::new(10, 8, 10, 8)
    $card4Border.Margin = [System.Windows.Thickness]::new(4, 0, 0, 0)
    [System.Windows.Controls.Grid]::SetColumn($card4Border, 3)
    $card4Sp = [System.Windows.Controls.StackPanel]::new()
    $card4Title = New-Label 'SYNCED / EVICTABLE' 10 '#10B981' $false
    $card4Val = New-Label '0 B' 15 $p.TextPrimary $true
    $card4Sub = New-Label 'Safe to evict' 10 $p.TextSecondary $false
    $card4Sp.Children.Add($card4Title) | Out-Null
    $card4Sp.Children.Add($card4Val) | Out-Null
    $card4Sp.Children.Add($card4Sub) | Out-Null
    $card4Border.Child = $card4Sp
    $statGrid.Children.Add($card4Border) | Out-Null

    # Filter Box
    $filterDock = [System.Windows.Controls.DockPanel]::new()
    $filterDock.Margin = [System.Windows.Thickness]::new(0, 0, 0, 8)
    $filterLabel = New-Label 'Filter:' 11 $p.TextSecondary $false
    $filterLabel.VerticalAlignment = 'Center'
    $filterLabel.Margin = [System.Windows.Thickness]::new(0, 0, 8, 0)
    [System.Windows.Controls.DockPanel]::SetDock($filterLabel, 'Left')
    $filterDock.Children.Add($filterLabel) | Out-Null

    $filterBox = [System.Windows.Controls.TextBox]::new()
    $filterBox.Padding = [System.Windows.Thickness]::new(8, 4, 8, 4)
    $filterBox.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBg)
    $filterBox.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBorder)
    $filterBox.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary)
    $filterBox.FontSize = 12
    $filterDock.Children.Add($filterBox) | Out-Null
    $topStack.Children.Add($filterDock) | Out-Null

    # Center Scroll content with file rows
    $scroll = [System.Windows.Controls.ScrollViewer]::new()
    $scroll.VerticalScrollBarVisibility = 'Auto'
    $scroll.HorizontalScrollBarVisibility = 'Disabled'
    $scroll.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.CardBg)
    $scroll.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.CardBorder)
    $scroll.BorderThickness = [System.Windows.Thickness]::new(1)
    $scroll.Padding = [System.Windows.Thickness]::new(8)
    $dock.Children.Add($scroll) | Out-Null

    $fileStack = [System.Windows.Controls.StackPanel]::new()
    $scroll.Content = $fileStack

    # Internal state
    $script:CacheInspectorFileList = @()
    $maxVisibleCacheRows = 250

    $renderRows = {
        param([string]$FilterText = '')
        $fileStack.Children.Clear()

        $sourceFiles = @($script:CacheInspectorFileList)
        $filtered = if ([string]::IsNullOrWhiteSpace($FilterText)) {
            $sourceFiles
        } else {
            $ft = $FilterText.Trim().ToLowerInvariant()
            @($sourceFiles | Where-Object {
                $_.FileName.ToLowerInvariant().Contains($ft) -or
                $_.Account.ToLowerInvariant().Contains($ft) -or
                $_.RelativePath.ToLowerInvariant().Contains($ft)
            })
        }

        if ($filtered.Count -eq 0) {
            $emptyBorder = [System.Windows.Controls.Border]::new()
            $emptyBorder.Padding = [System.Windows.Thickness]::new(20)
            $emptyMsg = if ($sourceFiles.Count -eq 0) {
                "Local cache is currently empty. No staged or cached files found in $($script:CacheDirectory)."
            } else {
                "No cache items match the filter `"$FilterText`"."
            }
            $emptyLabel = New-Label $emptyMsg 12 $p.TextSecondary $false
            $emptyLabel.HorizontalAlignment = 'Center'
            $emptyBorder.Child = $emptyLabel
            $fileStack.Children.Add($emptyBorder) | Out-Null
            return
        }

        $visibleFiles = @($filtered | Select-Object -First $maxVisibleCacheRows)
        if ($filtered.Count -gt $visibleFiles.Count) {
            $limitLabel = New-Label "Showing the first $($visibleFiles.Count) of $($filtered.Count) matches. Filter by file name, account, or path to narrow the list." 10 $p.TextSecondary $false
            $limitLabel.Margin = [System.Windows.Thickness]::new(4, 2, 4, 10)
            $fileStack.Children.Add($limitLabel) | Out-Null
        }

        foreach ($item in $visibleFiles) {
            $rowBorder = [System.Windows.Controls.Border]::new()
            $rowBorder.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.WindowBg)
            $rowBorder.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBorder)
            $rowBorder.BorderThickness = [System.Windows.Thickness]::new(1)
            $rowBorder.CornerRadius = [System.Windows.CornerRadius]::new(5)
            $rowBorder.Padding = [System.Windows.Thickness]::new(10, 8, 10, 8)
            $rowBorder.Margin = [System.Windows.Thickness]::new(0, 0, 0, 6)

            $rowGrid = [System.Windows.Controls.Grid]::new()
            $c0 = [System.Windows.Controls.ColumnDefinition]::new(); $c0.Width = [System.Windows.GridLength]::new(1, [System.Windows.GridUnitType]::Star)
            $c1 = [System.Windows.Controls.ColumnDefinition]::new(); $c1.Width = [System.Windows.GridLength]::Auto
            $c2 = [System.Windows.Controls.ColumnDefinition]::new(); $c2.Width = [System.Windows.GridLength]::Auto
            $c3 = [System.Windows.Controls.ColumnDefinition]::new(); $c3.Width = [System.Windows.GridLength]::Auto
            $c4 = [System.Windows.Controls.ColumnDefinition]::new(); $c4.Width = [System.Windows.GridLength]::Auto
            $rowGrid.ColumnDefinitions.Add($c0) | Out-Null
            $rowGrid.ColumnDefinitions.Add($c1) | Out-Null
            $rowGrid.ColumnDefinitions.Add($c2) | Out-Null
            $rowGrid.ColumnDefinitions.Add($c3) | Out-Null
            $rowGrid.ColumnDefinitions.Add($c4) | Out-Null

            # Col 0: File Info
            $fInfoSp = [System.Windows.Controls.StackPanel]::new()
            $fInfoSp.VerticalAlignment = 'Center'
            $fNameLabel = New-Label $item.FileName 12 $p.TextPrimary $true
            $fNameLabel.TextTrimming = [System.Windows.TextTrimming]::CharacterEllipsis
            $fRelLabel = New-Label $item.RelativePath 10 $p.TextSecondary $false
            $fRelLabel.TextTrimming = [System.Windows.TextTrimming]::CharacterEllipsis
            $fInfoSp.Children.Add($fNameLabel) | Out-Null
            $fInfoSp.Children.Add($fRelLabel) | Out-Null
            [System.Windows.Controls.Grid]::SetColumn($fInfoSp, 0)
            $rowGrid.Children.Add($fInfoSp) | Out-Null

            # Col 1: Account Badge
            $accBadge = [System.Windows.Controls.Border]::new()
            $accBadge.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBg)
            $accBadge.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBorder)
            $accBadge.BorderThickness = [System.Windows.Thickness]::new(1)
            $accBadge.CornerRadius = [System.Windows.CornerRadius]::new(4)
            $accBadge.Padding = [System.Windows.Thickness]::new(6, 2, 6, 2)
            $accBadge.Margin = [System.Windows.Thickness]::new(8, 0, 8, 0)
            $accBadge.VerticalAlignment = 'Center'
            $accText = New-Label $item.Account 10 $p.TextSecondary $false
            $accBadge.Child = $accText
            [System.Windows.Controls.Grid]::SetColumn($accBadge, 1)
            $rowGrid.Children.Add($accBadge) | Out-Null

            # Col 2: Size
            $sizeLabel = New-Label $item.SizeFormatted 11 $p.TextPrimary $true
            $sizeLabel.Margin = [System.Windows.Thickness]::new(4, 0, 8, 0)
            $sizeLabel.VerticalAlignment = 'Center'
            [System.Windows.Controls.Grid]::SetColumn($sizeLabel, 2)
            $rowGrid.Children.Add($sizeLabel) | Out-Null

            # Col 3: Status Badge
            $statusBadge = [System.Windows.Controls.Border]::new()
            $statusBadge.CornerRadius = [System.Windows.CornerRadius]::new(4)
            $statusBadge.Padding = [System.Windows.Thickness]::new(6, 2, 6, 2)
            $statusBadge.Margin = [System.Windows.Thickness]::new(0, 0, 8, 0)
            $statusBadge.VerticalAlignment = 'Center'
            if ($item.IsInUse) {
                $statusBadge.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#78350F')
                $statusBadge.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#D97706')
                $statusBadge.BorderThickness = [System.Windows.Thickness]::new(1)
                $sbText = New-Label 'Uploading / Staged' 10 '#FDE68A' $true
            } else {
                $statusBadge.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#064E3B')
                $statusBadge.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#059669')
                $statusBadge.BorderThickness = [System.Windows.Thickness]::new(1)
                $sbText = New-Label 'Synced' 10 '#A7F3D0' $true
            }
            $statusBadge.Child = $sbText
            [System.Windows.Controls.Grid]::SetColumn($statusBadge, 3)
            $rowGrid.Children.Add($statusBadge) | Out-Null

            # Col 4: Action Buttons
            $actSp = [System.Windows.Controls.StackPanel]::new()
            $actSp.Orientation = 'Horizontal'
            $actSp.VerticalAlignment = 'Center'

            $openBtn = [System.Windows.Controls.Button]::new()
            $openBtn.Content = 'Open'
            $openBtn.Padding = [System.Windows.Thickness]::new(8, 3, 8, 3)
            $openBtn.Margin = [System.Windows.Thickness]::new(0, 0, 6, 0)
            $openBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBg)
            $openBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBorder)
            $openBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary)
            $openBtn.FontSize = 11
            $openBtn.Cursor = [System.Windows.Input.Cursors]::Hand
            $targetPath = $item.FullPath
            $openBtn.Add_Click({
                try {
                    Start-Process 'explorer.exe' -ArgumentList "/select,`"$targetPath`""
                } catch { }
            })
            $actSp.Children.Add($openBtn) | Out-Null

            $evictBtn = [System.Windows.Controls.Button]::new()
            $evictBtn.Content = 'Evict'
            $evictBtn.Padding = [System.Windows.Thickness]::new(8, 3, 8, 3)
            $evictBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBg)
            $evictBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBorder)
            $evictBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary)
            $evictBtn.FontSize = 11
            $evictBtn.Cursor = [System.Windows.Input.Cursors]::Hand
            $evictFile = $item.FullPath
            $evictName = $item.FileName
            $evictSize = $item.SizeFormatted
            $isEvictable = $item.IsEvictable
            $isVfsEntry = [bool](Get-SafeProperty $item 'IsVfsEntry' $false)
            $evictStatus = [string](Get-SafeProperty $item 'Status' 'Cache state unknown')

            if (-not $isEvictable) {
                $evictBtn.IsEnabled = $false
                $evictBtn.Opacity = 0.5
                $evictBtn.ToolTip = "This file is protected: $evictStatus. Only idle local cache or clean, remotely confirmed VFS entries can be evicted."
            } else {
                $evictBtn.Add_Click({
                    $cloudStatusMessage = if ($isVfsEntry) {
                        'The provider metadata confirms the cloud copy is clean. Only this idle local cache file and its matching metadata will be removed.'
                    } else {
                        'Only this local cache file will be removed. Its original source remains where it was stored.'
                    }
                    $confirm = [System.Windows.MessageBox]::Show(
                        "Evict `"$evictName`" ($evictSize) from local cache?`n`n" +
                        "$([char]0x2022) The file will be removed from your local SSD to free up space.`n" +
                        "$([char]0x2022) $cloudStatusMessage`n" +
                        "$([char]0x2022) Next time you open a cloud-backed file, it may need to download again.",
                        'Confirm Cache Eviction',
                        [System.Windows.MessageBoxButton]::YesNo,
                        [System.Windows.MessageBoxImage]::Question
                    )
                    if ($confirm -eq [System.Windows.MessageBoxResult]::Yes) {
                        if ($cacheInspectorScanState.EvictionWorker -or $cacheInspectorScanState.ClearWorker) {
                            $statusLabel.Text = 'Another cache operation is already running.'
                            return
                        }
                        $evictBtn.IsEnabled = $false
                        $cacheInspectorScanState.EvictionButton = $evictBtn
                        $cacheInspectorScanState.LastCleanupSummary = ''
                        $statusLabel.Text = 'Removing the selected cache file in the background...'
                        try {
                            $cacheInspectorScanState.EvictionWorker = Start-CacheUiOperation `
                                -SourceRoot $PSScriptRoot -CacheDirectory ([string]$script:CacheDirectory) `
                                -Action Evict -FilePath ([string]$evictFile)
                        } catch {
                            $cacheInspectorScanState.EvictionWorker = $null
                            $cacheInspectorScanState.EvictionButton = $null
                            $evictBtn.IsEnabled = $true
                            $statusLabel.Text = 'The background cache removal could not be started.'
                        }
                    }
                })
            }
            $actSp.Children.Add($evictBtn) | Out-Null

            [System.Windows.Controls.Grid]::SetColumn($actSp, 4)
            $rowGrid.Children.Add($actSp) | Out-Null

            $rowBorder.Child = $rowGrid
            $fileStack.Children.Add($rowBorder) | Out-Null
        }
    }

    $cacheInspectorScanState = @{
        Worker = $null
        Timer = $null
        Closed = $false
        EvictionWorker = $null
        EvictionButton = $null
        ClearWorker = $null
        ClearButton = $null
        RefreshPending = $false
        LastCleanupSummary = ''
    }
    $applyCacheInspectorData = {
        param([object[]]$files)
        try {
            $totalBytes = 0L
            $inUseBytes = 0L
            $inUseCount = 0
            $evictableBytes = 0L
            $evictableCount = 0

            foreach ($f in $files) {
                $totalBytes += [int64]$f.SizeBytes
                if ($f.IsInUse) {
                    $inUseBytes += [int64]$f.SizeBytes
                    $inUseCount++
                } else {
                    $evictableBytes += [int64]$f.SizeBytes
                    $evictableCount++
                }
            }

            $card1Val.Text = Format-LocalByteSize $totalBytes
            $card2Val.Text = "$($files.Count) files"
            $card3Val.Text = Format-LocalByteSize $inUseBytes
            $card3Sub.Text = "$inUseCount files uploading"
            $card4Val.Text = Format-LocalByteSize $evictableBytes
            $card4Sub.Text = "$evictableCount safe to clean"

            $freeGb = 0.0
            $driveLetter = ''
            try {
                $root = [System.IO.Path]::GetPathRoot($script:CacheDirectory)
                if ($root) {
                    $driveLetter = $root.Substring(0, 1).ToUpperInvariant()
                    $dInfo = [System.IO.DriveInfo]::new($driveLetter)
                    if ($dInfo.IsReady) {
                        $freeGb = [Math]::Round(($dInfo.AvailableFreeSpace / 1GB), 1)
                    }
                }
            } catch { }

            $driveInfoText = if ($driveLetter) { " " + [string][char]0x2022 + " Drive ${driveLetter}: Free Space: $freeGb GB" } else { "" }
            $targetSummary = "Target: $($script:CacheDirectory)$driveInfoText"
            $statusLabel.Text = if ($cacheInspectorScanState.LastCleanupSummary) {
                "$($cacheInspectorScanState.LastCleanupSummary) | $targetSummary"
            } else {
                $targetSummary
            }

            & $renderRows $filterBox.Text
        } catch {
            $statusLabel.Text = 'The cache scan completed, but its results could not be displayed.'
        }
    }.GetNewClosure()

    $loadData = {
        if ($cacheInspectorScanState.Worker -or $cacheInspectorScanState.Closed) { return }
        if (-not (Get-Command Start-NSBackgroundOperation -ErrorAction SilentlyContinue)) {
            $statusLabel.Text = 'Background cache scanning is unavailable; no scan was started.'
            return
        }
        $refreshBtn.IsEnabled = $false
        $statusLabel.Text = 'Scanning cache in the background...'
        try {
            $cacheInspectorScanState.Worker = Start-NSBackgroundOperation `
                -ArgumentList @($PSScriptRoot, [string]$script:CacheDirectory) `
                -ScriptBlock {
                    param([string]$sourceRoot, [string]$cacheDirectory)
                    $ErrorActionPreference = 'Stop'
                    try {
                        . (Join-Path $sourceRoot 'services\VirtualDriveManager.ps1')
                        . (Join-Path $sourceRoot 'services\CacheManager.ps1')
                        $files = @(Get-DetailedCacheFileList -CacheDirectory $cacheDirectory)
                        return [pscustomobject]@{ Success = $true; Files = @($files); Error = '' }
                    } catch {
                        return [pscustomobject]@{ Success = $false; Files = @(); Error = 'The cache scan could not be completed safely.' }
                    }
                }
        } catch {
            $refreshBtn.IsEnabled = $true
            $statusLabel.Text = 'The background cache scan could not be started.'
        }
    }.GetNewClosure()

    $cacheInspectorScanTimer = [System.Windows.Threading.DispatcherTimer]::new()
    $cacheInspectorScanTimer.Interval = [TimeSpan]::FromMilliseconds(250)
    $cacheInspectorScanTimer.Add_Tick({
        if ($cacheInspectorScanState.Worker -and
            (Test-NSBackgroundOperationCompleted $cacheInspectorScanState.Worker)) {
        $worker = $cacheInspectorScanState.Worker
        $cacheInspectorScanState.Worker = $null
        try {
            $completed = Complete-NSBackgroundOperation $worker
            if ($completed.HadErrors -or $completed.Output.Count -eq 0) {
                $statusLabel.Text = 'The cache scan could not be completed. Refresh to try again.'
            } else {
                $scanResult = $completed.Output[-1]
                if ([bool](Get-SafeProperty $scanResult 'Success' $false)) {
                    $files = @(Get-SafeProperty $scanResult 'Files' @())
                    $script:CacheInspectorFileList = $files
                    & $applyCacheInspectorData $files
                } else {
                    $statusLabel.Text = [string](Get-SafeProperty $scanResult 'Error' 'The cache scan could not be completed. Refresh to try again.')
                }
            }
        } catch {
            $statusLabel.Text = 'The cache scan could not be applied. Refresh to try again.'
        } finally {
            if (-not $cacheInspectorScanState.Closed) { $refreshBtn.IsEnabled = $true }
        }
        }

        if ($cacheInspectorScanState.EvictionWorker -and
            (Test-NSBackgroundOperationCompleted $cacheInspectorScanState.EvictionWorker)) {
            $worker = $cacheInspectorScanState.EvictionWorker
            $cacheInspectorScanState.EvictionWorker = $null
            if (-not $cacheInspectorScanState.Closed -and $cacheInspectorScanState.EvictionButton) {
                $cacheInspectorScanState.EvictionButton.IsEnabled = $true
            }
            $cacheInspectorScanState.EvictionButton = $null
            $result = Complete-CacheUiOperation -Worker $worker
            if (-not $cacheInspectorScanState.Closed) {
                if ([bool](Get-SafeProperty $result 'Success' $false)) {
                    $statusLabel.Text = 'The selected cache file was safely removed.'
                    $cacheInspectorScanState.RefreshPending = $true
                    Update-CacheUsageDisplay -Refresh
                } else {
                    $statusLabel.Text = 'The selected cache file was preserved because it could not be removed safely.'
                }
            }
        }

        if ($cacheInspectorScanState.ClearWorker -and
            (Test-NSBackgroundOperationCompleted $cacheInspectorScanState.ClearWorker)) {
            $worker = $cacheInspectorScanState.ClearWorker
            $cacheInspectorScanState.ClearWorker = $null
            if (-not $cacheInspectorScanState.Closed -and $cacheInspectorScanState.ClearButton) {
                $cacheInspectorScanState.ClearButton.IsEnabled = $true
            }
            $cacheInspectorScanState.ClearButton = $null
            $result = Complete-CacheUiOperation -Worker $worker
            if (-not $cacheInspectorScanState.Closed) {
                if ([bool](Get-SafeProperty $result 'Success' $false)) {
                    $cleanupSummary = Format-CacheCleanupSummary -Result $result
                    $cacheInspectorScanState.LastCleanupSummary = $cleanupSummary
                    $statusLabel.Text = $cleanupSummary
                    $cacheInspectorScanState.RefreshPending = $true
                    Update-CacheUsageDisplay -Refresh
                } else {
                    $cacheInspectorScanState.LastCleanupSummary = ''
                    $statusLabel.Text = 'Cache cleanup could not finish safely. Refresh to inspect the current cache.'
                }
            }
        }

        if ($cacheInspectorScanState.RefreshPending -and -not $cacheInspectorScanState.Closed -and
            -not $cacheInspectorScanState.Worker -and -not $cacheInspectorScanState.EvictionWorker -and
            -not $cacheInspectorScanState.ClearWorker) {
            $cacheInspectorScanState.RefreshPending = $false
            & $loadData
        }
        if ($cacheInspectorScanState.Closed -and -not $cacheInspectorScanState.EvictionWorker -and
            -not $cacheInspectorScanState.ClearWorker) { $cacheInspectorScanState.Timer.Stop() }
    }.GetNewClosure())
    $cacheInspectorScanState.Timer = $cacheInspectorScanTimer
    $inspWin.Add_Closed({
        $cacheInspectorScanState.Closed = $true
        if ($cacheInspectorScanState.Timer -and -not $cacheInspectorScanState.EvictionWorker -and
            -not $cacheInspectorScanState.ClearWorker) { $cacheInspectorScanState.Timer.Stop() }
        if ($cacheInspectorScanState.Worker) {
            if (Test-NSBackgroundOperationCompleted $cacheInspectorScanState.Worker) {
                try { Complete-NSBackgroundOperation $cacheInspectorScanState.Worker | Out-Null } catch { }
            } else {
                try { Stop-NSBackgroundOperation $cacheInspectorScanState.Worker } catch { }
            }
            $cacheInspectorScanState.Worker = $null
        }
        # Mutating cache workers finish their verified operations; the timer disposes
        # their runspaces without updating controls after this window has closed.
    }.GetNewClosure())

    $filterBox.Add_TextChanged({
        & $renderRows $filterBox.Text
    })

    $refreshBtn.Add_Click({
        $cacheInspectorScanState.LastCleanupSummary = ''
        & $loadData
    })

    $openFolderBtn.Add_Click({
        try {
            if (-not (Test-Path -LiteralPath $script:CacheDirectory)) {
                New-Item -ItemType Directory -Path $script:CacheDirectory -Force | Out-Null
            }
            Start-ExplorerWindow $script:CacheDirectory
        } catch { }
    })

    $cleanAllBtn.Add_Click({
        $confirm = [System.Windows.MessageBox]::Show(
            "Clean all synced files from local cache?`n`n" +
            "$([char]0x2022) Files actively uploading to the cloud will be safely preserved.`n" +
            "$([char]0x2022) All cloud files remain intact remotely.`n`n" +
            "Directory:`n$($script:CacheDirectory)",
            'Clean Synced Cache',
            [System.Windows.MessageBoxButton]::YesNo,
            [System.Windows.MessageBoxImage]::Question
        )
        if ($confirm -eq [System.Windows.MessageBoxResult]::Yes) {
            if ($cacheInspectorScanState.EvictionWorker -or $cacheInspectorScanState.ClearWorker) {
                $statusLabel.Text = 'Another cache operation is already running.'
                return
            }
            $cleanAllBtn.IsEnabled = $false
            $cacheInspectorScanState.ClearButton = $cleanAllBtn
            $cacheInspectorScanState.LastCleanupSummary = ''
            $statusLabel.Text = 'Cleaning eligible cache files in the background...'
            try {
                $cacheInspectorScanState.ClearWorker = Start-CacheUiOperation `
                    -SourceRoot $PSScriptRoot -CacheDirectory ([string]$script:CacheDirectory) -Action Clean
            } catch {
                $cacheInspectorScanState.ClearWorker = $null
                $cacheInspectorScanState.ClearButton = $null
                $cleanAllBtn.IsEnabled = $true
                $statusLabel.Text = 'The background cache cleanup could not be started.'
            }
        }
    }.GetNewClosure())

    $closeBtn.Add_Click({
        $inspWin.Close()
    })

    $cacheInspectorScanTimer.Start()
    & $loadData
    [void](Enable-ModalGlassBackdrop $inspWin)
    $inspWin.ShowDialog() | Out-Null
}

function Show-TransferCenterModal([System.Windows.Window]$Owner = $null) {
    $p = Get-MainThemePalette $script:Settings.Theme
    $tcWin = [System.Windows.Window]::new()
    $tcWin.Title = 'NS Cloud Drive - Transfer Center & History'
    $tcWin.Width = 880
    $tcWin.Height = 580
    $tcWin.MinWidth = 720
    $tcWin.MinHeight = 440
    $tcWin.WindowStartupLocation = 'CenterOwner'
    if ($Owner) { $tcWin.Owner = $Owner }
    $tcWin.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.WindowBg)
    $tcWin.FontFamily = 'Segoe UI'

    $dock = [System.Windows.Controls.DockPanel]::new()
    $dock.Margin = [System.Windows.Thickness]::new(20)
    $tcWin.Content = $dock

    # Bottom bar (Dock=Bottom)
    $bottomGrid = [System.Windows.Controls.Grid]::new()
    $colL = [System.Windows.Controls.ColumnDefinition]::new(); $colL.Width = [System.Windows.GridLength]::new(1, [System.Windows.GridUnitType]::Star)
    $colR = [System.Windows.Controls.ColumnDefinition]::new(); $colR.Width = [System.Windows.GridLength]::Auto
    $bottomGrid.ColumnDefinitions.Add($colL) | Out-Null
    $bottomGrid.ColumnDefinitions.Add($colR) | Out-Null
    $bottomGrid.Margin = [System.Windows.Thickness]::new(0, 14, 0, 0)
    [System.Windows.Controls.DockPanel]::SetDock($bottomGrid, 'Bottom')
    $dock.Children.Add($bottomGrid) | Out-Null

    $statusSummaryLabel = New-Label 'Loading transfer history...' 11 $p.TextSecondary
    $statusSummaryLabel.VerticalAlignment = 'Center'
    [System.Windows.Controls.Grid]::SetColumn($statusSummaryLabel, 0)
    $bottomGrid.Children.Add($statusSummaryLabel) | Out-Null

    $bottomBtnStack = [System.Windows.Controls.StackPanel]::new()
    $bottomBtnStack.Orientation = 'Horizontal'
    [System.Windows.Controls.Grid]::SetColumn($bottomBtnStack, 1)
    $bottomGrid.Children.Add($bottomBtnStack) | Out-Null

    $clearCompletedBtn = [System.Windows.Controls.Button]::new()
    $clearCompletedBtn.Content = 'Clear Completed'
    $clearCompletedBtn.Padding = [System.Windows.Thickness]::new(12, 6, 12, 6)
    $clearCompletedBtn.Margin = [System.Windows.Thickness]::new(0, 0, 8, 0)
    $clearCompletedBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBg)
    $clearCompletedBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBorder)
    $clearCompletedBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary)
    $clearCompletedBtn.Cursor = [System.Windows.Input.Cursors]::Hand
    $bottomBtnStack.Children.Add($clearCompletedBtn) | Out-Null

    $refreshBtn = [System.Windows.Controls.Button]::new()
    $refreshBtn.Content = 'Refresh'
    $refreshBtn.Padding = [System.Windows.Thickness]::new(12, 6, 12, 6)
    $refreshBtn.Margin = [System.Windows.Thickness]::new(0, 0, 8, 0)
    $refreshBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBg)
    $refreshBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBorder)
    $refreshBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary)
    $refreshBtn.Cursor = [System.Windows.Input.Cursors]::Hand
    $bottomBtnStack.Children.Add($refreshBtn) | Out-Null

    $closeBtn = [System.Windows.Controls.Button]::new()
    $closeBtn.Content = 'Close'
    $closeBtn.Padding = [System.Windows.Thickness]::new(16, 6, 16, 6)
    $closeBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBg)
    $closeBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBorder)
    $closeBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary)
    $closeBtn.Cursor = [System.Windows.Input.Cursors]::Hand
    $bottomBtnStack.Children.Add($closeBtn) | Out-Null

    # Top Header & Filter Controls (Dock=Top)
    $topStack = [System.Windows.Controls.StackPanel]::new()
    $topStack.Margin = [System.Windows.Thickness]::new(0, 0, 0, 12)
    [System.Windows.Controls.DockPanel]::SetDock($topStack, 'Top')
    $dock.Children.Add($topStack) | Out-Null

    $title = New-Label 'Transfer Center & History' 18 $p.TextPrimary $true
    $subtitle = New-Label ('Track live transfers, inspect durable queue states, and review recent upload history.' + ' ' + [char]0x2022 + ' ' + 'Failed transfers can be retried immediately.') 11 $p.TextSecondary
    $subtitle.Margin = [System.Windows.Thickness]::new(0, 2, 0, 12)
    $topStack.Children.Add($title) | Out-Null
    $topStack.Children.Add($subtitle) | Out-Null

    # Filter toolbar: [All], [Active], [Completed], [Failed] and Filter Search
    $filterDock = [System.Windows.Controls.DockPanel]::new()
    $filterDock.Margin = [System.Windows.Thickness]::new(0, 0, 0, 8)
    $topStack.Children.Add($filterDock) | Out-Null

    $filterButtonsPanel = [System.Windows.Controls.StackPanel]::new()
    $filterButtonsPanel.Orientation = 'Horizontal'
    [System.Windows.Controls.DockPanel]::SetDock($filterButtonsPanel, 'Left')
    $filterDock.Children.Add($filterButtonsPanel) | Out-Null

    $script:CurrentTransferModalFilter = 'All'

    $btnAll = [System.Windows.Controls.Button]::new()
    $btnAll.Content = 'All'
    $btnAll.Padding = [System.Windows.Thickness]::new(14, 5, 14, 5)
    $btnAll.Margin = [System.Windows.Thickness]::new(0, 0, 6, 0)
    $btnAll.Cursor = [System.Windows.Input.Cursors]::Hand

    $btnActive = [System.Windows.Controls.Button]::new()
    $btnActive.Content = 'Active'
    $btnActive.Padding = [System.Windows.Thickness]::new(14, 5, 14, 5)
    $btnActive.Margin = [System.Windows.Thickness]::new(0, 0, 6, 0)
    $btnActive.Cursor = [System.Windows.Input.Cursors]::Hand

    $btnCompleted = [System.Windows.Controls.Button]::new()
    $btnCompleted.Content = 'Completed'
    $btnCompleted.Padding = [System.Windows.Thickness]::new(14, 5, 14, 5)
    $btnCompleted.Margin = [System.Windows.Thickness]::new(0, 0, 6, 0)
    $btnCompleted.Cursor = [System.Windows.Input.Cursors]::Hand

    $btnFailed = [System.Windows.Controls.Button]::new()
    $btnFailed.Content = 'Failed'
    $btnFailed.Padding = [System.Windows.Thickness]::new(14, 5, 14, 5)
    $btnFailed.Margin = [System.Windows.Thickness]::new(0, 0, 6, 0)
    $btnFailed.Cursor = [System.Windows.Input.Cursors]::Hand

    $filterButtonsPanel.Children.Add($btnAll) | Out-Null
    $filterButtonsPanel.Children.Add($btnActive) | Out-Null
    $filterButtonsPanel.Children.Add($btnCompleted) | Out-Null
    $filterButtonsPanel.Children.Add($btnFailed) | Out-Null

    # Search filter text box on the right
    $searchBox = [System.Windows.Controls.TextBox]::new()
    $searchBox.Padding = [System.Windows.Thickness]::new(8, 4, 8, 4)
    $searchBox.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBg)
    $searchBox.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBorder)
    $searchBox.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary)
    $searchBox.FontSize = 12
    $searchBox.HorizontalAlignment = 'Stretch'
    $filterDock.Children.Add($searchBox) | Out-Null

    $applyFilterStyle = {
        foreach ($b in @(
            @{ Btn = $btnAll; Key = 'All' },
            @{ Btn = $btnActive; Key = 'Active' },
            @{ Btn = $btnCompleted; Key = 'Completed' },
            @{ Btn = $btnFailed; Key = 'Failed' }
        )) {
            if ($b.Key -eq $script:CurrentTransferModalFilter) {
                $b.Btn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.Accent)
                $b.Btn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.Accent)
                $b.Btn.Foreground = [System.Windows.Media.Brushes]::White
                $b.Btn.FontWeight = [System.Windows.FontWeights]::SemiBold
            } else {
                $b.Btn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBg)
                $b.Btn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBorder)
                $b.Btn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextSecondary)
                $b.Btn.FontWeight = [System.Windows.FontWeights]::Normal
            }
        }
    }
    & $applyFilterStyle

    # Scrollable list of cards
    $scroll = [System.Windows.Controls.ScrollViewer]::new()
    $scroll.VerticalScrollBarVisibility = 'Auto'
    $scroll.HorizontalScrollBarVisibility = 'Disabled'
    $scroll.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.CardBg)
    $scroll.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.CardBorder)
    $scroll.BorderThickness = [System.Windows.Thickness]::new(1)
    $scroll.Padding = [System.Windows.Thickness]::new(8)
    $dock.Children.Add($scroll) | Out-Null

    $cardStack = [System.Windows.Controls.StackPanel]::new()
    $scroll.Content = $cardStack

    $script:TransferModalRawItems = @()

    $renderCards = {
        param([string]$FilterText = '')
        $cardStack.Children.Clear()

        $sourceItems = @($script:TransferModalRawItems)
        $ft = if ($FilterText) { $FilterText.Trim().ToLowerInvariant() } else { '' }

        $filtered = @($sourceItems | Where-Object {
            $item = $_
            $st = [string](Get-SafeItemProperty $item 'Status' '')
            $reconStatus = [string](Get-SafeItemProperty $item 'ReconciliationStatus' '')
            $matchesMode = switch ($script:CurrentTransferModalFilter) {
                'All' { $true }
                'Active' { $st -in @('Queued', 'Uploading', 'Staging', 'Waiting for network/provider', 'Awaiting remote confirmation', 'Verifying remote file', 'Upload pending remote confirmation') -or $reconStatus -eq 'Required' -or $st -match '^Needs attention' }
                'Completed' { $st -in @('Completed and remotely confirmed', 'Completed') }
                'Failed' { $st -in @('Failed', 'Cancelled') -or $reconStatus -eq 'Required' -or $st -match '^Needs attention' }
                default { $true }
            }
            if (-not $matchesMode) { return $false }

            if ($ft) {
                $fName = [string](Get-SafeItemProperty $item 'FileName' '')
                $pName = [string](Get-SafeItemProperty $item 'ProviderName' '')
                $bName = [string](Get-SafeItemProperty $item 'BatchName' '')
                if (-not ($fName.ToLowerInvariant().Contains($ft) -or $pName.ToLowerInvariant().Contains($ft) -or $bName.ToLowerInvariant().Contains($ft))) {
                    return $false
                }
            }
            return $true
        })

        if ($filtered.Count -eq 0) {
            $emptyBorder = [System.Windows.Controls.Border]::new()
            $emptyBorder.Padding = [System.Windows.Thickness]::new(24)
            $emptyMsg = if ($sourceItems.Count -eq 0) {
                'No transfer activity recorded yet. Files copied to your cloud drive will appear here with live progress and verification.'
            } else {
                "No transfer items match the filter `"$FilterText`" under '$($script:CurrentTransferModalFilter)'."
            }
            $emptyLabel = New-Label $emptyMsg 12 $p.TextSecondary $false
            $emptyLabel.HorizontalAlignment = 'Center'
            $emptyBorder.Child = $emptyLabel
            $cardStack.Children.Add($emptyBorder) | Out-Null
            return
        }

        foreach ($item in $filtered) {
            $cardBorder = [System.Windows.Controls.Border]::new()
            $cardBorder.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.WindowBg)
            $cardBorder.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBorder)
            $cardBorder.BorderThickness = [System.Windows.Thickness]::new(1)
            $cardBorder.CornerRadius = [System.Windows.CornerRadius]::new(6)
            $cardBorder.Padding = [System.Windows.Thickness]::new(12, 10, 12, 10)
            $cardBorder.Margin = [System.Windows.Thickness]::new(0, 0, 0, 8)

            $rowGrid = [System.Windows.Controls.Grid]::new()
            $c0 = [System.Windows.Controls.ColumnDefinition]::new(); $c0.Width = [System.Windows.GridLength]::new(1, [System.Windows.GridUnitType]::Star)
            $c1 = [System.Windows.Controls.ColumnDefinition]::new(); $c1.Width = [System.Windows.GridLength]::Auto
            $c2 = [System.Windows.Controls.ColumnDefinition]::new(); $c2.Width = [System.Windows.GridLength]::Auto
            $c3 = [System.Windows.Controls.ColumnDefinition]::new(); $c3.Width = [System.Windows.GridLength]::Auto
            $rowGrid.ColumnDefinitions.Add($c0) | Out-Null
            $rowGrid.ColumnDefinitions.Add($c1) | Out-Null
            $rowGrid.ColumnDefinitions.Add($c2) | Out-Null
            $rowGrid.ColumnDefinitions.Add($c3) | Out-Null

            $iFileName = [string](Get-SafeItemProperty $item 'FileName' '')
            $iDirection = [string](Get-SafeItemProperty $item 'Direction' '')
            $iSourceProvider = [string](Get-SafeItemProperty $item 'SourceProvider' '')
            $iDestinationProvider = [string](Get-SafeItemProperty $item 'DestinationProvider' '')
            $iOrigin = [string](Get-SafeItemProperty $item 'Origin' '')
            $iDriveLetter = [string](Get-SafeItemProperty $item 'DriveLetter' '')
            $iBatchName = [string](Get-SafeItemProperty $item 'BatchName' '')
            $iSourcePath = [string](Get-SafeItemProperty $item 'SourcePath' '')
            $iDestinationPath = [string](Get-SafeItemProperty $item 'DestinationPath' '')
            $iSourceAccountId = [string](Get-SafeItemProperty $item 'SourceAccountId' '')
            $iDestinationAccountId = [string](Get-SafeItemProperty $item 'DestinationAccountId' '')
            $st = [string](Get-SafeItemProperty $item 'Status' 'Queued')
            $iReconciliationStatus = [string](Get-SafeItemProperty $item 'ReconciliationStatus' '')
            $iError = [string](Get-SafeItemProperty $item 'Error' '')
            $iVerificationType = [string](Get-SafeItemProperty $item 'VerificationType' '')
            $iFileSizeBytes = [int64](Get-SafeItemProperty $item 'FileSizeBytes' 0L)
            $iBytesTransferred = [int64](Get-SafeItemProperty $item 'BytesTransferred' 0L)
            $iJobId = [string](Get-SafeItemProperty $item 'JobId' '')

            # Col 0: File Information and Lifecycle / Error Info
            $fInfoSp = [System.Windows.Controls.StackPanel]::new()
            $fInfoSp.VerticalAlignment = 'Center'

            $fNameLabel = New-Label $iFileName 12 $p.TextPrimary $true
            $fNameLabel.TextTrimming = [System.Windows.TextTrimming]::CharacterEllipsis
            $fInfoSp.Children.Add($fNameLabel) | Out-Null

            $routeDirection = if ($iDirection) { $iDirection } else { 'Unknown' }
            $srcProvider = if ($iSourceProvider) { $iSourceProvider } else { 'unknown source' }
            $dstProvider = if ($iDestinationProvider) { $iDestinationProvider } else { 'unknown destination' }
            $routeInfo = switch ($routeDirection) {
                'Upload' { "Upload: $srcProvider " + [char]0x2192 + " $dstProvider" }
                'Download' { "Download: $srcProvider " + [char]0x2192 + " local disk" }
                'CloudToCloud' { "Cloud copy: $srcProvider " + [char]0x2192 + " $dstProvider" }
                default { if ($iOrigin -eq 'Legacy') { 'Direction not recorded (legacy history)' } else { 'Direction unresolved ' + [char]0x2014 + ' needs reconciliation' } }
            }
            if ($iDriveLetter) { $routeInfo += " ($($iDriveLetter):)" }
            if ($iOrigin -and $iOrigin -ne 'UserRequest' -and $iOrigin -ne 'Legacy') { $routeInfo += " " + [char]0x2022 + " $iOrigin" }
            if ($iBatchName) { $routeInfo += " " + [char]0x2022 + " Batch: $iBatchName" }

            $fRouteLabel = New-Label $routeInfo 10 $p.TextSecondary $false
            $fRouteLabel.TextTrimming = [System.Windows.TextTrimming]::CharacterEllipsis
            $fInfoSp.Children.Add($fRouteLabel) | Out-Null

            # Explicit endpoints let the user audit direction and account without
            # guessing from a drive letter or a file extension.
            $endpointText = ''
            if ($routeDirection -eq 'Download') {
                $endpointText = "From: $iSourcePath " + [char]0x2192 + " To: $iDestinationPath"
            } elseif ($routeDirection -in @('Upload', 'CloudCopy')) {
                $endpointText = "From: $iSourcePath " + [char]0x2192 + " To: $iDestinationPath"
            }
            if ($iSourceAccountId -or $iDestinationAccountId) {
                $endpointText += " " + [char]0x2022 + " Account: " + $(if ($iDestinationAccountId) { $iDestinationAccountId } else { $iSourceAccountId })
            }
            if ($endpointText) {
                $endpointLabel = New-Label $endpointText 10 $p.TextMuted $false
                $endpointLabel.TextTrimming = [System.Windows.TextTrimming]::CharacterEllipsis
                $fInfoSp.Children.Add($endpointLabel) | Out-Null
            }

            if ($iReconciliationStatus -eq 'Required' -or $st -match '^Needs reconciliation') {
                $reconText = if ($iError) { $iError } else { 'Transfer direction could not be established from persisted endpoints.' }
                $detailLabel = New-Label ([string][char]0x26A0 + " Needs reconciliation: $reconText") 10 '#F59E0B' $false
                $detailLabel.TextTrimming = [System.Windows.TextTrimming]::CharacterEllipsis
                $fInfoSp.Children.Add($detailLabel) | Out-Null
            } elseif ($st -match '^Needs attention') {
                $errText = if ($iError) { $iError } else { $st }
                $detailLabel = New-Label ([string][char]0x26A0 + " $errText") 10 '#F59E0B' $false
                $detailLabel.TextTrimming = [System.Windows.TextTrimming]::CharacterEllipsis
                $fInfoSp.Children.Add($detailLabel) | Out-Null
            } elseif ($st -in @('Completed and remotely confirmed', 'Completed')) {
                $verText = if ($iVerificationType) { $iVerificationType } else { 'Remote confirmation verified' }
                $detailLabel = New-Label ([string][char]0x2713 + " $verText") 10 '#10B981' $false
                $fInfoSp.Children.Add($detailLabel) | Out-Null
            } elseif ($st -eq 'Failed') {
                $errText = if ($iError) { $iError } else { 'Transfer failed' }
                $detailLabel = New-Label ([string][char]0x2717 + " $errText") 10 '#EF4444' $false
                $detailLabel.TextTrimming = [System.Windows.TextTrimming]::CharacterEllipsis
                $fInfoSp.Children.Add($detailLabel) | Out-Null
            } elseif ($st -eq 'Waiting for network/provider') {
                $errText = if ($iError) { $iError } else { 'Retrying connection...' }
                $detailLabel = New-Label ([string][char]0x21BB + " Retrying: $errText") 10 '#F59E0B' $false
                $detailLabel.TextTrimming = [System.Windows.TextTrimming]::CharacterEllipsis
                $fInfoSp.Children.Add($detailLabel) | Out-Null
            } elseif ($st -in @('Uploading', 'Awaiting remote confirmation', 'Verifying remote file', 'Staging')) {
                $progText = if ($iFileSizeBytes -gt 0 -and $iBytesTransferred -gt 0) {
                    $pct = [Math]::Min(100.0, [Math]::Round(($iBytesTransferred / [double]$iFileSizeBytes) * 100.0, 1))
                    "$pct% transferred " + [char]0x2022 + " $st"
                } else {
                    $st
                }
                $detailLabel = New-Label $progText 10 '#60A5FA' $false
                $fInfoSp.Children.Add($detailLabel) | Out-Null
            }

            [System.Windows.Controls.Grid]::SetColumn($fInfoSp, 0)
            $rowGrid.Children.Add($fInfoSp) | Out-Null

            # Col 1: File Size
            $sizeFormatted = if ($iFileSizeBytes -gt 0) { Format-LocalByteSize $iFileSizeBytes } else { '0 B' }
            $sizeLabel = New-Label $sizeFormatted 11 $p.TextPrimary $true
            $sizeLabel.Margin = [System.Windows.Thickness]::new(10, 0, 12, 0)
            $sizeLabel.VerticalAlignment = 'Center'
            [System.Windows.Controls.Grid]::SetColumn($sizeLabel, 1)
            $rowGrid.Children.Add($sizeLabel) | Out-Null

            # Col 2: Status Badge
            $statusBadge = [System.Windows.Controls.Border]::new()
            $statusBadge.CornerRadius = [System.Windows.CornerRadius]::new(4)
            $statusBadge.Padding = [System.Windows.Thickness]::new(8, 3, 8, 3)
            $statusBadge.Margin = [System.Windows.Thickness]::new(0, 0, 10, 0)
            $statusBadge.VerticalAlignment = 'Center'

            if ($iReconciliationStatus -eq 'Required' -or $st -match '^Needs reconciliation') {
                $statusBadge.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#78350F')
                $statusBadge.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#D97706')
                $statusBadge.BorderThickness = [System.Windows.Thickness]::new(1)
                $sbText = New-Label ([string][char]0x26A0 + ' Needs review') 10 '#FDE68A' $true
            } elseif ($st -match '^Needs attention') {
                $statusBadge.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#78350F')
                $statusBadge.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#D97706')
                $statusBadge.BorderThickness = [System.Windows.Thickness]::new(1)
                $sbText = New-Label ([string][char]0x26A0 + ' Attention') 10 '#FDE68A' $true
            } elseif ($st -in @('Completed and remotely confirmed', 'Completed')) {
                $statusBadge.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#064E3B')
                $statusBadge.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#059669')
                $statusBadge.BorderThickness = [System.Windows.Thickness]::new(1)
                $sbText = New-Label ([string][char]0x2713 + ' Confirmed') 10 '#A7F3D0' $true
            } elseif ($st -eq 'Failed') {
                $statusBadge.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#7F1D1D')
                $statusBadge.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#DC2626')
                $statusBadge.BorderThickness = [System.Windows.Thickness]::new(1)
                $sbText = New-Label ([string][char]0x2717 + ' Failed') 10 '#FCA5A5' $true
            } elseif ($st -in @('Cancelled', 'Superseded')) {
                $statusBadge.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#334155')
                $statusBadge.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#475569')
                $statusBadge.BorderThickness = [System.Windows.Thickness]::new(1)
                $sbText = New-Label $st 10 '#CBD5E1' $true
            } elseif ($st -eq 'Waiting for network/provider') {
                $statusBadge.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#78350F')
                $statusBadge.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#D97706')
                $statusBadge.BorderThickness = [System.Windows.Thickness]::new(1)
                $sbText = New-Label ([string][char]0x21BB + ' Retrying') 10 '#FDE68A' $true
            } elseif ($st -in @('Uploading', 'Awaiting remote confirmation', 'Verifying remote file')) {
                $statusBadge.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#1E3A8A')
                $statusBadge.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#2563EB')
                $statusBadge.BorderThickness = [System.Windows.Thickness]::new(1)
                $sbText = New-Label ([string][char]0x21C4 + " $st") 10 '#93C5FD' $true
            } else {
                $statusBadge.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#334155')
                $statusBadge.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#475569')
                $statusBadge.BorderThickness = [System.Windows.Thickness]::new(1)
                $sbText = New-Label 'Queued' 10 '#CBD5E1' $true
            }
            $statusBadge.Child = $sbText
            [System.Windows.Controls.Grid]::SetColumn($statusBadge, 2)
            $rowGrid.Children.Add($statusBadge) | Out-Null

            # Col 3: Action Buttons
            $actSp = [System.Windows.Controls.StackPanel]::new()
            $actSp.Orientation = 'Horizontal'
            $actSp.VerticalAlignment = 'Center'

            $canRetry = ($st -eq 'Failed' -or $st -eq 'Waiting for network/provider' -or $st -eq 'Cancelled' -or $st -eq 'Needs attention: remote verification unavailable')
            if ($canRetry) {
                $retryBtn = [System.Windows.Controls.Button]::new()
                $retryBtn.Content = [string][char]0x21BB + ' Retry'
                $retryBtn.Padding = [System.Windows.Thickness]::new(8, 3, 8, 3)
                $retryBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBg)
                $retryBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBorder)
                $retryBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary)
                $retryBtn.FontSize = 11
                $retryBtn.Cursor = [System.Windows.Input.Cursors]::Hand
                $targetId = if ($iJobId) { $iJobId } else { $iFileName }
                $retryBtn.Add_Click({
                    Resume-CloudTransferQueueItem $targetId | Out-Null
                    if (Get-Command Request-CloudTransferQueueProcessing -ErrorAction SilentlyContinue) {
                        try { Request-CloudTransferQueueProcessing | Out-Null } catch { }
                    }
                    & $loadData
                })
                $actSp.Children.Add($retryBtn) | Out-Null
            }

            [System.Windows.Controls.Grid]::SetColumn($actSp, 3)
            $rowGrid.Children.Add($actSp) | Out-Null

            $cardBorder.Child = $rowGrid
            $cardStack.Children.Add($cardBorder) | Out-Null
        }
    }

    $loadData = {
        try {
            $unifiedList = [System.Collections.Generic.List[PSObject]]::new()
            $seenKeys = @{}

            if (Get-Command Get-CloudTransferQueue -ErrorAction SilentlyContinue) {
                $qRes = Get-CloudTransferQueue
                $qItems = if ($qRes -is [array] -and $qRes.Count -gt 0 -and $qRes[0] -is [array]) {
                    @($qRes[0])
                } elseif ($null -ne $qRes) {
                    @($qRes)
                } else {
                    @()
                }
                foreach ($q in $qItems) {
                    if ($null -eq $q -or -not ($q -is [System.Collections.IDictionary])) { continue }
                    $jId = if ($q.ContainsKey('JobId')) { [string]$q['JobId'] } else { '' }
                    $qId = if ($q.ContainsKey('QueueId')) { [string]$q['QueueId'] } else { '' }
                    $fName = if ($q.ContainsKey('FileName')) { [string]$q['FileName'] } else { 'Transfer file' }
                    $key = if ($jId) { $jId } elseif ($qId) { $qId } else { $fName }
                    if ($key -and -not $seenKeys.ContainsKey($key)) {
                        $seenKeys[$key] = $true
                        $pName = if ($q.ContainsKey('ProviderId')) { [string]$q['ProviderId'] } else { 'Cloud Storage' }
                        $vType = if ($q.ContainsKey('VerificationType')) { [string]$q['VerificationType'] } else { '' }
                        $rHash = if ($q.ContainsKey('RemoteHash')) { [string]$q['RemoteHash'] } else { '' }
                        $qDirection = if ($q.ContainsKey('Direction')) { [string]$q['Direction'] } else { 'Unknown' }
                        $qOperation = if ($q.ContainsKey('OperationType')) { [string]$q['OperationType'] } else { 'Unknown' }
                        $qSourcePath = if ($q.ContainsKey('SourcePath')) { [string]$q['SourcePath'] } else { '' }
                        $qDestinationPath = if ($q.ContainsKey('DestinationFilePath')) { [string]$q['DestinationFilePath'] } else { '' }
                        $qSourceAccountId = if ($q.ContainsKey('SourceAccountId')) { [string]$q['SourceAccountId'] } else { '' }
                        $qDestinationAccountId = if ($q.ContainsKey('DestinationAccountId')) { [string]$q['DestinationAccountId'] } else { '' }
                        $unifiedList.Add([PSCustomObject]@{
                            JobId = if ($jId) { $jId } else { $qId }
                            BatchId = if ($q.ContainsKey('BatchId')) { [string]$q['BatchId'] } else { '' }
                            BatchName = if ($q.ContainsKey('BatchName')) { [string]$q['BatchName'] } else { '' }
                            FileName = $fName
                            DriveLetter = ''
                            ProviderName = $pName
                            OperationType = $qOperation
                            Direction = $qDirection
                            SourceProvider = if ($q.ContainsKey('SourceProvider')) { [string]$q['SourceProvider'] } else { '' }
                            DestinationProvider = if ($q.ContainsKey('DestinationProvider')) { [string]$q['DestinationProvider'] } else { '' }
                            SourceAccountId = $qSourceAccountId
                            DestinationAccountId = $qDestinationAccountId
                            SourcePath = $qSourcePath
                            DestinationPath = $qDestinationPath
                            Origin = if ($q.ContainsKey('Origin')) { [string]$q['Origin'] } else { 'Legacy' }
                            ReconciliationStatus = if ($q.ContainsKey('ReconciliationStatus')) { [string]$q['ReconciliationStatus'] } else { 'None' }
                            FileSizeBytes = if ($q.ContainsKey('FileSizeBytes')) { [int64]$q['FileSizeBytes'] } else { 0L }
                            BytesTransferred = if ($q.ContainsKey('BytesTransferred')) { [int64]$q['BytesTransferred'] } else { 0L }
                            Status = if ($q.ContainsKey('Status')) { [string]$q['Status'] } else { 'Queued' }
                            Error = if ($q.ContainsKey('LastError')) { [string]$q['LastError'] } else { '' }
                            VerificationType = $vType
                            RemoteHash = $rHash
                            TimestampUtc = if ($q.ContainsKey('EnqueuedUtc')) { [string]$q['EnqueuedUtc'] } else { '' }
                        })
                    }
                }
            }

            foreach ($h in @($script:TransferEventHistory)) {
                if ($null -eq $h) { continue }
                $jId = if ($h.ContainsKey('JobId')) { [string]$h['JobId'] } else { '' }
                $fName = if ($h.ContainsKey('FileName')) { [string]$h['FileName'] } else { '' }
                $st = if ($h.ContainsKey('Status')) { [string]$h['Status'] } else { '' }
                $key = if ($jId) { $jId } else { "${fName}:${st}" }
                if ($key -and -not $seenKeys.ContainsKey($key)) {
                    $seenKeys[$key] = $true
                    $unifiedList.Add([PSCustomObject]@{
                        JobId = $jId
                        BatchId = if ($h.ContainsKey('BatchId')) { [string]$h['BatchId'] } else { '' }
                        BatchName = if ($h.ContainsKey('BatchName')) { [string]$h['BatchName'] } else { '' }
                        FileName = $fName
                        DriveLetter = if ($h.ContainsKey('DriveLetter')) { [string]$h['DriveLetter'] } else { '' }
                        ProviderName = if ($h.ContainsKey('ProviderName')) { [string]$h['ProviderName'] } else { 'Cloud Storage' }
                        OperationType = 'Unknown'
                        Direction = 'Unknown'
                        SourceProvider = ''
                        DestinationProvider = if ($h.ContainsKey('ProviderName')) { [string]$h['ProviderName'] } else { '' }
                        SourceAccountId = ''
                        DestinationAccountId = ''
                        SourcePath = ''
                        DestinationPath = ''
                        Origin = 'Legacy'
                        ReconciliationStatus = 'None'
                        FileSizeBytes = if ($h.ContainsKey('FileSizeBytes')) { [int64]$h['FileSizeBytes'] } else { 0L }
                        BytesTransferred = if ($h.ContainsKey('BytesTransferred')) { [int64]$h['BytesTransferred'] } else { 0L }
                        Status = $st
                        Error = if ($h.ContainsKey('Error')) { [string]$h['Error'] } else { '' }
                        VerificationType = if ($h.ContainsKey('VerificationType')) { [string]$h['VerificationType'] } else { '' }
                        RemoteHash = if ($h.ContainsKey('RemoteHash')) { [string]$h['RemoteHash'] } else { '' }
                        TimestampUtc = if ($h.ContainsKey('TimestampUtc')) { [string]$h['TimestampUtc'] } else { '' }
                    })
                }
            }

            $script:TransferModalRawItems = @($unifiedList)

            $activeCount = 0
            $completedCount = 0
            $failedCount = 0
            foreach ($it in $script:TransferModalRawItems) {
                if ($it.Status -in @('Queued', 'Uploading', 'Staging', 'Waiting for network/provider', 'Awaiting remote confirmation', 'Verifying remote file', 'Upload pending remote confirmation')) {
                    $activeCount++
                } elseif ($it.Status -in @('Completed and remotely confirmed', 'Completed')) {
                    $completedCount++
                } elseif ($it.Status -in @('Failed', 'Cancelled')) {
                    $failedCount++
                }
            }

            $statusSummaryLabel.Text = "Total: $($script:TransferModalRawItems.Count) transfers " + [char]0x2022 + " $activeCount active, $completedCount completed, $failedCount failed"

            & $renderCards $searchBox.Text
        } catch {
            $statusSummaryLabel.Text = "Error loading transfers: $($_.Exception.Message)"
        }
    }

    $btnAll.Add_Click({
        $script:CurrentTransferModalFilter = 'All'
        & $applyFilterStyle
        & $renderCards $searchBox.Text
    })
    $btnActive.Add_Click({
        $script:CurrentTransferModalFilter = 'Active'
        & $applyFilterStyle
        & $renderCards $searchBox.Text
    })
    $btnCompleted.Add_Click({
        $script:CurrentTransferModalFilter = 'Completed'
        & $applyFilterStyle
        & $renderCards $searchBox.Text
    })
    $btnFailed.Add_Click({
        $script:CurrentTransferModalFilter = 'Failed'
        & $applyFilterStyle
        & $renderCards $searchBox.Text
    })

    $searchBox.Add_TextChanged({
        & $renderCards $searchBox.Text
    })

    $refreshBtn.Add_Click({
        & $loadData
    })

    $clearCompletedBtn.Add_Click({
        if (Get-Command Clear-CloudTransferQueue -ErrorAction SilentlyContinue) {
            try { Clear-CloudTransferQueue -All:$false -DeferStagedCleanup } catch { }
        }
        $toKeep = [System.Collections.Generic.List[hashtable]]::new()
        foreach ($evt in @($script:TransferEventHistory)) {
            $st = if ($evt.ContainsKey('Status')) { [string]$evt['Status'] } else { '' }
            if ($st -notin @('Completed and remotely confirmed', 'Completed')) {
                $toKeep.Add($evt)
            }
        }
        $script:TransferEventHistory.Clear()
        foreach ($tk in $toKeep) { $script:TransferEventHistory.Add($tk) }
        try {
            $targetFile = Get-TransferHistoryFilePath
            $tmpFile = "$targetFile.$([Guid]::NewGuid().ToString('N')).tmp"
            $json = @($script:TransferEventHistory) | ConvertTo-Json -Depth 5
            [System.IO.File]::WriteAllText($tmpFile, $json, [System.Text.Encoding]::UTF8)
            if (Test-Path -LiteralPath $targetFile) {
                try { [System.IO.File]::Replace($tmpFile, $targetFile, $null) } catch { Move-Item -LiteralPath $tmpFile -Destination $targetFile -Force }
            } else {
                [System.IO.File]::Move($tmpFile, $targetFile)
            }
        } catch { }
        & $loadData
    })

    $closeBtn.Add_Click({
        $tcWin.Close()
    })

    & $loadData
    [void](Enable-ModalGlassBackdrop $tcWin)
    $tcWin.ShowDialog() | Out-Null
}

# ==============================================================================
# LIQUID GLASS BACKDROP ENGINE (only engages on supported Windows builds)
# ==============================================================================
# Real acrylic glass via Windows composition, not a recolored panel:
#  - Windows 11 (build 22000+): DWM system backdrop, attribute 38
#    (DWMWA_SYSTEMBACKDROP_TYPE, transient-acrylic value 3).
#  - Windows 10 1803+ (build 17134): the composition accent policy with
#    ACCENT_ENABLE_ACRYLICBLURBEHIND (4) and a dark tint layered between the
#    blur and the WPF buffer.
#  - Both paths make the WPF surface itself transparent (HwndSource
#    CompositionTarget.BackgroundColor); window fills, sidebar, and cards keep
#    semi-alpha tints so the blur shows through while text contrast holds.
# Everything fails closed: an unsupported build, a missing compositor, or any
# exception silently falls back to the plain translucent palette (the previous
# appearance), and Pure Black / Pure White never enable the effect at all.
if (-not ('NSCloudGlassInterop' -as [type])) {
    Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;

public static class NSCloudGlassInterop
{
    internal const int DWMWA_SYSTEMBACKDROP_TYPE = 38;
    internal const int DWMSBT_NONE = 1;
    internal const int DWMSBT_TRANSIENTWINDOW = 3;

    public const int WCA_ACCENT_POLICY = 19;
    public const int ACCENT_DISABLED = 0;
    public const int ACCENT_ENABLE_ACRYLICBLURBEHIND = 4;

    // Dark slate tint (approximately #730F1622, ~45% alpha) painted between the
    // acrylic blur and the WPF surface on Windows 10 so light backgrounds do
    // not wash out the UI.
    private const uint AcrylicGradient = 0x730F1622u;

    [StructLayout(LayoutKind.Sequential)]
    private struct ACCENT_POLICY
    {
        public int AccentState;
        public uint AccentFlags;
        public uint GradientColor;
        public uint AnimationId;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct WINDOWCOMPOSITIONATTRIBDATA
    {
        public int Attrib;
        public IntPtr Data;
        public uint SizeOfData;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct MARGINS
    {
        public int Left;
        public int Right;
        public int Top;
        public int Bottom;
    }

    [DllImport("dwmapi.dll")]
    private static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int value, int size);

    [DllImport("dwmapi.dll")]
    private static extern int DwmExtendFrameIntoClientArea(IntPtr hwnd, ref MARGINS margins);

    [DllImport("user32.dll")]
    private static extern bool SetWindowCompositionAttribute(IntPtr hwnd, ref WINDOWCOMPOSITIONATTRIBDATA data);

    private static bool ApplyAccentPolicy(IntPtr hwnd, int accentState)
    {
        var policy = new ACCENT_POLICY();
        policy.AccentState = accentState;
        policy.AccentFlags = 2;
        policy.GradientColor = AcrylicGradient;
        policy.AnimationId = 0;

        var data = new WINDOWCOMPOSITIONATTRIBDATA();
        data.Attrib = WCA_ACCENT_POLICY;

        IntPtr ptr = Marshal.AllocHGlobal(Marshal.SizeOf(typeof(ACCENT_POLICY)));
        try
        {
            Marshal.StructureToPtr(policy, ptr, false);
            data.Data = ptr;
            data.SizeOfData = (uint)Marshal.SizeOf(typeof(ACCENT_POLICY));
            return SetWindowCompositionAttribute(hwnd, ref data);
        }
        finally
        {
            Marshal.FreeHGlobal(ptr);
        }
    }

    // Returns true when the DWM reported success for the Win11 backdrop path.
    public static bool SetSystemBackdrop(IntPtr hwnd, int backdrop)
    {
        if (hwnd == IntPtr.Zero) { return false; }
        int value = backdrop;
        return DwmSetWindowAttribute(hwnd, DWMWA_SYSTEMBACKDROP_TYPE, ref value, 4) == 0;
    }

    // Returns true when the Win10 acrylic blur-behind was applied without error.
    public static bool EnableAcrylic(IntPtr hwnd)
    {
        if (hwnd == IntPtr.Zero) { return false; }
        try
        {
            var margins = new MARGINS { Left = -1, Right = -1, Top = -1, Bottom = -1 };
            if (DwmExtendFrameIntoClientArea(hwnd, ref margins) != 0) { return false; }
            return ApplyAccentPolicy(hwnd, ACCENT_ENABLE_ACRYLICBLURBEHIND);
        }
        catch (DllNotFoundException) { return false; }
        catch (EntryPointNotFoundException) { return false; }
    }

    // Fully tears the composition effect down (both the Win11 backdrop and any
    // Win10 accent policy), regardless of which path produced it.
    public static void Disable(IntPtr hwnd)
    {
        if (hwnd == IntPtr.Zero) { return; }
        try { SetSystemBackdrop(hwnd, DWMSBT_NONE); } catch (DllNotFoundException) { } catch (EntryPointNotFoundException) { }
        try { ApplyAccentPolicy(hwnd, ACCENT_DISABLED); } catch (DllNotFoundException) { } catch (EntryPointNotFoundException) { }
        try
        {
            var margins = new MARGINS();
            DwmExtendFrameIntoClientArea(hwnd, ref margins);
        }
        catch (DllNotFoundException) { }
        catch (EntryPointNotFoundException) { }
    }
}
"@ -ErrorAction SilentlyContinue
}

$script:GlassState = @{ Active = $false; Supported = $null; OriginalColor = $null }

function Get-GlassSupported {
    # Cached: OS build capability never changes within a session. Any failure
    # probing the version (or an exotic build) conservatively reports false so
    # callers keep the plain translucent look.
    if ($null -ne $script:GlassState.Supported) { return $script:GlassState.Supported }
    $supported = $false
    try {
        $build = [System.Environment]::OSVersion.Version.Build
        if ($build -ge 17134) { $supported = $true }   # Windows 10 1803+ / 11
    } catch { }
    $script:GlassState.Supported = $supported
    return $supported
}

function Enable-GlassBackdrop([System.Windows.Window]$Window) {
    # Returns $true when a real composition effect was applied; $false means a
    # caller must stay with the plain fallback palette.
    if ($null -eq $Window) { return $false }
    try {
        $helper = [System.Windows.Interop.WindowInteropHelper]::new($Window)
        $hwnd = $helper.Handle
        if ($hwnd -eq [IntPtr]::Zero) {
            # EnsureHandle returns the created HWND; capture it so it never
            # leaks into the function's pipeline output.
            $hwnd = $helper.EnsureHandle()
        }
        if ($hwnd -eq [IntPtr]::Zero) { return $false }
        $hwnd = [IntPtr]$hwnd

        # FromHwnd resolves the presentation source reliably even for a window
        # that has never been shown; FromVisual only works post-show.
        $src = [System.Windows.Interop.HwndSource]::FromHwnd($hwnd)
        if (-not $src -or -not $src.CompositionTarget) { return $false }

        # Preserve the pre-glass render color exactly once, so disabling later
        # restores the previous appearance rather than guessing a default.
        if ($script:GlassState.OriginalColor -eq $null) {
            $script:GlassState.OriginalColor = $src.CompositionTarget.BackgroundColor
        }
        $src.CompositionTarget.BackgroundColor = [System.Windows.Media.Colors]::Transparent

        $applied = [NSCloudGlassInterop]::SetSystemBackdrop($hwnd, 3)   # transient acrylic (Win11)
        if (-not $applied) {
            $applied = [NSCloudGlassInterop]::EnableAcrylic($hwnd)       # accent blur (Win10 1803+)
        }
        if (-not $applied) {
            # Neither path took effect; if this is a retry after a previous
            # success, first tear the effect down so we never half-enable.
            [NSCloudGlassInterop]::Disable($hwnd)
            $script:GlassState.Active = $false
            return $false
        }

        $script:GlassState.Active = $true
        return $true
    } catch {
        try {
            $helper = [System.Windows.Interop.WindowInteropHelper]::new($Window)
            [NSCloudGlassInterop]::Disable($helper.Handle)
        } catch { }
        $script:GlassState.Active = $false
        return $false
    }
}

function Disable-GlassBackdrop([System.Windows.Window]$Window) {
    if ($null -eq $Window) { return }
    try {
        $hwnd = [System.Windows.Interop.WindowInteropHelper]::new($Window).Handle
        [NSCloudGlassInterop]::Disable($hwnd)

        $src = [System.Windows.Interop.HwndSource]::FromHwnd($hwnd)
        if ($src -and $src.CompositionTarget) {
            if ($script:GlassState.OriginalColor -ne $null) {
                $src.CompositionTarget.BackgroundColor = $script:GlassState.OriginalColor
            } else {
                $src.CompositionTarget.BackgroundColor = [System.Windows.Media.Colors]::Black   # opaque default
            }
        }
    } catch { }
    $script:GlassState.Active = $false
}

# ==============================================================================
# THEME APPLICATION ENGINE
# ==============================================================================
function Apply-UITheme([string]$ThemeName) {
    $script:Palette = Get-MainThemePalette $ThemeName
    $p = $script:Palette

    $window.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.WindowBg)
    $sidebar.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.SidebarBg)
    $sidebar.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.SidebarBorder)

    # Disks view toolbar
    if ($transfersBtn) {
        $transfersBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBg)
        $transfersBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBorder)
        $transfersBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextSecondary)
    }
    $refreshBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBg)
    $refreshBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBorder)
    $refreshBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextSecondary)

    $addDiskBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.Accent)
    if ($transferDiskBtn) {
        $transferDiskBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBg)
        $transferDiskBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBorder)
        $transferDiskBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary)
    }

    # Google Drive Card
    $gdCard.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.CardBg)
    $gdCard.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.CardBorder)
    $gdNameLabel.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary)
    $gdAccountText.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextSecondary)
    $gdInLabel.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextSecondary)
    $gdQuotaText.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextSecondary)
        if ($null -ne $liveTransferCard) {
        $liveTransferCard.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.CardBg)
        $liveTransferCard.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.CardBorder)
        $liveTransferFileName.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary)
        $liveTransferDriveBadge.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBg)
        $liveTransferDriveBadge.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBorder)
        $liveTransferDriveBadgeText.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextSecondary)
        $liveTransferDetails.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextSecondary)
        $liveTransferNote.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextSecondary)
        $liveTransferProgressBar.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBorder)
    }
$gdStorageBar.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.InputBorder)

    foreach ($btn in @($gdExplorerBtn, $gdSettingsBtn, $gdUploadBtn, $gdRemoveBtn)) {
        $btn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBg)
        $btn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBorder)
        $btn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary)
    }

    # TeraBox Card
    $tbCard.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.CardBg)
    $tbCard.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.CardBorder)
    $tbNameLabel.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary)
    $tbAccountText.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextSecondary)
    $tbInLabel.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextSecondary)
    $tbQuotaText.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextSecondary)
    $tbStorageBar.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.InputBorder)

    foreach ($btn in @($tbExplorerBtn, $tbSettingsBtn, $tbUploadBtn, $tbRemoveBtn)) {
        $btn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBg)
        $btn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBorder)
        $btn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary)
    }

    # Provider drive selectors and cache quota use the same input palette in every theme.
    foreach ($combo in @($gdLetterCombo, $tbLetterCombo, $cacheQuotaCombo)) {
        $combo.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.InputBg)
        $combo.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.InputBorder)
        $combo.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary)
    }
    # Options View
    $optTitle.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary)
    $optSubtitle.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextSecondary)
    $backToDisksBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBg)
    $backToDisksBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBorder)
    $backToDisksBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary)

    foreach ($card in @($genCard, $themeCard, $cacheCard, $notifyCard, $bwCard, $diagCard)) {
        if ($card) {
            $card.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.CardBg)
            $card.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.CardBorder)
        }
    }
    foreach ($lbl in @($genTitle, $themeTitle, $cacheTitle, $notifyTitle, $bwTitle, $diagTitle)) {
        if ($lbl) {
            $lbl.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary)
        }
    }
    if ($bwDesc) { $bwDesc.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextSecondary) }
    if ($optTelemetryNote) { $optTelemetryNote.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextSecondary) }
    if ($optUpdateStatusLabel) { $optUpdateStatusLabel.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextSecondary) }
    if ($updateBanner) {
        $updateBanner.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.CardBg)
        $updateBanner.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.Accent)
    }
    if ($updateBannerTitle) { $updateBannerTitle.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary) }
    if ($updateBannerSubtitle) { $updateBannerSubtitle.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextSecondary) }
    if ($starBar) {
        $starBar.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.CardBg)
        $starBar.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.CardBorder)
    }
    if ($starBarLabel) { $starBarLabel.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextSecondary) }
    if ($starBarDismissBtn) { $starBarDismissBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextSecondary) }
    if (Get-Command Update-MobileCompanionCard -ErrorAction SilentlyContinue) { Update-MobileCompanionCard }
    foreach ($ubtn in @($updateNotesBtn, $optCheckUpdatesBtn, $optStarGithubBtn, $helpStarBtn, $helpCheckUpdateBtn, $starBarActionBtn)) {
        if ($ubtn) {
            $ubtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBorder)
            if ($ubtn -eq $optStarGithubBtn) {
                $ubtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextSecondary)
            } else {
                $ubtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary)
                $ubtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBg)
            }
        }
    }
    if ($lblSens) { $lblSens.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextSecondary) }
    foreach ($chk in @($optStartupChk, $optTrayChk, $optStartMinChk, $optExplorerChk, $optAutoMountChk, $optTelemetryChk, $optAutoUpdateChk, $optNotifyMasterChk, $optNotifyStartChk, $optNotifyCompleteChk, $optNotifyGroupFolderChk, $optNotifyOnlyFullFolderChk, $optNotifyBackgroundSyncChk, $chkBwGaming, $chkUploadMinimized, $chkRespectTray, $chkKeepTransfers)) {
        if ($chk) {
            $chk.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary)
        }
    }
    foreach ($rb in @($themeModeLightBtn, $themeModeDarkBtn, $themeModeSystemBtn, $rbThemePureBlack, $rbThemePureWhite, $rbThemeGraphiteMonoLight, $rbThemeGraphiteMonoDark, $rbThemeSignalEmberLight, $rbThemeSignalEmberDark, $rbThemeAzureBlueLight, $rbThemeAzureBlueDark, $rbThemeSystem, $rbBwUnlimited, $rbBwLimited, $rbBwMinimal, $rbBwAdaptive)) {
        if ($rb) {
            $rb.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary)
        }
    }
    if ($rbThemeTranslucent) {
        $rbThemeTranslucent.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary)
    }

    if ($script:OptionsInfoIcons) {
        foreach ($ic in $script:OptionsInfoIcons) {
            $ic.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBg)
            $ic.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBorder)
            if ($ic.Child -is [System.Windows.Controls.TextBlock]) {
                $ic.Child.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextSecondary)
            }
            if ($ic.ToolTip -is [System.Windows.Controls.ToolTip]) {
                $ic.ToolTip.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.CardBg)
                $ic.ToolTip.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.CardBorder)
                if ($ic.ToolTip.Content -is [System.Windows.Controls.StackPanel]) {
                    foreach ($child in $ic.ToolTip.Content.Children) {
                        if ($child -is [System.Windows.Controls.TextBlock]) {
                            if ($child.FontWeight -eq [System.Windows.FontWeights]::Bold) {
                                $child.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary)
                            } else {
                                $child.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextSecondary)
                            }
                        }
                    }
                }
            }
        }
    }
    if ($script:OptionsToolTips) {
        foreach ($tt in $script:OptionsToolTips) {
            $tt.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.CardBg)
            $tt.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.CardBorder)
            if ($tt.Content -is [System.Windows.Controls.StackPanel]) {
                foreach ($child in $tt.Content.Children) {
                    if ($child -is [System.Windows.Controls.TextBlock]) {
                        if ($child.FontWeight -eq [System.Windows.FontWeights]::Bold) {
                            $child.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary)
                        } else {
                            $child.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextSecondary)
                        }
                    }
                }
            }
        }
    }
    $themeDesc.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextSecondary)
    $cachePathLabel.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextSecondary)
    $cacheUsageLabel.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextSecondary)
    $cacheQuotaLabel.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary)
    $diagDescLabel.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextSecondary)

    foreach ($btn in @($inspectCacheBtn, $cleanCacheBtn, $openCacheBtn, $showDiagBtn, $trimMemBtn, $browseCacheBtn)) {
        if ($null -ne $btn) {
            $btn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBg)
            $btn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBorder)
            $btn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary)
        }
    }

    # Help View
    $helpTitle.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary)
    $helpSubtitle.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextSecondary)
    $backFromHelpBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBg)
    $backFromHelpBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBorder)
    $backFromHelpBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary)

    foreach ($hcard in @($helpQuickCard, $helpSecCard, $helpProvCard, $helpPerfCard, $helpAboutCard)) {
        if ($null -ne $hcard) {
            $hcard.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.CardBg)
            $hcard.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.CardBorder)
        }
    }
    foreach ($htitle in @($helpQuickTitle, $helpSecTitle, $helpProvTitle, $helpPerfTitle, $helpAboutTitle)) {
        if ($null -ne $htitle) {
            $htitle.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary)
        }
    }
    foreach ($htxt in @($helpQuickText, $helpSecText, $helpProvText, $helpPerfText, $helpAboutText)) {
        if ($null -ne $htxt) {
            $htxt.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextSecondary)
        }
    }

    # Analytics View
    $analyticsTitle.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary)
    $analyticsSubtitle.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextSecondary)
    $analyticsStorageSummary.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextSecondary)
    $backFromAnalyticsBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBg)
    $backFromAnalyticsBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBorder)
    $backFromAnalyticsBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary)
    foreach ($acard in @($analyticsTransferCard.Card, $overviewCard.Card, $analyticsNetworkCard.Card, $analyticsCacheCard.Card, $storageCard.Card, $resourceCard.Card, $analyticsLandingCard, $analyticsActionBar, $anExplBorder)) {
        if ($null -ne $acard) {
            $acard.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.CardBg)
            $acard.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.CardBorder)
        }
    }
    foreach ($atitle in @($analyticsTransferCard.Title, $overviewCard.Title, $analyticsNetworkCard.Title, $analyticsCacheCard.Title, $storageCard.Title, $resourceCard.Title)) {
        if ($null -ne $atitle) {
            $atitle.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary)
        }
    }
    if ($null -ne $analyticsNetworkCard) {
        $analyticsNetworkCard.Accent.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#06B6D4')
    }
    if ($null -ne $analyticsCacheCard) {
        $analyticsCacheCard.Accent.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#10B981')
    }
    foreach ($sc in @($statMounts, $statTransfers, $statCache, $statNetwork)) {
        if ($null -ne $sc -and $null -ne $sc.Card) {
            $sc.Card.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.CardBg)
            $sc.Card.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.CardBorder)
            $sc.Value.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary)
            $sc.Subtitle.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextMuted)
            $sc.Badge.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBg)
        }
    }
    foreach ($abtn in @($analyticsTransferPauseBtn, $analyticsTransferCancelBtn, $analyticsTransferOpenCacheBtn, $analyticsCancelBtn, $analyticsRefreshAnalyticsBtn, $ltPauseBtn, $ltCancelBtn, $ltOpenCacheBtn)) {
        if ($null -ne $abtn) {
            $abtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBg)
            $abtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBorder)
            $abtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary)
        }
    }
    if ($null -ne $alTitle) { $alTitle.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary) }
    if ($null -ne $alDesc) { $alDesc.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextSecondary) }
    if ($null -ne $analyticsCollectionStatus) { $analyticsCollectionStatus.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextSecondary) }
    if ($null -ne $analyticsTransferRoute) { $analyticsTransferRoute.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary) }
    if ($null -ne $analyticsTransferFileName) { $analyticsTransferFileName.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary) }
    if ($null -ne $analyticsTransferDetails) { $analyticsTransferDetails.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextSecondary) }
    if ($null -ne $atNoteBorder) {
        $atNoteBorder.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBg)
        $atNoteBorder.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBorder)
        $atNoteText.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextSecondary)
    }
    if ($null -ne $anExplText) { $anExplText.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextSecondary) }
    if ($null -ne $analyticsCacheProgressBar) {
        $analyticsCacheProgressBar.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.InputBorder)
    }
    if ($null -ne $liveTransferRoute) { $liveTransferRoute.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextSecondary) }
    foreach ($arow in @($analyticsStorageSummary, $analyticsAppRam, $analyticsAppCpu, $analyticsNetwork, $analyticsAccounts, $analyticsMounts, $analyticsUploadSpeedRow, $analyticsDownloadSpeedRow, $analyticsPingRow, $analyticsCacheDirRow, $analyticsCacheUsageRow, $analyticsCachePendingRow, $analyticsCacheTtlRow)) {
        if ($null -ne $arow) {
            $arow.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextSecondary)
        }
    }
    $overviewCard.Accent.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#3B82F6')
    $storageCard.Accent.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#F59E0B')
    $resourceCard.Accent.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#14B8A6')
    $analyticsDarkPalette = $p.Name -in @('PureBlack', 'Translucent')
    $themeMeta = if (Get-Command 'Get-ThemeMetadata' -ErrorAction SilentlyContinue) { Get-ThemeMetadata -ThemeName $p.Name } else { $null }
    if ($themeMeta -and $themeMeta.PSObject.Properties['polarity']) {
        $analyticsDarkPalette = ([string]$themeMeta.polarity -eq 'dark')
    }
    $analyticsBlue = if ($analyticsDarkPalette) { '#93C5FD' } else { '#2563EB' }
    $analyticsGreen = if ($analyticsDarkPalette) { '#86EFAC' } else { '#15803D' }
    $analyticsAmber = if ($analyticsDarkPalette) { '#FCD34D' } else { '#B45309' }
    $analyticsTeal = if ($analyticsDarkPalette) { '#5EEAD4' } else { '#0F766E' }
    $analyticsAccounts.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($analyticsBlue)
    $analyticsMounts.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($analyticsGreen)
    $analyticsStorageSummary.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($analyticsAmber)
    foreach ($resourceMetric in @($analyticsAppRam, $analyticsAppCpu, $analyticsNetwork)) {
        $resourceMetric.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($analyticsTeal)
    }

    # Logs View
    $logsTitle.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary)
    $logsSubtitle.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextSecondary)
    $logsSeverityLabel.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextSecondary)
    $logsAccountLabel.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextSecondary)
    $logsStatusLine.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextMuted)
    $logsPrivacyTitle.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary)
    $logsTextBox.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.InputBg)
    $logsTextBox.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.InputBorder)
    $logsTextBox.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary)
    $backFromLogsBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBg)
    $backFromLogsBtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBorder)
    $backFromLogsBtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary)
    foreach ($lbtn in @($logsRefreshBtn, $logsOpenFolderBtn, $logsClearBtn)) {
        $lbtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBg)
        $lbtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBorder)
        $lbtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary)
    }
    foreach ($lcard in @($logsListCard, $logsPrivacyCard)) {
        $lcard.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.CardBg)
        $lcard.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.CardBorder)
    }
    foreach ($lcombo in @($logsSeverityCombo, $logsAccountCombo)) {
        $lcombo.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.InputBg)
        $lcombo.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.InputBorder)
        $lcombo.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary)
    }
    foreach ($pline in $script:LogsPrivacyLines) {
        $pline.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextSecondary)
    }

    # Liquid glass backdrop: real Windows-composed acrylic for the Translucent
    # theme only, torn down when switching to any other theme. Unsupported
    # builds or any failure keep the plain translucent fallback set above.
    $glassActive = $false
    if ($p.Name -eq 'Translucent' -and (Get-GlassSupported)) {
        $glassActive = Enable-GlassBackdrop $window
    } elseif ($script:GlassState.Active) {
        Disable-GlassBackdrop $window
    }
    if ($glassActive) {
        # Keep a light tint over the compositor blur so the wallpaper remains
        # visible through the window and its navigation and dashboard surfaces.
        $window.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.WindowGlassBg)
        $sidebar.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.SidebarGlassBg)
        foreach ($glassCard in @($gdCard, $tbCard, $genCard, $themeCard, $cacheCard, $notifyCard, $bwCard, $diagCard, $helpQuickCard, $helpSecCard, $helpProvCard, $helpPerfCard, $helpAboutCard, $analyticsTransferCard.Card, $overviewCard.Card, $analyticsNetworkCard.Card, $analyticsCacheCard.Card, $storageCard.Card, $resourceCard.Card, $analyticsLandingCard, $analyticsActionBar, $statMounts.Card, $statTransfers.Card, $statCache.Card, $statNetwork.Card, $logsListCard, $logsPrivacyCard)) {
            if ($null -ne $glassCard) {
                $glassCard.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.CardGlassBg)
            }
        }
    }

    foreach ($glassCard in @($lbHeroCard, $lbBwCard, $lbStCard, $weeklyGreetingOverlay)) {
        if ($null -ne $glassCard) {
            $glassCard.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.CardBg)
            $glassCard.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.CardBorder)
        }
    }
    if ($null -ne $lbHeroCard) { $lbHeroCard.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.Accent) }
    if ($null -ne $weeklyGreetingOverlay) { $weeklyGreetingOverlay.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.Accent) }
    if ($null -ne $lbMainTitle) { $lbMainTitle.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary) }
    if ($null -ne $lbSubTitle) { $lbSubTitle.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextSecondary) }
    if ($null -ne $lbAliasLabel) { $lbAliasLabel.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary) }
    if ($null -ne $lbHeroMeta) { $lbHeroMeta.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextSecondary) }
    if ($null -ne $lbBwTitle) { $lbBwTitle.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary) }
    if ($null -ne $lbStTitle) { $lbStTitle.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary) }
    if ($null -ne $lbBwSub) { $lbBwSub.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextSecondary) }
    if ($null -ne $lbStSub) { $lbStSub.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextSecondary) }
    if ($null -ne $lbBwValue) { $lbBwValue.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.Accent) }
    if ($null -ne $lbStValue) { $lbStValue.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.PillConnected) }
    if ($null -ne $wgTitle) { $wgTitle.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary) }
    if ($null -ne $wgSubtitle) { $wgSubtitle.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextSecondary) }
    if ($null -ne $wgBody) { $wgBody.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary) }
    if ($null -ne $optWeeklyGreetingChk) { $optWeeklyGreetingChk.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary) }
    if ($null -ne $optLeaderboardShareChk) { $optLeaderboardShareChk.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary) }
    if ($null -ne $lbSettingsTitle) { $lbSettingsTitle.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary) }
    if ($null -ne $lbAliasLbl) { $lbAliasLbl.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary) }
    if ($null -ne $optLbNote) { $optLbNote.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextSecondary) }
    if ($null -ne $leaderboardDiv) { $leaderboardDiv.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.CardBorder) }
    foreach ($lbbtn in @($lbBackBtn, $lbEditNameBtn, $optLbAliasSaveBtn, $optLbResetStatsBtn, $wgAnBtn)) {
        if ($null -ne $lbbtn) {
            $lbbtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBg)
            $lbbtn.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBorder)
            $lbbtn.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary)
        }
    }
    if ($null -ne $wgLbBtn) { $wgLbBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.Accent) }
    if ($null -ne $lbModeBadge) { $lbModeBadge.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.ButtonBg) }
    if (Get-Command Update-AnalyticsBandwidthCard -ErrorAction SilentlyContinue) { Update-AnalyticsBandwidthCard }

    Update-NavActiveState
}

function Update-NavActiveState {
    $p = $script:Palette
    foreach ($item in @(
        @{ Nav = $navDisksItem; View = 'Disks' },
        @{ Nav = $navOptionsItem; View = 'Options' },
        @{ Nav = $navAnalyticsItem; View = 'Analytics' },
        @{ Nav = $navLeaderboardItem; View = 'Leaderboard' },
        @{ Nav = $navLogsItem; View = 'Logs' },
        @{ Nav = $navHelpItem; View = 'Help' }
    )) {
        if ($script:CurrentView -eq $item.View) {
            $item.Nav.Button.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.NavActiveBg)
            $item.Nav.Icon.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary)
            $item.Nav.Label.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.TextPrimary)
        } else {
            $item.Nav.Button.Background = [System.Windows.Media.Brushes]::Transparent
            $item.Nav.Icon.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.NavInactiveForeground)
            $item.Nav.Label.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.NavInactiveForeground)
        }
    }
}

function Show-DisksView {
    $script:CurrentView = 'Disks'
    $disksView.Visibility = [System.Windows.Visibility]::Visible
    $optionsView.Visibility = [System.Windows.Visibility]::Collapsed
    $helpView.Visibility = [System.Windows.Visibility]::Collapsed
    $analyticsView.Visibility = [System.Windows.Visibility]::Collapsed
    $leaderboardView.Visibility = [System.Windows.Visibility]::Collapsed
    $logsView.Visibility = [System.Windows.Visibility]::Collapsed
    Stop-AnalyticsCollection
    Stop-LogsViewLoad
    $script:AnalyticsStorageLastStarted = [DateTime]::MinValue
    Update-NavActiveState
}

function Start-CacheStatisticsWorker {
    if ($script:CacheStatisticsWorker -or
        -not (Get-Command Start-NSBackgroundOperation -ErrorAction SilentlyContinue)) { return $false }
    try {
        $script:CacheStatisticsWorker = Start-NSBackgroundOperation `
            -ArgumentList @($PSScriptRoot, [string]$script:CacheDirectory) `
            -ScriptBlock {
                param([string]$sourceRoot, [string]$cacheDirectory)
                $ErrorActionPreference = 'Stop'
                try {
                    . (Join-Path $sourceRoot 'services\SettingsManager.ps1')
                    . (Join-Path $sourceRoot 'services\CacheManager.ps1')
                    $stats = Get-DetailedCacheStatistics -CacheDirectory $cacheDirectory
                    return [pscustomobject]@{ Success = $true; Stats = $stats }
                } catch {
                    return [pscustomobject]@{ Success = $false; Stats = $null }
                }
            }
        return $true
    } catch {
        $script:CacheStatisticsWorker = $null
        return $false
    }
}

function Get-CacheStatisticsSnapshot {
    $snapshotAge = ([DateTime]::UtcNow - $script:CacheStatisticsLastCompletedUtc).TotalSeconds
    if ((-not $script:CacheStatisticsSnapshot -or $snapshotAge -ge 30) -and -not $script:CacheStatisticsWorker) {
        [void](Start-CacheStatisticsWorker)
    }
    return $script:CacheStatisticsSnapshot
}

function Complete-CacheStatisticsWorker {
    if (-not $script:CacheStatisticsWorker -or
        -not (Test-NSBackgroundOperationCompleted $script:CacheStatisticsWorker)) { return $false }

    $worker = $script:CacheStatisticsWorker
    $script:CacheStatisticsWorker = $null
    try {
        $completed = Complete-NSBackgroundOperation $worker
        if ($completed.HadErrors -or $completed.Output.Count -eq 0) { return $false }
        $result = $completed.Output[-1]
        if (-not [bool](Get-SafeProperty $result 'Success' $false)) { return $false }
        $stats = Get-SafeProperty $result 'Stats' $null
        if ($null -eq $stats) { return $false }
        $script:CacheStatisticsSnapshot = $stats
        $script:CacheStatisticsLastCompletedUtc = [DateTime]::UtcNow
        if ($script:CurrentView -eq 'Options') { Update-CacheUsageDisplay }
        return $true
    } catch {
        return $false
    }
}

function Update-CacheUsageDisplay {
    [CmdletBinding()]
    param([switch]$Refresh)

    if ($Refresh) {
        $script:CacheStatisticsSnapshot = $null
        $script:CacheStatisticsLastCompletedUtc = [DateTime]::MinValue
    }
    try {
        $stats = Get-CacheStatisticsSnapshot
        if (-not $stats) {
            $cacheUsageLabel.Text = if ($script:CacheStatisticsWorker) { 'Reading cache statistics in the background...' } else { 'Cache statistics will be read in the background.' }
            $cacheUsageLabel.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextSecondary)
            return
        }
        $mbTotal = [Math]::Round($stats.TotalSizeBytes / 1MB, 1)
        $mbInUse = [Math]::Round($stats.InUseBytes / 1MB, 1)
        $gbFree = [Math]::Round($stats.DriveFreeBytes / 1GB, 1)
        $osNotice = if ($stats.IsSystemDrive) { ' (OS Drive Warning)' } else { '' }
        $statsText = "Total: $mbTotal MB ($($stats.TotalFileCount) files) | In use: $mbInUse MB ($($stats.InUseCount) locked) | Free on $($stats.DriveLetter): $gbFree GB$osNotice"
        $cacheUsageLabel.Text = if ($script:OptionsCacheCleanupSummary) {
            "$($script:OptionsCacheCleanupSummary)`n$statsText"
        } else {
            $statsText
        }
        $cacheUsageLabel.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextSecondary)
    } catch { }
}

function Show-OptionsView {
    $script:CurrentView = "Options"
    $disksView.Visibility = [System.Windows.Visibility]::Collapsed
    $optionsView.Visibility = [System.Windows.Visibility]::Visible
    $helpView.Visibility = [System.Windows.Visibility]::Collapsed
    $analyticsView.Visibility = [System.Windows.Visibility]::Collapsed
    $leaderboardView.Visibility = [System.Windows.Visibility]::Collapsed
    $logsView.Visibility = [System.Windows.Visibility]::Collapsed
    Stop-AnalyticsCollection
    Stop-LogsViewLoad
    $script:AnalyticsStorageLastStarted = [DateTime]::MinValue
    Update-NavActiveState

    Update-CacheUsageDisplay
}

function Show-HelpView {
    $script:CurrentView = 'Help'
    $disksView.Visibility = [System.Windows.Visibility]::Collapsed
    $optionsView.Visibility = [System.Windows.Visibility]::Collapsed
    $helpView.Visibility = [System.Windows.Visibility]::Visible
    $analyticsView.Visibility = [System.Windows.Visibility]::Collapsed
    $leaderboardView.Visibility = [System.Windows.Visibility]::Collapsed
    $logsView.Visibility = [System.Windows.Visibility]::Collapsed
    Stop-AnalyticsCollection
    Stop-LogsViewLoad
    $script:AnalyticsStorageLastStarted = [DateTime]::MinValue
    Update-NavActiveState
}

$navDisksItem.Button.Add_Click({ Show-DisksView })
$navOptionsItem.Button.Add_Click({ Show-OptionsView })
$navAnalyticsItem.Button.Add_Click({ Show-AnalyticsView })
$navLeaderboardItem.Button.Add_Click({ Show-LeaderboardView })
$navLogsItem.Button.Add_Click({ Show-LogsView })
$navHelpItem.Button.Add_Click({ Show-HelpView })
$backToDisksBtn.Add_Click({ Show-DisksView })
$backFromAnalyticsBtn.Add_Click({ Show-DisksView })
$backFromLogsBtn.Add_Click({ Show-DisksView })

$logsSeverityCombo.Add_SelectionChanged({ if (-not $script:LogsFilterUpdateInProgress) { Render-LogsViewContent } })
$logsAccountCombo.Add_SelectionChanged({ if (-not $script:LogsFilterUpdateInProgress) { Render-LogsViewContent } })
$logsSearchBox.Add_TextChanged({
    $script:LogsSearchText = [string]$logsSearchBox.Text
    Render-LogsViewContent
})

function Clear-NSCloudLogsFolder {
    Stop-LogsViewLoad
    try {
        $logDir = Join-Path $env:LOCALAPPDATA 'NSCloudDrive\logs'
        if (Test-Path -LiteralPath $logDir) {
            foreach ($name in @('application.jsonl', 'application.jsonl.1', 'startup-restore.jsonl', 'startup-restore.jsonl.1')) {
                $path = Join-Path $logDir $name
                if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Force -ErrorAction Stop }
            }
        }
    } catch {
        $message = Format-SanitizedDiagnosticMessage ([string]$_.Exception.Message)
        $logsStatusLine.Text = 'Could not clear the logs.'
        $logsTextBox.Text = "Unable to clear logs: $message"
        return
    }
    $script:LogsPageOffset = 0
    Update-LogsViewContent
}

$logsRefreshBtn.Add_Click({
    $script:LogsPageOffset = 0
    Update-LogsViewContent
})
$logsOlderBtn.Add_Click({
    if (-not $script:LogsHasOlderEntries) { return }
    $script:LogsPageOffset += $script:LogsPageSize
    Update-LogsViewContent
})
$logsNewerBtn.Add_Click({
    if ($script:LogsPageOffset -le 0) { return }
    $script:LogsPageOffset = [Math]::Max(0, ($script:LogsPageOffset - $script:LogsPageSize))
    Update-LogsViewContent
})
$logsClearBtn.Add_Click({ Clear-NSCloudLogsFolder })
$logsOpenFolderBtn.Add_Click({
    try {
        $logDir = Join-Path $env:LOCALAPPDATA 'NSCloudDrive\logs'
        if (-not (Test-Path -LiteralPath $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
        Start-Process -FilePath 'explorer.exe' -ArgumentList "`"$logDir`""
    } catch { }
})

# Use a theme-aware button template so disabled controls keep their themed surface
# instead of reverting to the Windows default white/gray face.
$buttonStyleXaml = @'
<Style xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" TargetType="Button">
  <Setter Property="SnapsToDevicePixels" Value="True" />
  <Setter Property="Template">
    <Setter.Value>
      <ControlTemplate TargetType="Button">
        <Border x:Name="Chrome"
                Background="{TemplateBinding Background}"
                BorderBrush="{TemplateBinding BorderBrush}"
                BorderThickness="{TemplateBinding BorderThickness}"
                CornerRadius="6"
                Padding="{TemplateBinding Padding}">
          <ContentPresenter HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}"
                            VerticalAlignment="{TemplateBinding VerticalContentAlignment}"
                            RecognizesAccessKey="True" />
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True">
            <Setter TargetName="Chrome" Property="Opacity" Value="0.92" />
          </Trigger>
          <Trigger Property="IsPressed" Value="True">
            <Setter TargetName="Chrome" Property="Opacity" Value="0.78" />
          </Trigger>
          <Trigger Property="IsEnabled" Value="False">
            <Setter TargetName="Chrome" Property="Opacity" Value="0.55" />
          </Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate>
    </Setter.Value>
  </Setter>
</Style>
'@
$buttonStyle = [System.Windows.Markup.XamlReader]::Parse($buttonStyleXaml)
$window.Resources.Add([System.Windows.Controls.Button], $buttonStyle)

# Apply active theme immediately
Apply-UITheme $script:Settings.Theme

# ==============================================================================
# UI STATE SYNCHRONIZER
# ==============================================================================
function Ensure-UiDriveStatusShape([object]$Status) {
    if ($null -eq $Status) { return $null }
    $defaults = [ordered]@{
        IsMounted = $false
        ProcessRunning = $false
        DriveLetter = ''
        DriveRoot = ''
        IsReadOnly = $null
        ProcessId = $null
        MountState = $null
    }
    if ($Status -is [System.Collections.IDictionary]) {
        foreach ($key in $defaults.Keys) {
            if (-not $Status.Contains($key)) { $Status[$key] = $defaults[$key] }
        }
        return $Status
    }

    $normalized = [ordered]@{}
    foreach ($property in $Status.PSObject.Properties) {
        $normalized[$property.Name] = Get-SafeProperty $Status $property.Name $null
    }
    foreach ($key in $defaults.Keys) {
        if (-not $normalized.Contains($key)) { $normalized[$key] = $defaults[$key] }
    }
    return $normalized
}

function Get-CachedUiDriveStatus([string]$ProviderId, [string]$AccountId = '', [string]$DriveLetter = '') {
    if (-not [string]::IsNullOrWhiteSpace($AccountId) -and $script:AccountMountStates.ContainsKey($AccountId)) {
        $mountState = $script:AccountMountStates[$AccountId]
        if ($mountState -and $mountState.State -eq 'Mounting') {
            $letter = if ($DriveLetter) { $DriveLetter } else { [string]$mountState.DriveLetter }
            return [ordered]@{ IsMounted = $false; ProcessRunning = $false; DriveLetter = $letter; DriveRoot = "$letter`:\"; IsReadOnly = $false; ProcessId = $null; MountState = $mountState }
        }
        if ($mountState -and $mountState.State -in @('Error', 'AuthRequired')) {
            $snapshot = $script:ProviderStatusSnapshot
            $accountStatuses = Get-SafeProperty $snapshot 'AccountStatuses' $null
            if ($accountStatuses -and $accountStatuses.ContainsKey($AccountId)) {
                $liveStatus = Ensure-UiDriveStatusShape $accountStatuses[$AccountId]
                $reportedAccountId = [string](Get-SafeProperty $liveStatus 'AccountId' '')
                $reportedLetter = ([string]$liveStatus.DriveLetter).TrimEnd(':').TrimEnd('\')
                $expectedLetter = if ($DriveLetter) { ([string]$DriveLetter).TrimEnd(':').TrimEnd('\') } else { ([string]$mountState.DriveLetter).TrimEnd(':').TrimEnd('\') }
                $statusMatchesAccount = (-not $reportedAccountId -or [string]::Equals($reportedAccountId, $AccountId, [System.StringComparison]::OrdinalIgnoreCase)) -and
                    (-not $expectedLetter -or -not $reportedLetter -or [string]::Equals($expectedLetter, $reportedLetter, [System.StringComparison]::OrdinalIgnoreCase))
                if ($liveStatus.ProcessRunning -and $liveStatus.IsMounted -and $statusMatchesAccount) {
                    $liveStatus['MountState'] = $mountState
                    return $liveStatus
                }
            }
            $letter = if ($DriveLetter) { $DriveLetter } else { [string]$mountState.DriveLetter }
            return [ordered]@{ IsMounted = $false; ProcessRunning = $false; DriveLetter = $letter; DriveRoot = "$letter`:\"; IsReadOnly = $false; ProcessId = $null; MountState = $mountState }
        }
    }
    if ([string]::IsNullOrWhiteSpace($AccountId)) {
        $providerKey = ([string]$ProviderId).ToLowerInvariant()
        if ($script:LegacyMountStates.ContainsKey($providerKey)) {
            $legacyState = $script:LegacyMountStates[$providerKey]
            if ($legacyState -and $legacyState.State -eq 'Mounting') {
                $letter = if ($DriveLetter) { $DriveLetter } else { [string]$legacyState.DriveLetter }
                return [ordered]@{ IsMounted = $false; ProcessRunning = $false; DriveLetter = $letter; DriveRoot = "$letter`:\"; IsReadOnly = $false; ProcessId = $null; MountState = $legacyState }
            }
            if ($legacyState -and $legacyState.State -eq 'Disconnecting') {
                $snapshot = $script:ProviderStatusSnapshot
                $cachedStatus = if ($providerKey -eq 'gdrive' -and $snapshot) { $snapshot.GoogleStatus } elseif ($providerKey -eq 'terabox' -and $snapshot) { $snapshot.TeraBoxStatus } else { $null }
                $letter = if ($DriveLetter) { $DriveLetter } elseif ($legacyState.DriveLetter) { [string]$legacyState.DriveLetter } else { [string](Get-PreferredDriveLetter $providerKey) }
                return [ordered]@{
                    IsMounted = [bool](Get-SafeProperty $cachedStatus 'IsMounted' $false)
                    ProcessRunning = [bool](Get-SafeProperty $cachedStatus 'ProcessRunning' $false)
                    DriveLetter = $letter
                    DriveRoot = "$letter`:\"
                    IsReadOnly = [bool](Get-SafeProperty $cachedStatus 'IsReadOnly' $false)
                    ProcessId = Get-SafeProperty $cachedStatus 'ProcessId' $null
                    MountState = $legacyState
                }
            }
            if ($legacyState -and $legacyState.State -in @('Error', 'AuthRequired')) {
                $snapshot = $script:ProviderStatusSnapshot
                $cachedStatus = if ($providerKey -eq 'gdrive' -and $snapshot) { $snapshot.GoogleStatus } elseif ($providerKey -eq 'terabox' -and $snapshot) { $snapshot.TeraBoxStatus } else { $null }
                $liveStatus = Ensure-UiDriveStatusShape $cachedStatus
                if ($liveStatus -and $liveStatus.ProcessRunning -and $liveStatus.IsMounted) {
                    $liveStatus['MountState'] = $legacyState
                    return $liveStatus
                }
            }
        }
    }
    $snapshot = $script:ProviderStatusSnapshot
    if ($snapshot) {
        $accountStatuses = Get-SafeProperty $snapshot 'AccountStatuses' $null
        if (-not [string]::IsNullOrWhiteSpace($AccountId) -and $accountStatuses -and $accountStatuses.ContainsKey($AccountId)) {
            $accountStatus = Ensure-UiDriveStatusShape $accountStatuses[$AccountId]
            $reportedAccountId = [string](Get-SafeProperty $accountStatus 'AccountId' '')
            $reportedLetter = ([string]$accountStatus.DriveLetter).TrimEnd(':').TrimEnd('\')
            $expectedLetter = ([string]$DriveLetter).TrimEnd(':').TrimEnd('\')
            if (($reportedAccountId -and -not [string]::Equals($reportedAccountId, $AccountId, [System.StringComparison]::OrdinalIgnoreCase)) -or
                ($expectedLetter -and $reportedLetter -and -not [string]::Equals($expectedLetter, $reportedLetter, [System.StringComparison]::OrdinalIgnoreCase))) {
                $unmappedLetter = if ($expectedLetter) { $expectedLetter } else { $reportedLetter }
                return [ordered]@{
                    IsMounted = $false
                    ProcessRunning = $false
                    DriveLetter = $unmappedLetter
                    DriveRoot = if ($unmappedLetter) { "$unmappedLetter`:\" } else { '' }
                    IsReadOnly = $false
                    ProcessId = $null
                    MountState = $accountStatus.MountState
                }
            }
            return $accountStatus
        }
        if (-not [string]::IsNullOrWhiteSpace($AccountId)) {
            $savedAccount = Get-CloudAccount -AccountId $AccountId
            $letter = if ($DriveLetter) { ([string]$DriveLetter).TrimEnd(':').TrimEnd('\') } elseif ($savedAccount) { ([string]$savedAccount.DriveLetter).TrimEnd(':').TrimEnd('\') } else { '' }
            return [ordered]@{
                IsMounted = $false
                ProcessRunning = $false
                DriveLetter = $letter
                DriveRoot = if ($letter) { "$letter`:\" } else { '' }
                IsReadOnly = $false
                ProcessId = $null
                MountState = $null
            }
        }
        $statusProperty = if ($ProviderId -eq 'gdrive') { 'GoogleStatus' } elseif ($ProviderId -eq 'terabox') { 'TeraBoxStatus' } else { '' }
        $providerStatus = if ($statusProperty) { Get-SafeProperty $snapshot $statusProperty $null } else { $null }
        if ($providerStatus) { return (Ensure-UiDriveStatusShape $providerStatus) }
    }

    $savedAccount = if (-not [string]::IsNullOrWhiteSpace($AccountId)) { Get-CloudAccount -AccountId $AccountId } else { $null }
    $letter = if ($DriveLetter) {
        $DriveLetter
    } elseif ($savedAccount) {
        [string]$savedAccount.DriveLetter
    } elseif (-not [string]::IsNullOrWhiteSpace($AccountId)) {
        ''
    } elseif ($ProviderId -eq 'gdrive') {
        $script:GDriveLetter
    } else {
        $script:TeraBoxLetter
    }
    $driveRoot = if ($letter) { "$letter`:\" } else { '' }
    return [ordered]@{ IsMounted = $false; ProcessRunning = $false; DriveLetter = $letter; DriveRoot = $driveRoot; IsReadOnly = $false; ProcessId = $null; MountState = $null }
}

function Start-ScopedDriveDisconnect(
    [string]$ProviderId,
    [string]$DriveLetter,
    [string]$AccountId = '',
    [switch]$RemoveAccount,
    [switch]$RemoveLegacySession,
    [switch]$ReconnectAfterSuccess
) {
    if ($script:StartupAutoMountPending -or $script:StartupAutoMountWorker -or $script:ReconnectWorker) {
        return $false
    }
    $key = if ($AccountId) { $AccountId } else { "__legacy_${ProviderId}_$($DriveLetter.TrimEnd(':'))" }
    if ($script:DriveDisconnectWorkers.ContainsKey($key)) { return $false }

    $cleanLetter = ([string]$DriveLetter).ToUpperInvariant().TrimEnd(':').TrimEnd('\')
    $account = if ($AccountId) { Get-CloudAccount -AccountId $AccountId } else { $null }
    $accountCacheDirectory = if ($account -and $account.CacheDirectory) { [string]$account.CacheDirectory } else { [string]$script:CacheDirectory }
    if ($AccountId) {
        $script:AccountMountStates[$AccountId] = [ordered]@{
            State = 'Disconnecting'; Stage = 'Stopping selected drive'
            Error = $null; DriveLetter = $cleanLetter; StartedAt = [DateTime]::UtcNow
            UpdatedAt = [DateTime]::UtcNow
        }
    } else {
        $script:LegacyMountStates[$ProviderId.ToLowerInvariant()] = [ordered]@{
            State = 'Disconnecting'; Stage = 'Stopping selected drive'
            Error = $null; DriveLetter = $cleanLetter; StartedAt = [DateTime]::UtcNow
            UpdatedAt = [DateTime]::UtcNow
        }
    }

    try {
        $operation = Start-NSBackgroundOperation -ArgumentList @($PSScriptRoot, $ProviderId, $AccountId, $cleanLetter) -ScriptBlock {
            param([string]$sourceRoot, [string]$providerId, [string]$accountId, [string]$driveLetter)
            $ErrorActionPreference = 'Stop'
            . (Join-Path $sourceRoot 'services\VirtualDriveManager.ps1')
            $stop = Stop-VirtualDriveMount -ProviderId $providerId -AccountId $accountId -DriveLetter $driveLetter
            if (-not $stop.Success -or -not $stop.Verified) {
                throw [System.InvalidOperationException]::new([string]$stop.Message)
            }
            $status = Get-VirtualDriveStatus -ProviderId $providerId -AccountId $accountId -DriveLetter $driveLetter
            if ($status.ProcessRunning -or $status.IsMounted) {
                throw [System.InvalidOperationException]::new("The selected drive $driveLetter`: remains mounted.")
            }
            return [pscustomobject]@{
                Verified = $true
                ProviderId = $providerId
                AccountId = $accountId
                DriveLetter = $driveLetter
                Status = $status
                Message = [string]$stop.Message
            }
        }
        $script:DriveDisconnectWorkers[$key] = [pscustomobject]@{
            Operation = $operation
            ProviderId = $ProviderId
            AccountId = $AccountId
            DriveLetter = $cleanLetter
            CacheDirectory = $accountCacheDirectory
            RemoveAccount = [bool]$RemoveAccount
            RemoveLegacySession = [bool]$RemoveLegacySession
            ReconnectAfterSuccess = [bool]$ReconnectAfterSuccess
        }
        return $true
    } catch {
        $message = Format-SanitizedDiagnosticMessage ([string]$_.Exception.Message)
        if ($AccountId) {
            $script:AccountMountStates[$AccountId] = [ordered]@{
                State = 'Error'; Stage = 'Disconnect could not start'
                Error = $message; DriveLetter = $cleanLetter; StartedAt = $null
                UpdatedAt = [DateTime]::UtcNow
            }
        } else {
            $script:LegacyMountStates[$ProviderId.ToLowerInvariant()] = [ordered]@{
                State = 'Error'; Stage = 'Disconnect could not start'
                Error = $message; DriveLetter = $cleanLetter; StartedAt = $null
                UpdatedAt = [DateTime]::UtcNow
            }
        }
        return $false
    }
}

function Complete-AvailableDriveDisconnectWorkers {
    foreach ($key in @($script:DriveDisconnectWorkers.Keys)) {
        $request = $script:DriveDisconnectWorkers[$key]
        if (-not $request -or -not (Test-NSBackgroundOperationCompleted $request.Operation)) { continue }
        $script:DriveDisconnectWorkers.Remove($key)
        $errorMessage = $null
        $result = $null
        try {
            $completed = Complete-NSBackgroundOperation $request.Operation
            if ($completed.HadErrors) {
                $errorMessage = if ($completed.Errors.Count -gt 0) {
                    Format-SanitizedDiagnosticMessage ([string]$completed.Errors[0].Exception.Message)
                } else { 'The disconnect worker failed.' }
            } elseif ($completed.Output.Count -gt 0) {
                $result = $completed.Output[-1]
                if (-not (Get-SafeProperty $result 'Verified' $false)) {
                    $errorMessage = 'Windows did not verify that the selected drive disconnected.'
                }
            } else {
                $errorMessage = 'The disconnect worker returned no verification result.'
            }
        } catch {
            $errorMessage = Format-SanitizedDiagnosticMessage ([string]$_.Exception.Message)
        }

        if ($errorMessage) {
            if ($request.AccountId) {
                $script:AccountMountStates[$request.AccountId] = [ordered]@{
                    State = 'Error'; Stage = 'Disconnect failed'; Error = $errorMessage
                    DriveLetter = $request.DriveLetter; StartedAt = $null
                    UpdatedAt = [DateTime]::UtcNow
                }
            } else {
                $script:LegacyMountStates[$request.ProviderId.ToLowerInvariant()] = [ordered]@{
                    State = 'Error'; Stage = 'Disconnect failed'; Error = $errorMessage
                    DriveLetter = $request.DriveLetter; StartedAt = $null
                    UpdatedAt = [DateTime]::UtcNow
                }
            }
            try {
                Write-NSCloudLog -Severity 'Error' -Provider $request.ProviderId -AccountId $request.AccountId `
                    -Operation 'disconnect' -Message $errorMessage -Recovered $false
            } catch { }
            [System.Windows.MessageBox]::Show($errorMessage, 'Disconnect failed', [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Warning) | Out-Null
            Update-AllUIState
            continue
        }

        $snapshot = $script:ProviderStatusSnapshot
        if ($request.AccountId) {
            $script:AccountMountStates[$request.AccountId] = [ordered]@{
                State = 'Disconnected'; Stage = 'Drive removal verified'; Error = $null
                DriveLetter = $request.DriveLetter; StartedAt = $null
                UpdatedAt = [DateTime]::UtcNow
            }
            $accountStatuses = Get-SafeProperty $snapshot 'AccountStatuses' $null
            if ($accountStatuses -and $accountStatuses.ContainsKey($request.AccountId)) {
                $accountStatuses[$request.AccountId] = $result.Status
            }
            Remove-ProviderExplorerIcon -ProviderId $request.ProviderId -DriveLetter $request.DriveLetter
        } else {
            $script:LegacyMountStates[$request.ProviderId.ToLowerInvariant()] = [ordered]@{
                State = 'Disconnected'; Stage = 'Drive removal verified'; Error = $null
                DriveLetter = $request.DriveLetter; StartedAt = $null
                UpdatedAt = [DateTime]::UtcNow
            }
            if ($snapshot) {
                if ($request.ProviderId -eq 'gdrive' -and $snapshot.PSObject.Properties['GoogleStatus']) { $snapshot.GoogleStatus = $result.Status }
                elseif ($request.ProviderId -eq 'terabox' -and $snapshot.PSObject.Properties['TeraBoxStatus']) { $snapshot.TeraBoxStatus = $result.Status }
            }
            Remove-ProviderExplorerIcon -ProviderId $request.ProviderId -DriveLetter $request.DriveLetter
        }

        if ($request.RemoveAccount) {
            try {
                if (-not (Remove-CloudAccount -AccountId $request.AccountId)) {
                    throw 'The saved account could not be removed after its drive disconnected.'
                }
                Remove-CloudProviderSession -ProviderId $request.ProviderId -AccountId $request.AccountId
                # Cache eviction verifies staged data and mount ownership.
                if ($request.ProviderId -eq 'terabox') {
                    Remove-Item -LiteralPath (Get-TeraBoxBridgeHomeDirectory -AccountId $request.AccountId) -Recurse -Force -ErrorAction SilentlyContinue
                }
                Remove-Item -LiteralPath (Join-Path (Join-Path $env:LOCALAPPDATA 'NSCloudDrive\webview2-profile') $request.AccountId) -Recurse -Force -ErrorAction SilentlyContinue
                foreach ($logName in @("rclone-$($request.AccountId).log", "rclone-$($request.AccountId).1.log")) {
                    Remove-Item -LiteralPath (Join-Path (Join-Path $env:LOCALAPPDATA 'NSCloudDrive\logs') $logName) -Force -ErrorAction SilentlyContinue
                }
                $script:AccountMountStates.Remove($request.AccountId)
            } catch {
                $message = Format-SanitizedDiagnosticMessage ([string]$_.Exception.Message)
                [System.Windows.MessageBox]::Show($message, 'Account removal failed', [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Warning) | Out-Null
            }
        } elseif ($request.RemoveLegacySession) {
            try {
                if ($request.ProviderId -eq 'gdrive') { Remove-GoogleDriveSession }
                elseif ($request.ProviderId -eq 'terabox') { Remove-TeraBoxSession }
            } catch {
                $message = Format-SanitizedDiagnosticMessage ([string]$_.Exception.Message)
                [System.Windows.MessageBox]::Show($message, 'Account removal failed', [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Warning) | Out-Null
            }
        }

        try {
            Write-NSCloudLog -Severity 'Info' -Provider $request.ProviderId -AccountId $request.AccountId `
                -Operation 'disconnect' -Message "Verified disconnect of $($request.DriveLetter):." -Recovered $true
        } catch { }
        $script:LastProviderStatusCheck = [DateTime]::MinValue
        if ($request.ReconnectAfterSuccess -and $request.AccountId) {
            Invoke-AutoReconnectWatchdog -AccountId $request.AccountId
        }
        Update-AllUIState
    }
}

function Start-ProviderStatusRefreshWorker {
    if ($script:ProviderStatusWorker) { return }
    if ($script:StartupAutoMountPending -or $script:StartupAutoMountWorker) { return }

    $script:ProviderStatusWorker = Start-NSBackgroundOperation -ArgumentList @($PSScriptRoot) -ScriptBlock {
        param([string]$sourceRoot)
        $ErrorActionPreference = 'Stop'
        . (Join-Path $sourceRoot 'models\ConnectionState.ps1')
        . (Join-Path $sourceRoot 'providers\GoogleDriveProvider.ps1')
        . (Join-Path $sourceRoot 'providers\TeraBoxProvider.ps1')
        . (Join-Path $sourceRoot 'services\VirtualDriveManager.ps1')

        $googleCheck = try { Test-GoogleDriveBackendSession } catch {
            [ordered]@{ IsValid = $false; State = 'Error'; Error = (Format-SanitizedDiagnosticMessage $_.Exception.Message); UserInfo = $null }
        }
        $googleStatus = Get-VirtualDriveStatus -ProviderId 'gdrive'
        $teraBoxCheck = try { Test-TeraBoxBackendSession } catch {
            [ordered]@{ IsValid = $false; State = 'Error'; Error = (Format-SanitizedDiagnosticMessage $_.Exception.Message); UserInfo = $null }
        }
        $teraBoxStatus = Get-VirtualDriveStatus -ProviderId 'terabox'
        $accountStatuses = @{}
        foreach ($account in @(Get-CloudAccounts)) {
            try {
                $accountStatuses[[string]$account.Id] = Get-VirtualDriveStatus -AccountId $account.Id -ProviderId $account.ProviderId
            } catch { }
        }

        [pscustomobject]@{
            GoogleCheck = $googleCheck
            GoogleStatus = $googleStatus
            TeraBoxCheck = $teraBoxCheck
            TeraBoxStatus = $teraBoxStatus
            AccountStatuses = $accountStatuses
            CheckedAt = [DateTime]::UtcNow
        }
    }
}

function Invoke-NSExitCacheCleanup {
    try {
        if (-not (Get-Command 'Invoke-ShutdownCacheCleanup' -ErrorAction SilentlyContinue)) { return }
        $baseCacheDir = if ($script:CacheDirectory) { [string]$script:CacheDirectory } else { Get-CacheDefaultDirectory }
        if ([string]::IsNullOrWhiteSpace($baseCacheDir)) { return }
        $targets = @(Get-ManagedCacheRecoveryTargets -CacheDirectory $baseCacheDir)
        $cleanupResult = Invoke-ShutdownCacheCleanup -CacheDirectory $baseCacheDir -MountCacheDirectories $targets
        if ($cleanupResult -and $cleanupResult.Errors -and $cleanupResult.Errors.Count -gt 0) {
            foreach ($errMsg in @($cleanupResult.Errors)) {
                Write-NSCloudLog -Severity 'Warning' -Operation 'shutdown-cache-cleanup' -Message ([string]$errMsg)
            }
        }
    } catch {
        try {
            Write-NSCloudLog -Severity 'Warning' -Operation 'shutdown-cache-cleanup' -Message ([string]$_.Exception.Message)
        } catch { }
    }
}

function Start-StartupCacheRecoveryWorker {
    if ($script:StartupCacheRecoveryWorker) { return }

    $script:StartupCacheRecoveryWorker = Start-NSBackgroundOperation -ArgumentList @($PSScriptRoot, $script:CacheDirectory) -ScriptBlock {
        param([string]$sourceRoot, [string]$cacheDirectory)
        $ErrorActionPreference = 'Stop'
        . (Join-Path $sourceRoot 'services\SettingsManager.ps1')
        . (Join-Path $sourceRoot 'services\VirtualDriveManager.ps1')
        . (Join-Path $sourceRoot 'services\CacheManager.ps1')
        $targets = @(Get-ManagedCacheRecoveryTargets -CacheDirectory $cacheDirectory)
        $recovery = Invoke-StartupCacheRecovery -CacheDirectory $cacheDirectory -MountCacheDirectories $targets -CleanSettledVfs
        [pscustomobject]@{ Success = ($recovery.Errors.Count -eq 0); Result = $recovery }
    }
}

function Start-InactivityCacheEvictionWorker {
    if ($script:InactivityCacheEvictionWorker -or
        -not (Get-Command Start-NSBackgroundOperation -ErrorAction SilentlyContinue)) { return $false }
    try {
        $script:InactivityCacheEvictionWorker = Start-NSBackgroundOperation -ArgumentList @($PSScriptRoot, [string]$script:CacheDirectory) -ScriptBlock {
            param([string]$sourceRoot, [string]$cacheDirectory)
            $ErrorActionPreference = 'Stop'
            . (Join-Path $sourceRoot 'services\SettingsManager.ps1')
            . (Join-Path $sourceRoot 'services\VirtualDriveManager.ps1')
            . (Join-Path $sourceRoot 'services\CacheManager.ps1')
            Invoke-InactivityCacheEviction -CacheDirectory $cacheDirectory
        }
        return $true
    } catch {
        return $false
    }
}

function Start-PendingVfsRecoveryScanWorker {
    param(
        [string[]]$ActiveCachePaths = @(),
        [bool]$ActiveCacheOwnershipKnown = $false
    )

    if ($script:PendingVfsRecoveryScanWorker -or $script:StartupAutoMountPending -or $script:StartupAutoMountWorker -or $script:ReconnectWorker) { return $false }
    if (($script:LegacyMountWorkers -and $script:LegacyMountWorkers.Count -gt 0) -or
        ($script:DriveDisconnectWorkers -and $script:DriveDisconnectWorkers.Count -gt 0) -or
        ($script:PendingManualMountAccountIds -and $script:PendingManualMountAccountIds.Count -gt 0)) { return $false }
    if (-not (Get-Command Start-NSBackgroundOperation -ErrorAction SilentlyContinue)) { return $false }
    try {
        $arguments = [object[]]::new(4)
        $arguments[0] = $PSScriptRoot
        $arguments[1] = [string]$script:CacheDirectory
        $arguments[2] = [string[]]@($ActiveCachePaths | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) })
        $arguments[3] = [bool]$ActiveCacheOwnershipKnown
        $script:PendingVfsRecoveryScanWorker = Start-NSBackgroundOperation -ArgumentList $arguments -ScriptBlock {
            param([string]$sourceRoot, [string]$cacheDirectory, [string[]]$activeCachePaths, [bool]$activeCacheOwnershipKnown)
            $ErrorActionPreference = 'Stop'
            try {
                . (Join-Path $sourceRoot 'services\VirtualDriveManager.ps1')
                $stagedFiles = @(Get-VirtualDrivePendingUploads -CacheDirectory $cacheDirectory -ActiveCachePaths $activeCachePaths -ActiveCacheOwnershipKnown:$activeCacheOwnershipKnown)
                return [pscustomobject]@{ Success = $true; Files = @($stagedFiles); Error = ''; CompletedUtc = [DateTime]::UtcNow }
            } catch {
                return [pscustomobject]@{ Success = $false; Files = @(); Error = 'The staged cache scan could not be completed.'; CompletedUtc = [DateTime]::UtcNow }
            }
        }
        $script:LastPendingVfsScanUtc = [DateTime]::UtcNow
        return $true
    } catch {
        $script:PendingVfsRecoveryScanFailed = $true
        $script:LastPendingVfsScanUtc = [DateTime]::UtcNow
        return $false
    }
}

function Start-SelectedStagedCacheLinkWorker {
    [CmdletBinding()]
    param([object[]]$Candidates = @())

    if ($script:SelectedStagedCacheLinkWorker -or $script:TransferQueueStateUnavailable -or
        -not $script:CloudTransferQueue -or $Candidates.Count -eq 0 -or
        -not (Get-Command Start-NSBackgroundOperation -ErrorAction SilentlyContinue)) { return $false }
    if (([DateTime]::UtcNow - $script:LastSelectedStagedCacheLinkAttemptUtc).TotalSeconds -lt 30) { return $false }

    $jobs = [System.Collections.Generic.List[object]]::new()
    foreach ($job in @($script:CloudTransferQueue)) {
        if ([bool](Get-CloudTransferFieldValue $job 'RecoveredFromVfsCache') -or
            [string](Get-CloudTransferFieldValue $job 'Origin') -ne 'UserDrop' -or
            [string](Get-CloudTransferFieldValue $job 'OperationType') -ne 'Upload') { continue }
        $jobs.Add([ordered]@{
            QueueId = [string](Get-CloudTransferFieldValue $job 'QueueId')
            Origin = [string](Get-CloudTransferFieldValue $job 'Origin')
            OperationType = [string](Get-CloudTransferFieldValue $job 'OperationType')
            Status = [string](Get-CloudTransferFieldValue $job 'Status')
            SourcePath = [string](Get-CloudTransferFieldValue $job 'SourcePath')
            SourceLastWriteUtc = [string](Get-CloudTransferFieldValue $job 'SourceLastWriteUtc')
            FileSizeBytes = [int64](Get-CloudTransferFieldValue $job 'FileSizeBytes' -1L)
            DestinationAccountId = [string](Get-CloudTransferFieldValue $job 'DestinationAccountId')
            DestinationProvider = [string](Get-CloudTransferFieldValue $job 'DestinationProvider')
            DestinationFilePath = [string](Get-CloudTransferFieldValue $job 'DestinationFilePath')
            RecoveredFromVfsCache = $false
        })
    }
    if ($jobs.Count -eq 0) { return $false }

    $candidateSnapshots = [System.Collections.Generic.List[object]]::new()
    foreach ($candidate in @($Candidates)) {
        $candidateSnapshots.Add([pscustomobject]@{
            Path = [string](Get-CloudTransferFieldValue $candidate 'Path')
            RelativePath = [string](Get-CloudTransferFieldValue $candidate 'RelativePath')
            AccountId = [string](Get-CloudTransferFieldValue $candidate 'AccountId')
            ProviderId = [string](Get-CloudTransferFieldValue $candidate 'ProviderId')
            Length = [int64](Get-CloudTransferFieldValue $candidate 'Length' -1L)
            LastWriteTimeUtc = Get-CloudTransferFieldValue $candidate 'LastWriteTimeUtc' $null
            IsOutsideActiveCache = [bool](Get-CloudTransferFieldValue $candidate 'IsOutsideActiveCache')
            HasStagedPathConflict = [bool](Get-CloudTransferFieldValue $candidate 'HasStagedPathConflict')
            State = [string](Get-CloudTransferFieldValue $candidate 'State')
        })
    }

    try {
        $script:SelectedStagedCacheLinkWorker = Start-NSBackgroundOperation `
            -ArgumentList @($PSScriptRoot, [object[]]$jobs.ToArray(), [object[]]$candidateSnapshots.ToArray()) `
            -ScriptBlock {
                param([string]$sourceRoot, [object[]]$jobs, [object[]]$candidates)
                $ErrorActionPreference = 'Stop'
                try {
                    # The link planner uses normalized paths and reparse-point checks
                    # supplied by VirtualDriveManager in this isolated runspace.
                    . (Join-Path $sourceRoot 'services\VirtualDriveManager.ps1')
                    . (Join-Path $sourceRoot 'services\CloudTransferManager.ps1')
                    $plans = @(Get-CloudTransferStagedCacheLinkPlans -Jobs $jobs -Candidates $candidates)
                    return [pscustomobject]@{ Success = $true; Plans = @($plans); Error = '' }
                } catch {
                    return [pscustomobject]@{ Success = $false; Plans = @(); Error = 'The selected staging revisions could not be verified.' }
                }
            }
        $script:LastSelectedStagedCacheLinkAttemptUtc = [DateTime]::UtcNow
        return $true
    } catch {
        return $false
    }
}

function Complete-SelectedStagedCacheLinkWorker {
    if (-not $script:SelectedStagedCacheLinkWorker -or
        -not (Test-NSBackgroundOperationCompleted $script:SelectedStagedCacheLinkWorker)) { return 0 }

    $worker = $script:SelectedStagedCacheLinkWorker
    $script:SelectedStagedCacheLinkWorker = $null
    $linkedCount = 0
    try {
        $completed = Complete-NSBackgroundOperation $worker
        if ($completed.HadErrors -or $completed.Output.Count -eq 0) { return 0 }
        $result = $completed.Output[-1]
        if (-not [bool](Get-SafeProperty $result 'Success' $false)) {
            $message = [string](Get-SafeProperty $result 'Error' '')
            if ($message) { try { Write-NSCloudLog -Severity 'Warning' -Operation 'staged-cache-link' -Message $message } catch { } }
            return 0
        }

        foreach ($plan in @(Get-SafeProperty $result 'Plans' @())) {
            $queueId = [string](Get-SafeProperty $plan 'QueueId' '')
            $job = @($script:CloudTransferQueue | Where-Object { [string](Get-CloudTransferFieldValue $_ 'QueueId') -eq $queueId } | Select-Object -First 1)
            if ($job.Count -eq 0) { continue }
            $candidatePath = [string](Get-SafeProperty $plan 'CandidatePath' '')
            $candidate = @($script:CachedPendingVfsFiles | Where-Object { [string](Get-CloudTransferFieldValue $_ 'Path') -eq $candidatePath } | Select-Object -First 1)
            if ($candidate.Count -eq 0) { continue }
            $linked = Set-CloudTransferStagedCacheCleanupLink `
                -Job $job[0] `
                -Candidates $candidate `
                -DestinationAccountId ([string](Get-SafeProperty $plan 'DestinationAccountId' '')) `
                -DestinationProviderId ([string](Get-SafeProperty $plan 'DestinationProvider' '')) `
                -DestinationRelativePath ([string](Get-SafeProperty $plan 'DestinationRelativePath' '')) `
                -ExpectedSizeBytes ([int64](Get-SafeProperty $plan 'ExpectedSizeBytes' -1L)) `
                -ExpectedSha256 ([string](Get-SafeProperty $plan 'ExpectedSha256' ''))
            if ($linked) { $linkedCount++ }
        }
        if ($linkedCount -gt 0) {
            Save-DurableTransferQueue | Out-Null
            try { Write-NSCloudLog -Severity 'Info' -Operation 'staged-vfs-cleanup-link' -Message "Linked $linkedCount explicitly selected upload job(s) to SHA-256 verified staged cache revisions." } catch { }
        }
        return $linkedCount
    } catch {
        try { Write-NSCloudLog -Severity 'Warning' -Operation 'staged-cache-link' -Message 'Selected staging cleanup linkage could not be applied safely.' } catch { }
        return 0
    }
}

function Complete-PendingVfsRecoveryScanWorker {
    if (-not $script:PendingVfsRecoveryScanWorker -or
        -not (Test-NSBackgroundOperationCompleted $script:PendingVfsRecoveryScanWorker)) { return $false }

    $worker = $script:PendingVfsRecoveryScanWorker
    $script:PendingVfsRecoveryScanWorker = $null
    try {
        $completed = Complete-NSBackgroundOperation $worker
        if ($completed.HadErrors -or $completed.Output.Count -eq 0) {
            $script:PendingVfsRecoveryScanFailed = $true
            return $false
        }
        $scan = $completed.Output[-1]
        if (-not [bool](Get-SafeProperty $scan 'Success' $false)) {
            $script:PendingVfsRecoveryScanFailed = $true
            $scanError = [string](Get-SafeProperty $scan 'Error' '')
            if ($scanError) {
                try { Write-NSCloudLog -Severity 'Warning' -Operation 'staged-vfs-scan' -Message $scanError } catch { }
            }
            return $false
        }
        $scanFiles = Get-SafeProperty $scan 'Files' $null
        $script:CachedPendingVfsFiles = @($scanFiles)
        # An orphan cache scan is not proof of the user's current file selection.
        # Keep candidates visible for review; explicit selections now create durable
        # queue entries at the moment they are made.
        $script:PendingVfsRecoveryCandidates = @()
        $script:PendingVfsRecoveryBatchName = ''
        [void](Start-SelectedStagedCacheLinkWorker -Candidates $script:CachedPendingVfsFiles)
        $script:PendingVfsRecoveryScanFailed = $false
        $script:PendingVfsScanHasSnapshot = $true
        return $true
    } catch {
        $script:PendingVfsRecoveryScanFailed = $true
        try { Write-NSCloudLog -Severity 'Warning' -Operation 'staged-vfs-scan' -Message 'The staged cache scan could not be completed.' } catch { }
        return $false
    }
}

function Start-TransferRemoteCheckWorker {
    if ($script:TransferRemoteCheckWorker -or $script:TransferQueueStateUnavailable -or
        -not (Get-Command Start-NSBackgroundOperation -ErrorAction SilentlyContinue)) { return $false }
    if ([DateTime]::UtcNow -lt $script:TransferRemoteCheckRetryAfterUtc) { return $false }

    $rawQueue = $null
    try { $rawQueue = Get-CloudTransferQueue } catch { return $false }
    $queueItems = if ($rawQueue -is [array] -and $rawQueue.Count -gt 0 -and $rawQueue[0] -is [array]) { @($rawQueue[0]) } elseif ($null -ne $rawQueue) { @($rawQueue) } else { @() }
    $workItems = [System.Collections.Generic.List[object]]::new()
    $nowUtc = [DateTime]::UtcNow

    foreach ($item in $queueItems) {
        if ($null -eq $item) { continue }
        $status = [string](Get-SafeProperty $item 'Status' '')
        $nextRetry = Get-SafeProperty $item 'NextRetryUtc' $null
        if ($nextRetry -is [string]) {
            $parsedRetry = [DateTime]::MinValue
            if ([DateTime]::TryParse([string]$nextRetry, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind, [ref]$parsedRetry)) { $nextRetry = $parsedRetry }
        }

        if ($status -in @('Queued', 'Waiting for network/provider')) {
            if ($status -eq 'Waiting for network/provider' -and $nextRetry -is [DateTime] -and $nextRetry -gt $nowUtc) { continue }
            $operation = Get-CloudTransferJobOperation -Job $item
            if (-not $operation.IsValid) { continue }
            if ($operation.OperationType -notin @('Upload', 'CloudCopy')) { continue }
            if ($operation.OperationType -eq 'CloudCopy' -and [string](Get-SafeProperty $item 'ConflictAction' 'Skip') -ne 'Skip') { continue }

            $jobSnapshot = @{
                QueueId = [string](Get-SafeProperty $item 'QueueId' '')
                OperationType = [string]$operation.OperationType
                Direction = [string]$operation.Direction
                SourceProvider = [string]$operation.SourceProvider
                DestinationProvider = [string]$operation.DestinationProvider
                SourceAccountId = [string]$operation.SourceAccountId
                DestinationAccountId = [string]$operation.DestinationAccountId
                SourceAccount = Get-SafeProperty $item 'SourceAccount' @{}
                DestinationAccount = Get-SafeProperty $item 'DestinationAccount' @{}
                SourcePath = [string](Get-SafeProperty $item 'SourcePath' '')
                DestinationPath = [string](Get-SafeProperty $item 'DestinationPath' '')
                DestinationFilePath = [string](Get-SafeProperty $item 'DestinationFilePath' '')
                DestinationDirectory = [string](Get-SafeProperty $item 'DestinationDirectory' '')
                RelativePath = [string](Get-SafeProperty $item 'RelativePath' '')
                FileName = [string](Get-SafeProperty $item 'FileName' '')
                FileSizeBytes = [int64](Get-SafeProperty $item 'FileSizeBytes' 0L)
                SourceLastWriteUtc = [string](Get-SafeProperty $item 'SourceLastWriteUtc' '')
                ConflictAction = [string](Get-SafeProperty $item 'ConflictAction' 'Skip')
                IsMove = [bool](Get-SafeProperty $item 'IsMove' $false)
                Status = $status
                ReconciliationStatus = [string](Get-SafeProperty $item 'ReconciliationStatus' 'None')
            }
            $workItems.Add([pscustomobject]@{ Kind = 'Inventory'; Job = $jobSnapshot })
        } elseif ($status -in @('Awaiting remote confirmation', 'Upload pending remote confirmation', 'Verifying remote file')) {
            if ($nextRetry -is [DateTime] -and $nextRetry -gt $nowUtc) { continue }
            $revisionFields = @{}
            foreach ($fieldName in @('QueueId', 'OperationType', 'Direction', 'SourceProvider', 'DestinationProvider', 'SourceAccountId', 'DestinationAccountId', 'SourcePath', 'DestinationFilePath', 'DestinationPath', 'FileName', 'FileSizeBytes', 'SourceLastWriteUtc', 'SourceAccount', 'DestinationAccount', 'ReconciliationStatus')) {
                $revisionFields[$fieldName] = Get-SafeProperty $item $fieldName $null
            }
            $revisionFields['OperationType'] = [string]$revisionFields['OperationType']
            $revisionKey = Get-CloudTransferQueueItemRevisionKey -Job $revisionFields
            $workItems.Add([pscustomobject]@{ Kind = 'Verify'; QueueId = [string]$revisionFields['QueueId']; RevisionKey = $revisionKey; Job = $revisionFields })
        }
        if ($workItems.Count -ge 100) { break }
    }

    if ($workItems.Count -eq 0) { return $false }
    try {
        $args = [object[]]::new(2)
        $args[0] = $PSScriptRoot
        $args[1] = [object[]]$workItems.ToArray()
        $script:TransferRemoteCheckWorker = Start-NSBackgroundOperation -ArgumentList $args -ScriptBlock {
            param([string]$sourceRoot, [object[]]$remoteCheckItems)
            $ErrorActionPreference = 'Stop'
            $inventoryCache = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
            $verificationResults = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
            try {
                . (Join-Path $sourceRoot 'services\CloudTransferManager.ps1')
                foreach ($request in $remoteCheckItems) {
                    if ($request.Kind -eq 'Verify') {
                        try {
                            $result = Test-CloudTransferJobDestination -Job $request.Job
                        } catch {
                            $result = @{ Verified = $false; Status = 'Unavailable'; Reason = 'Remote verification is temporarily unavailable.' }
                        }
                        $verificationResults[[string]$request.QueueId] = [pscustomobject]@{ RevisionKey = [string]$request.RevisionKey; Result = $result }
                        continue
                    }

                    $job = $request.Job
                    $operationType = [string]$job.OperationType
                    if ($operationType -eq 'Upload') {
                        $destinationFile = if ($job.DestinationFilePath) { [string]$job.DestinationFilePath } else { [string]$job.FileName }
                        $destinationFolder = if ($destinationFile.Contains('/')) { $destinationFile.Substring(0, $destinationFile.LastIndexOf('/')) } else { '' }
                        $cacheKey = Get-CloudTransferInventoryCacheKey -AccountId ([string]$job.DestinationAccountId) -ProviderId ([string]$job.DestinationProvider) -FolderPath $destinationFolder
                        if (-not $inventoryCache.ContainsKey($cacheKey)) {
                            try {
                                $inventoryCache[$cacheKey] = Get-RemoteFileInventoryMap -DestinationAccount $job.DestinationAccount -DestinationFolderPaths @($destinationFolder) -BypassLedger
                            } catch {
                                $unavailable = [System.Collections.Generic.Dictionary[string, hashtable]]::new([System.StringComparer]::Ordinal)
                                $scopeKey = '{0}:{1}' -f "`0nscd_live_inventory_scope", $destinationFolder
                                $unavailable[$scopeKey] = [ordered]@{ Name = ''; RelPath = $destinationFolder; SizeBytes = 0L; Format = ''; Extension = ''; Source = 'LiveProviderInventoryUnavailableScope' }
                                $inventoryCache[$cacheKey] = $unavailable
                            }
                        }
                    } elseif ($operationType -eq 'CloudCopy') {
                        $sourcePath = Normalize-CloudPath -Path ([string]$job.SourcePath)
                        $destinationFile = if ($job.DestinationFilePath) { [string]$job.DestinationFilePath } else { Get-CloudTransferJobDestinationPath -Job $job }
                        $sourceFolder = if ($sourcePath.Contains('/')) { $sourcePath.Substring(0, $sourcePath.LastIndexOf('/')) } else { '' }
                        $destinationFolder = if ($destinationFile.Contains('/')) { $destinationFile.Substring(0, $destinationFile.LastIndexOf('/')) } else { '' }
                        foreach ($inventoryRequest in @(
                            @{ Account = $job.SourceAccount; AccountId = [string]$job.SourceAccountId; Provider = [string]$job.SourceProvider; Folder = $sourceFolder },
                            @{ Account = $job.DestinationAccount; AccountId = [string]$job.DestinationAccountId; Provider = [string]$job.DestinationProvider; Folder = $destinationFolder }
                        )) {
                            $cacheKey = Get-CloudTransferInventoryCacheKey -AccountId ([string]$inventoryRequest.AccountId) -ProviderId ([string]$inventoryRequest.Provider) -FolderPath ([string]$inventoryRequest.Folder)
                            if ($inventoryCache.ContainsKey($cacheKey)) { continue }
                            try {
                                $inventoryCache[$cacheKey] = Get-RemoteFileInventoryMap -DestinationAccount $inventoryRequest.Account -DestinationFolderPaths @([string]$inventoryRequest.Folder) -BypassLedger
                            } catch {
                                $unavailable = [System.Collections.Generic.Dictionary[string, hashtable]]::new([System.StringComparer]::Ordinal)
                                $scopeKey = '{0}:{1}' -f "`0nscd_live_inventory_scope", [string]$inventoryRequest.Folder
                                $unavailable[$scopeKey] = [ordered]@{ Name = ''; RelPath = [string]$inventoryRequest.Folder; SizeBytes = 0L; Format = ''; Extension = ''; Source = 'LiveProviderInventoryUnavailableScope' }
                                $inventoryCache[$cacheKey] = $unavailable
                            }
                        }
                    }
                }
                return [pscustomobject]@{ Success = $true; InventoryCache = $inventoryCache; VerificationResults = $verificationResults; Error = ''; CompletedUtc = [DateTime]::UtcNow }
            } catch {
                return [pscustomobject]@{
                    Success = $false
                    InventoryCache = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
                    VerificationResults = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
                    Error = 'Remote provider checks could not be completed.'
                    CompletedUtc = [DateTime]::UtcNow
                }
            }
        }
        return $true
    } catch {
        $script:TransferRemoteCheckFailed = $true
        $script:TransferRemoteCheckRetryAfterUtc = [DateTime]::UtcNow.AddSeconds(15)
        return $false
    }
}

function Complete-TransferRemoteCheckWorker {
    if (-not $script:TransferRemoteCheckWorker -or -not (Test-NSBackgroundOperationCompleted $script:TransferRemoteCheckWorker)) { return $false }
    $worker = $script:TransferRemoteCheckWorker
    $script:TransferRemoteCheckWorker = $null
    try {
        $completed = Complete-NSBackgroundOperation $worker
        if ($completed.HadErrors -or $completed.Output.Count -eq 0) { throw 'The remote check worker returned no valid result.' }
        $result = $completed.Output[-1]
        if (-not [bool](Get-SafeProperty $result 'Success' $false)) {
            $script:TransferRemoteCheckFailed = $true
            $script:TransferRemoteCheckRetryAfterUtc = [DateTime]::UtcNow.AddSeconds(15)
            try { Write-NSCloudLog -Severity 'Warning' -Operation 'transfer-preflight' -Message 'Remote provider checks are temporarily unavailable; queue work remains durable.' } catch { }
            return $false
        }
        $inventory = Get-SafeProperty $result 'InventoryCache' $null
        $verification = Get-SafeProperty $result 'VerificationResults' $null
        $script:TransferPreflightInventoryCache = if ($inventory) { $inventory } else { [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal) }
        $script:TransferRemoteVerificationResults = if ($verification) { $verification } else { [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal) }
        $script:TransferRemoteCheckSnapshotReady = $true
        $script:TransferRemoteCheckFailed = $false
        $script:TransferRemoteCheckRetryAfterUtc = [DateTime]::MinValue
        return $true
    } catch {
        $script:TransferRemoteCheckFailed = $true
        $script:TransferRemoteCheckRetryAfterUtc = [DateTime]::UtcNow.AddSeconds(15)
        try { Write-NSCloudLog -Severity 'Warning' -Operation 'transfer-preflight' -Message 'Remote provider checks are temporarily unavailable; queue work remains durable.' } catch { }
        return $false
    }
}

function Request-CloudTransferQueueProcessing {
    if (-not (Get-Command Process-CloudTransferQueue -ErrorAction SilentlyContinue) -or $script:TransferQueueStateUnavailable) { return $false }

    if ($script:StagedCacheCleanupWorker) {
        if (-not (Test-NSBackgroundOperationCompleted $script:StagedCacheCleanupWorker)) { return $false }
        [void](Complete-StagedCacheCleanupWorker)
    }

    [void](Complete-TransferRemoteCheckWorker)
    if (-not $script:TransferRemoteCheckWorker -and -not $script:TransferRemoteCheckSnapshotReady) {
        [void](Start-TransferRemoteCheckWorker)
    }

    $inventory = if ($script:TransferRemoteCheckSnapshotReady) { $script:TransferPreflightInventoryCache } else { $null }
    $verification = if ($script:TransferRemoteCheckSnapshotReady) { $script:TransferRemoteVerificationResults } else { $null }
    try {
        Process-CloudTransferQueue -PreflightInventoryCache $inventory -RemoteVerificationResults $verification -RequireCachedRemoteChecks -DeferStagedCleanup | Out-Null
    } catch { }

    if ($script:TransferRemoteCheckSnapshotReady) {
        $script:TransferRemoteCheckSnapshotReady = $false
        $script:TransferPreflightInventoryCache = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
        $script:TransferRemoteVerificationResults = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
    }
    [void](Start-StagedCacheCleanupWorker -SourceRoot $PSScriptRoot)
    return $true
}

function Complete-AvailableStartupWorkers {
    Complete-AvailableDriveDisconnectWorkers

    if ($script:InactivityCacheEvictionWorker -and (Test-NSBackgroundOperationCompleted $script:InactivityCacheEvictionWorker)) {
        try {
            $completed = Complete-NSBackgroundOperation $script:InactivityCacheEvictionWorker
            if (-not $completed.HadErrors -and $completed.Output.Count -gt 0) {
                $eviction = $completed.Output[-1]
                $evictedFiles = [int](Get-SafeProperty $eviction 'EvictedFiles' 0)
                if ($evictedFiles -gt 0) {
                    $evictedBytes = [int64](Get-SafeProperty $eviction 'EvictedBytes' 0L)
                    try {
                        Write-NSCloudLog -Severity 'Info' -Operation 'cache-inactivity-eviction' `
                            -Message "Removed $evictedFiles expired, clean cache file(s) ($(Format-LocalByteSize $evictedBytes)); dirty or untracked staged data was preserved."
                    } catch { }
                }
            } elseif ($completed.HadErrors) {
                $message = if ($completed.Errors.Count -gt 0 -and $completed.Errors[0].Exception) {
                    Format-SanitizedDiagnosticMessage ([string]$completed.Errors[0].Exception.Message)
                } else {
                    'The inactivity cache cleanup could not be completed.'
                }
                try { Write-NSCloudLog -Severity 'Warning' -Operation 'cache-inactivity-eviction' -Message $message } catch { }
            }
        } catch {
            try { Write-NSCloudLog -Severity 'Warning' -Operation 'cache-inactivity-eviction' -Message 'The inactivity cache cleanup could not be completed.' } catch { }
        } finally {
            $script:InactivityCacheEvictionWorker = $null
        }
    }

    if ($script:ProviderStatusWorker -and (Test-NSBackgroundOperationCompleted $script:ProviderStatusWorker)) {
        try {
            $completed = Complete-NSBackgroundOperation $script:ProviderStatusWorker
            if (-not $completed.HadErrors -and $completed.Output.Count -gt 0) {
                $script:ProviderStatusSnapshot = $completed.Output[-1]
            } elseif ($completed.HadErrors) {
                $message = if ($completed.Errors.Count -gt 0) {
                    Format-SanitizedDiagnosticMessage ([string]$completed.Errors[0].Exception.Message)
                } else {
                    'Provider status check failed.'
                }
                try {
                    Write-NSCloudLog -Severity 'Error' -Operation 'status-refresh' -Message $message -Recovered $false
                } catch { }
                $script:ProviderStatusSnapshot = [pscustomobject]@{
                    GoogleCheck = [ordered]@{ IsValid = $false; State = 'Error'; Error = $message; UserInfo = $null }
                    GoogleStatus = Get-CachedUiDriveStatus -ProviderId 'gdrive'
                    TeraBoxCheck = [ordered]@{ IsValid = $false; State = 'Error'; Error = $message; UserInfo = $null }
                    TeraBoxStatus = Get-CachedUiDriveStatus -ProviderId 'terabox'
                    CheckedAt = [DateTime]::UtcNow
                }
            }
        } catch { }
        $script:ProviderStatusWorker = $null
        $script:LastProviderStatusCheck = [DateTime]::UtcNow
    }

    if ($script:StartupCacheRecoveryWorker -and (Test-NSBackgroundOperationCompleted $script:StartupCacheRecoveryWorker)) {
        try {
            $completed = Complete-NSBackgroundOperation $script:StartupCacheRecoveryWorker
            if ($completed.HadErrors) {
                $firstErr = if ($completed.Errors.Count -gt 0) { $completed.Errors[0] } else { $null }
                $message = if ($firstErr -is [System.Management.Automation.ErrorRecord] -and $firstErr.Exception) {
                    $firstErr.Exception.Message
                } elseif ($firstErr -is [System.Exception]) {
                    $firstErr.Message
                } elseif ($firstErr) {
                    [string]$firstErr
                } else {
                    'Startup cache recovery failed.'
                }
                Write-NSCloudLog -Severity 'Warning' -Operation 'startup-cache-recovery' -Message $message
            } elseif ($completed.Output.Count -gt 0) {
                $recovery = $completed.Output[-1].Result
                foreach ($errorMessage in $recovery.Errors) {
                    Write-NSCloudLog -Severity 'Warning' -Operation 'startup-cache-recovery' -Message ([string]$errorMessage)
                }
            }
        } catch {
            Write-NSCloudLog -Severity 'Warning' -Operation 'startup-cache-recovery' -Message ([string]$_.Exception.Message)
        } finally {
            $script:StartupCacheRecoveryWorker = $null
        }
    }

    if ($script:StartupAutoMountWorker -and (Test-NSBackgroundOperationCompleted $script:StartupAutoMountWorker)) {
        try {
            $completed = Complete-NSBackgroundOperation $script:StartupAutoMountWorker
            foreach ($result in $completed.Output) {
                $key = [string](Get-SafeProperty $result 'AccountId' '')
                if (-not $key) { continue }
                $resultState = [string](Get-SafeProperty $result 'State' 'Error')
                $resultError = Get-SafeProperty $result 'Error' $null
                $resultDriveLetter = [string](Get-SafeProperty $result 'DriveLetter' '')
                $script:AccountMountStates[$key] = [ordered]@{
                    State = if ($resultState -in @('Mounted', 'ExistingProcess', 'FilesystemUnverified')) { 'Mounted' } elseif ($resultState -eq 'Error') { 'Error' } else { $resultState }
                    Stage = if ($resultState -eq 'FilesystemUnverified') { 'Existing mount retained; filesystem root check timed out' } elseif ($resultState -eq 'ExistingProcess') { 'Existing mount process and drive detected; filesystem root not probed' } elseif ($resultState -eq 'Mounted') { 'Filesystem verified' } else { 'Startup restore finished' }
                    Error = if ($resultError) { [string]$resultError } else { $null }
                    DriveLetter = $resultDriveLetter
                    StartedAt = $null
                    UpdatedAt = [DateTime]::UtcNow
                }
                # Shared-log entry per completed startup restore result so the
                # Logs page shows the true outcome (this loop is the single
                # funnel where worker results reach the UI).
                try {
                    $restoreSeverity = 'Info'
                    if ($resultState -eq 'Error') { $restoreSeverity = 'Error' }
                    elseif ($resultState -eq 'FilesystemUnverified') { $restoreSeverity = 'Warning' }
                    elseif ($resultState -eq 'AuthRequired') { $restoreSeverity = 'Warning' }
                    $restoreRecovered = if ($resultState -in @('Mounted', 'ExistingProcess')) { $true } elseif ($resultState -eq 'Error') { $false } else { $null }
                    Write-NSCloudLog -Severity $restoreSeverity -AccountId $key -Operation 'startup-restore' `
                        -Message ("Account restore finished: $resultState$(if ($resultDriveLetter) { " on ${resultDriveLetter}:" })$(if ($resultError) { " - $resultError" })") `
                        -Recovered $restoreRecovered
                } catch { }
                if ($resultState -in @('Mounted', 'ExistingProcess', 'FilesystemUnverified')) {
                    Register-ProviderExplorerIconViaAccount -AccountId $key -DriveLetter $resultDriveLetter
                }
            }
            if ($completed.HadErrors) {
                # A worker-level failure (not a per-provider mount failure) must
                # surface, otherwise an empty result list looks like a clean
                # restore even when nothing was verified.
                $message = if ($completed.Errors.Count -gt 0) { Format-SanitizedDiagnosticMessage ([string]$completed.Errors[0].Exception.Message) } else { 'The startup restore worker stopped unexpectedly.' }
                try {
                    Write-NSCloudLog -Severity 'Error' -Operation 'startup-restore' -Message "Startup restore worker failed: $message" -Recovered $false
                } catch { }
            }
        } catch { }
        $script:StartupAutoMountWorker = $null
        $script:LastProviderStatusCheck = [DateTime]::MinValue
    }

    if ($script:ReconnectWorker -and (Test-NSBackgroundOperationCompleted $script:ReconnectWorker)) {
        try {
            $completed = Complete-NSBackgroundOperation $script:ReconnectWorker
            foreach ($result in $completed.Output) {
                $key = [string](Get-SafeProperty $result 'WorkerKey' '')
                if (-not $key) { continue }
                $resultState = [string](Get-SafeProperty $result 'State' 'Error')
                $resultError = Get-SafeProperty $result 'Error' $null
                $resultDriveLetter = [string](Get-SafeProperty $result 'DriveLetter' '')
                if ($key -notlike '__*') {
                    $script:AccountMountStates[$key] = [ordered]@{
                        State = if ($resultState -in @('Mounted', 'ExistingProcess')) { 'Mounted' } elseif ($resultState -eq 'Error') { 'Error' } elseif ($resultState -eq 'AuthRequired') { 'AuthRequired' } else { $resultState }
                        Stage = if ($resultState -eq 'Mounted') { 'Filesystem verified' } elseif ($resultState -eq 'ExistingProcess') { 'Existing mount process and drive detected; filesystem root not re-probed' } elseif ($resultState -eq 'AuthRequired') { 'Sign-in required' } else { 'Mount attempt finished' }
                        Error = if ($resultError) { [string]$resultError } else { $null }
                        DriveLetter = $resultDriveLetter
                        StartedAt = $null
                        UpdatedAt = [DateTime]::UtcNow
                    }
                }
                # Shared-log entry for every reconnect outcome (mount or
                # recovery attempt), including legacy keys.
                try {
                    $reconSeverity = 'Info'
                    if ($resultState -eq 'Error') { $reconSeverity = 'Error' }
                    elseif ($resultState -eq 'AuthRequired') { $reconSeverity = 'Warning' }
                    $reconRecovered = if ($resultState -in @('Mounted', 'Connected')) { $true } elseif ($resultState -eq 'Error') { $false } else { $null }
                    Write-NSCloudLog -Severity $reconSeverity -AccountId $key -Operation 'reconnect' `
                        -Message ("Reconnect attempt finished: $resultState$(if ($resultDriveLetter) { " on ${resultDriveLetter}:" })$(if ($resultError) { " - $resultError" })") `
                        -Recovered $reconRecovered
                } catch { }
                if ($resultState -in @('Mounted', 'ExistingProcess')) {
                    Register-ProviderExplorerIconViaAccount -AccountId $key -DriveLetter $resultDriveLetter
                    $selectedAccount = if ($resultState -eq 'Mounted') { Get-CloudAccount -AccountId $key } else { $null }
                    if ($resultState -eq 'Mounted' -and $script:ManualMountRequests.Contains($key) -and
                        $script:Settings.OpenExplorerOnMount -and
                        ($selectedAccount -eq $null -or $selectedAccount.OpenExplorerOnMount) -and $resultDriveLetter) {
                        Start-ExplorerWindow ($resultDriveLetter + ':\')
                    }
                }
                $null = $script:ManualMountRequests.Remove($key)
                if ($resultState -in @('Mounted', 'ExistingProcess', 'Connected')) {
                    $script:ReconnectFailCount[$key] = 0
                    $script:ReconnectNextAllowed.Remove($key)
                } elseif ($resultState -eq 'Error') {
                    $script:ReconnectFailCount[$key] = [int](Get-SafeProperty $result 'FailureCount' 0)
                    $nextAllowed = Get-SafeProperty $result 'NextAllowed' ([DateTime]::UtcNow.AddMinutes(5))
                    $script:ReconnectNextAllowed[$key] = [DateTime]$nextAllowed
                }
            }
            if ($completed.HadErrors -and -not [string]::IsNullOrWhiteSpace($script:ReconnectWorkerAccountId)) {
                $message = if ($completed.Errors.Count -gt 0) { Format-SanitizedDiagnosticMessage ([string]$completed.Errors[0].Exception.Message) } else { 'The mount worker stopped unexpectedly.' }
                $script:AccountMountStates[$script:ReconnectWorkerAccountId] = [ordered]@{ State = 'Error'; Stage = 'Mount worker stopped'; Error = $message; DriveLetter = [string]$script:ReconnectWorkerProgress.DriveLetter; StartedAt = $null; UpdatedAt = [DateTime]::UtcNow }
            }
        } catch { }
        $script:ReconnectWorker = $null
        $script:ReconnectWorkerAccountId = ''
        $script:ReconnectWorkerProgress = $null
        $script:LastProviderStatusCheck = [DateTime]::MinValue
    }

    Complete-AvailableLegacyMountWorkers

    if (-not $script:StartupAutoMountPending -and -not $script:StartupAutoMountWorker -and -not $script:ReconnectWorker -and $script:PendingManualMountAccountIds.Count -gt 0) {
        $nextAccountId = $script:PendingManualMountAccountIds.Dequeue()
        Invoke-AutoReconnectWatchdog -AccountId $nextAccountId
    }
}

function Write-StartupAutoMountProgressLog {
    $progress = $script:StartupAutoMountProgress
    if (-not $progress -or -not $progress.Stage) { return }
    $providerId = if ($progress.ProviderId -in @('gdrive', 'terabox', 'vps', 'proton', 'mega', 's3')) { [string]$progress.ProviderId } else { '' }
    $driveLetter = if ([string]$progress.DriveLetter -match '^[A-Za-z]$') { ([string]$progress.DriveLetter).ToUpperInvariant() } else { '' }
    $accountId = if ($progress.AccountId) { [string]$progress.AccountId } else { '' }
    $key = "$($progress.Stage)|$providerId|$driveLetter|$accountId"
    if ($key -eq $script:LastStartupAutoMountLogKey) { return }
    $script:LastStartupAutoMountLogKey = $key
    if ($script:Settings.DiagnosticLogging -eq 'Off') { return }

    $elapsedMilliseconds = 0
    $totalElapsedMilliseconds = 0
    if ($progress.StartedAt) {
        $totalElapsedMilliseconds = [Math]::Max(0, [int64]([DateTime]::UtcNow - [DateTime]$progress.StartedAt).TotalMilliseconds)
    }
    if ($progress.StageStartedAt) {
        $elapsedMilliseconds = [Math]::Max(0, [int64]([DateTime]::UtcNow - [DateTime]$progress.StageStartedAt).TotalMilliseconds)
    }
    $entry = [ordered]@{
        timestampUtc = [DateTime]::UtcNow.ToString('o')
        event = 'startup_restore_stage'
        stage = [string]$progress.Stage
        providerId = $providerId
        accountId = $accountId
        driveLetter = $driveLetter
        elapsedMilliseconds = $elapsedMilliseconds
        totalElapsedMilliseconds = $totalElapsedMilliseconds
    }
    try {
        $logDirectory = Join-Path $env:LOCALAPPDATA 'NSCloudDrive\logs'
        if (-not (Test-Path -LiteralPath $logDirectory)) { New-Item -ItemType Directory -Path $logDirectory -Force | Out-Null }
        $logPath = Join-Path $logDirectory 'startup-restore.jsonl'
        if ((Test-Path -LiteralPath $logPath) -and (Get-Item -LiteralPath $logPath).Length -gt 1MB) {
            Move-Item -LiteralPath $logPath -Destination ($logPath + '.1') -Force
        }
        Add-Content -LiteralPath $logPath -Value (($entry | ConvertTo-Json -Compress) + [Environment]::NewLine) -Encoding UTF8
    } catch { }

    # Mirror the stage into the shared application log so the Logs page shows
    # the restore flow together with mount and reconnect events.
    try {
        $stage = [string]$progress.Stage
        $severity = if ($stage -match '(?i)failed|could not|not responsive') { 'Error' } else { 'Info' }
        Write-NSCloudLog -Severity $severity -Provider $providerId -AccountId $accountId -Operation 'startup-restore' `
            -Message ("Startup restore stage: $stage$(if ($driveLetter) { " ($driveLetter`:)" })") `
            -DurationMilliseconds ([int]$elapsedMilliseconds) `
            -Recovered $(if ($stage -eq 'Recovery checks complete') { $true } else { $null })
    } catch { }
}

function Get-StartupRestoreDisplay([string]$ProviderId, [string]$DriveLetter, [string]$AccountId = '') {
    if (-not ($script:StartupAutoMountPending -or $script:StartupAutoMountWorker)) { return $null }
    $progress = $script:StartupAutoMountProgress
    if ($AccountId -and $progress.AccountStages -and $progress.AccountStages.ContainsKey($AccountId)) {
        $st = $progress.AccountStages[$AccountId]
        $stState = [string]$st.State
        $stStage = [string]$st.Stage
        $stOrigin = if ($st.StageStartedAt) { [DateTime]$st.StageStartedAt } else { [DateTime]::UtcNow }
        $elapsedSec = [Math]::Max(0, [int]([DateTime]::UtcNow - $stOrigin).TotalSeconds)
        switch ($stState) {
            'Queued' { return 'Queued' }
            'Checking' { return "Checking existing mount (${elapsedSec}s)" }
            'Mounting' { return "$stStage (${elapsedSec}s)" }
            'Mounted' { return 'Connected' }
            'Error' { return "Failed: $([string]$st.Error)" }
            'AuthRequired' { return 'Sign-in required' }
            default { return "$stStage (${elapsedSec}s)" }
        }
    }
    if ($AccountId -and $script:StartupAutoMountPending) {
        return 'Waiting for startup restoration'
    }
    $activeProvider = [string]$progress.ProviderId
    $activeDrive = [string]$progress.DriveLetter
    $activeAccount = [string]$progress.AccountId
    $isCurrentStage = $false
    if ($AccountId -and $activeAccount) {
        $isCurrentStage = $AccountId -eq $activeAccount
    } elseif ($activeProvider) {
        $isCurrentStage = ($ProviderId -eq $activeProvider) -and
            (-not $activeDrive -or -not $DriveLetter -or $DriveLetter.TrimEnd(':') -eq $activeDrive.TrimEnd(':'))
    } else {
        $isCurrentStage = $true
    }
    $elapsedFrom = if ($progress.StartedAt) {
        [DateTime]$progress.StartedAt
    } elseif ($script:StartupAutoMountWorker) {
        [DateTime]$script:StartupAutoMountWorker.StartedAt
    } else {
        [DateTime]::UtcNow
    }
    $elapsed = [DateTime]::UtcNow - $elapsedFrom
    $elapsedText = ([int][Math]::Floor($elapsed.TotalMinutes)).ToString() + ':' + $elapsed.Seconds.ToString('00')
    if (-not $isCurrentStage) {
        $providerLabel = if ($ProviderId -eq 'gdrive') { 'Google Drive' } elseif ($ProviderId -eq 'terabox') { 'TeraBox' } else { 'saved drives' }
        return "Waiting for $providerLabel restore ($elapsedText)"
    }
    $stage = if ($progress.Stage) { [string]$progress.Stage } else { 'Preparing saved drives' }
    return "$stage ($elapsedText)"
}

function Update-AllUIState {

    Complete-AvailableStartupWorkers
    Write-StartupAutoMountProgressLog
    if (-not $script:StartupAutoMountPending -and -not $script:StartupAutoMountWorker -and
        -not $script:ProviderStatusWorker -and
        ([DateTime]::UtcNow - $script:LastProviderStatusCheck).TotalSeconds -ge 120) {
        try { Start-ProviderStatusRefreshWorker } catch { }
    }
    if ($script:AppRunningLive -and $window -and -not $window.IsVisible) {
        return
    }

    $statusSnapshot = $script:ProviderStatusSnapshot
    $allAccounts = @()
    try {
        $allAccounts = @(Get-CloudAccounts)
    } catch { }
    $hasSavedGoogleAccounts = @($allAccounts | Where-Object { $_.ProviderId -eq 'gdrive' }).Count -gt 0
    $hasSavedTeraBoxAccounts = @($allAccounts | Where-Object { $_.ProviderId -eq 'terabox' }).Count -gt 0
    if ($script:StartupAutoMountError -and -not $script:StartupAutoMountPending -and -not $script:StartupAutoMountWorker) {
        # Log each distinct startup failure exactly once (the UI branch runs on
        # every dispatcher tick, so no dedup here means log spam).
        try {
            $failureText = Format-SanitizedDiagnosticMessage ([string]$script:StartupAutoMountError)
            if ($failureText -and $failureText -ne $script:LastLoggedAutoMountErrorText) {
                $script:LastLoggedAutoMountErrorText = $failureText
                Write-NSCloudLog -Severity 'Error' -Operation 'startup-restore' -Message $failureText -Recovered $false
            }
        } catch { }
        $failure = [ordered]@{ IsValid = $false; State = 'Error'; Error = $script:StartupAutoMountError; UserInfo = $null }
        $script:ProviderStatusSnapshot = [pscustomobject]@{
            GoogleCheck = $failure
            GoogleStatus = [ordered]@{ IsMounted = $false; DriveLetter = $script:GDriveLetter }
            TeraBoxCheck = $failure
            TeraBoxStatus = [ordered]@{ IsMounted = $false; DriveLetter = $script:TeraBoxLetter }
            CheckedAt = [DateTime]::UtcNow
        }
        $statusSnapshot = $script:ProviderStatusSnapshot
    }
    $restoreInProgress = [bool]($script:StartupAutoMountPending -or $script:StartupAutoMountWorker)
    $gdRestoreStateLabel = Get-StartupRestoreDisplay -ProviderId 'gdrive' -DriveLetter $script:GDriveLetter
    $tbRestoreStateLabel = Get-StartupRestoreDisplay -ProviderId 'terabox' -DriveLetter $script:TeraBoxLetter
    $progressProvider = [string]$script:StartupAutoMountProgress.ProviderId
    $gdCheckingState = if ($restoreInProgress -and (-not $progressProvider -or $progressProvider -eq 'gdrive')) { 'Mounting' } else { 'Checking' }
    $tbCheckingState = if ($restoreInProgress -and (-not $progressProvider -or $progressProvider -eq 'terabox')) { 'Mounting' } else { 'Checking' }
    $gdCheckingResult = [ordered]@{
        IsValid = $false
        State = $gdCheckingState
        Error = $null
        UserInfo = $null
    }
    $tbCheckingResult = [ordered]@{
        IsValid = $false
        State = $tbCheckingState
        Error = $null
        UserInfo = $null
    }

    # 1. Google Drive State
    $gdCheck = Get-SafeProperty $statusSnapshot 'GoogleCheck' $gdCheckingResult
    $gdStatus = Get-CachedUiDriveStatus -ProviderId 'gdrive'
    $gdDriveLetter = ([string]$gdStatus.DriveLetter).TrimEnd(':').TrimEnd('\')
    $accountUiStatuses = @{}
    foreach ($account in $allAccounts) {
        $accountUiStatuses[[string]$account.Id] = Get-CachedUiDriveStatus `
            -AccountId ([string]$account.Id) -ProviderId ([string]$account.ProviderId) -DriveLetter ([string]$account.DriveLetter)
    }
    $googleDriveHasSavedAccount = @($allAccounts | Where-Object {
        $_.ProviderId -eq 'gdrive' -and
        $accountUiStatuses[[string]$_.Id].IsMounted -and
        ([string]$accountUiStatuses[[string]$_.Id].DriveLetter).TrimEnd(':').TrimEnd('\') -eq $gdDriveLetter
    }).Count -gt 0
    $hasActiveLegacyGoogle = [bool]$gdStatus.IsMounted -and -not $googleDriveHasSavedAccount
    if ($gdCheckingState -eq 'Mounting' -and -not (Get-SafeProperty $gdCheck 'IsValid' $false)) {
        $gdCheck = $gdCheckingResult
    }
    $gdCheckIsValid = [bool](Get-SafeProperty $gdCheck 'IsValid' $false)
    $gdUserInfo = Get-SafeProperty $gdCheck 'UserInfo' $null

    if ($gdCheckIsValid) {
        $dispName = if ($gdUserInfo) { Get-SafeProperty $gdUserInfo 'DisplayName' $null } else { $null }
        $emailAddr = if ($gdUserInfo) { Get-SafeProperty $gdUserInfo 'EmailAddress' '' } else { '' }
        $userDisplay = if ($dispName) { $dispName } else { $emailAddr }
        $googleIdentityVerified = [bool](Get-SafeProperty $gdCheck 'IdentityVerified' $false)
        if ($hasActiveLegacyGoogle) {
            $userDisplay = 'Google Drive - recovery needed'
            $emailAddr = ''
            $gdUserInfo = $null
            $googleIdentityVerified = $false
        } elseif (-not $userDisplay -or $userDisplay -eq 'Google Drive User') {
            if (-not $hasSavedGoogleAccounts) {
                try {
                    $accs = @(Get-CloudAccounts)
                    $primaryGd = $accs | Where-Object { $_.ProviderId -eq 'gdrive' } | Select-Object -First 1
                    if ($primaryGd) {
                        if ($primaryGd.DisplayName) { $userDisplay = $primaryGd.DisplayName }
                        if ($primaryGd.AccountEmail) { $emailAddr = $primaryGd.AccountEmail }
                    }
                } catch { }
            }
            if (-not $userDisplay -or $userDisplay -eq 'Google Drive User') {
                $userDisplay = 'Google Drive'
            }
        }
        if (-not $userDisplay) { $userDisplay = 'Google Drive' }

        $gdNameLabel.Text = $userDisplay
        $gdAccountText.Text = if ($emailAddr) {
            $emailAddr
        } elseif ($hasActiveLegacyGoogle) {
            'This mounted drive is not linked to a saved account.'
        } else {
            'Connected'
        }
        $gdErrorText.Visibility = 'Collapsed'

        $gdTotal = if ($gdUserInfo) { [int64](Get-SafeProperty $gdUserInfo 'QuotaTotal' (Get-SafeProperty $gdUserInfo 'QuotaTotalBytes' 0)) } else { 0L }
        $gdUsed = if ($gdUserInfo) { [int64](Get-SafeProperty $gdUserInfo 'QuotaUsed' (Get-SafeProperty $gdUserInfo 'QuotaUsedBytes' 0)) } else { 0L }

        if ($gdTotal -gt 0) {
            $freeBytes = [Math]::Max(0L, ($gdTotal - $gdUsed))
            $freeTb = [Math]::Round($freeBytes / 1TB, 2)
            $totalTb = [Math]::Round($gdTotal / 1TB, 2)
            $pct = [Math]::Round(($gdUsed / $gdTotal) * 100, 1)

            $gdStorageBar.Value = [Math]::Min(100, [Math]::Max(0, $pct))
            $gdStorageBar.Visibility = 'Visible'
            $gdQuotaText.Text = if ($hasSavedGoogleAccounts -and -not $googleIdentityVerified) {
                "Unregistered session: $freeTb TB free of $totalTb TB"
            } else {
                "$freeTb TB free of $totalTb TB"
            }
            $gdQuotaText.Visibility = 'Visible'
        } else {
            $gdStorageBar.Visibility = 'Collapsed'
            $gdQuotaText.Visibility = 'Collapsed'
        }

        if ($gdStatus.MountState -and $gdStatus.MountState.State -eq 'Disconnecting') {
            $gdStatusText.Text = ([string][char]0x25CF + ' Disconnecting (' + [string]$gdStatus.DriveLetter + ':)...')
            $gdStatusText.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.PillWarning)
            $gdActionBtn.Content = 'Disconnecting...'
            $gdActionBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.PillWarning)
            $gdActionBtn.IsEnabled = $false
            $gdLetterCombo.IsEnabled = $false
            $gdExplorerBtn.IsEnabled = $false
            $gdUploadBtn.IsEnabled = $false
        } elseif ($gdStatus.IsMounted) {
            $gdStatusText.Text = ([string][char]0x25CF + ' Mounted (' + $gdStatus.DriveLetter + ':)')
            $gdStatusText.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.PillMounted)

            $gdActionBtn.Content = 'Disconnect'
            $gdActionBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.Danger)
            $gdLetterCombo.IsEnabled = $false
            $gdExplorerBtn.IsEnabled = $true
            $gdUploadBtn.IsEnabled = $true
        } elseif ($gdRestoreStateLabel) {
            $gdStatusText.Text = ([string][char]0x25CF + ' Restoring drive - ' + $gdRestoreStateLabel)
            $gdStatusText.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.PillWarning)
            $gdActionBtn.Content = 'Restoring...'
            $gdActionBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.PillWarning)
            $gdActionBtn.IsEnabled = $false
            $gdLetterCombo.IsEnabled = $false
            $gdExplorerBtn.IsEnabled = $false
            $gdUploadBtn.IsEnabled = $false
        } elseif ($gdStatus.MountState -and $gdStatus.MountState.State -eq 'Mounting') {
            $gdStatusText.Text = ([string][char]0x25CF + ' ' + [string]$gdStatus.MountState.Stage)
            $gdStatusText.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.PillWarning)
            $gdActionBtn.Content = 'Mounting...'
            $gdActionBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.PillWarning)
            $gdActionBtn.IsEnabled = $false
            $gdLetterCombo.IsEnabled = $false
            $gdExplorerBtn.IsEnabled = $false
            $gdUploadBtn.IsEnabled = $false
        } elseif ($gdStatus.MountState -and $gdStatus.MountState.State -eq 'AuthRequired') {
            $gdStatusText.Text = ([string][char]0x25CF + ' Sign-in required')
            $gdStatusText.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.PillWarning)
            $gdStatusText.ToolTip = if ($gdStatus.MountState.Error) { [string]$gdStatus.MountState.Error } else { 'Google Drive authorization expired or revoked. Please reconnect your account.' }
            $gdActionBtn.Content = 'Connect'
            $gdActionBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.Accent)
            $gdLetterCombo.IsEnabled = $true
            $gdExplorerBtn.IsEnabled = $false
            $gdUploadBtn.IsEnabled = $false
        } elseif ($gdStatus.MountState -and $gdStatus.MountState.State -eq 'Error') {
            $gdStatusText.Text = ([string][char]0x25CF + ' Connection failed')
            $gdStatusText.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.Danger)
            $gdStatusText.ToolTip = if ($gdStatus.MountState.Error) { [string]$gdStatus.MountState.Error } else { 'Google Drive could not connect after several attempts. Please reconnect your account and try again.' }
            $gdActionBtn.Content = 'Retry'
            $gdActionBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.Accent)
            $gdLetterCombo.IsEnabled = $true
            $gdExplorerBtn.IsEnabled = $false
            $gdUploadBtn.IsEnabled = $false
        } else {
            $gdStatusText.Text = ([string][char]0x25CF + ' Ready to connect')
            $gdStatusText.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.PillConnected)

            $gdActionBtn.Content = 'Connect'
            $gdActionBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.Accent)
            $gdLetterCombo.IsEnabled = $true
            $gdExplorerBtn.IsEnabled = $false
            $gdUploadBtn.IsEnabled = $false
        }
    } else {
        $gdNameLabel.Text = if ($hasActiveLegacyGoogle) { 'Google Drive - recovery needed' } else { 'Google Drive' }
        $gdState = Get-SafeProperty $gdCheck 'State' ''
        $gdErr = Get-SafeProperty $gdCheck 'Error' ''
        if ($gdState -eq 'Mounting') {
            $gdAccountText.Text = $gdRestoreStateLabel
            $gdErrorText.Visibility = 'Collapsed'
        } elseif ($gdState -eq 'Checking') {
            $gdAccountText.Text = 'Checking saved connection...'
            $gdErrorText.Visibility = 'Collapsed'
        } elseif ($gdState -eq 'AuthenticationExpired') {
            $gdAccountText.Text = 'Session expired. Click Connect to re-authenticate.'
            $gdErrorText.Text = if ($gdErr) { $gdErr } else { 'Session expired.' }
            $gdErrorText.Visibility = 'Visible'
        } elseif ($gdState -eq 'Error') {
            $gdAccountText.Text = 'Could not check saved connection.'
            $gdErrorText.Text = if ($gdErr) { $gdErr } else { 'Connection check failed.' }
            $gdErrorText.Visibility = 'Visible'
        } else {
            $gdAccountText.Text = 'Not connected'
            $gdErrorText.Visibility = 'Collapsed'
        }

        $gdStorageBar.Visibility = 'Collapsed'
        $gdQuotaText.Visibility = 'Collapsed'

        if ($gdState -eq 'Mounting') {
            $gdStatusText.Text = ([string][char]0x25CF + ' Restoring drive - ' + $gdRestoreStateLabel)
            $gdStatusText.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.PillWarning)
        } elseif ($gdState -eq 'Checking') {
            $gdStatusText.Text = ([string][char]0x25CF + ' Checking connection...')
            $gdStatusText.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.PillWarning)
        } else {
            $gdStatusText.Text = ([string][char]0x25CF + ' Disconnected')
            $gdStatusText.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextMuted)
        }

        $gdActionBtn.Content = 'Connect'
        $gdActionBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.Accent)
        $gdLetterCombo.IsEnabled = $true
        $gdExplorerBtn.IsEnabled = $false
        $gdUploadBtn.IsEnabled = $false
    }

    if ($gdStatus.MountState -and $gdStatus.MountState.State -eq 'Disconnecting') {
        $gdActionBtn.Content = 'Disconnecting...'
        $gdActionBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.PillWarning)
        $gdActionBtn.IsEnabled = $false
    } elseif ($gdStatus.IsMounted) {
        $gdStatusText.Text = ([string][char]0x25CF + ' Mounted (' + $gdStatus.DriveLetter + ':)')
        $gdStatusText.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.PillMounted)
        $gdActionBtn.Content = 'Disconnect'
        $gdActionBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.Danger)
        $gdActionBtn.IsEnabled = -not ($script:StartupAutoMountPending -or $script:StartupAutoMountWorker -or $script:ReconnectWorker)
        $gdLetterCombo.IsEnabled = $false
        $gdExplorerBtn.IsEnabled = $true
        $gdUploadBtn.IsEnabled = $true
    }

    # 2. TeraBox State
    $tbCheck = Get-SafeProperty $statusSnapshot 'TeraBoxCheck' $tbCheckingResult
    $tbStatus = Get-CachedUiDriveStatus -ProviderId 'terabox'
    $tbDriveLetter = ([string]$tbStatus.DriveLetter).TrimEnd(':').TrimEnd('\')
    $teraBoxDriveHasSavedAccount = @($allAccounts | Where-Object {
        $_.ProviderId -eq 'terabox' -and
        $accountUiStatuses[[string]$_.Id].IsMounted -and
        ([string]$accountUiStatuses[[string]$_.Id].DriveLetter).TrimEnd(':').TrimEnd('\') -eq $tbDriveLetter
    }).Count -gt 0
    $hasActiveLegacyTeraBox = [bool]$tbStatus.IsMounted -and -not $teraBoxDriveHasSavedAccount
    if ($tbCheckingState -eq 'Mounting' -and -not (Get-SafeProperty $tbCheck 'IsValid' $false)) {
        $tbCheck = $tbCheckingResult
    }
    $tbCheckIsValid = [bool](Get-SafeProperty $tbCheck 'IsValid' $false)
    $tbUserInfo = Get-SafeProperty $tbCheck 'UserInfo' $null

    if ($tbCheckIsValid) {
        $tbUName = if ($tbUserInfo) { Get-SafeProperty $tbUserInfo 'UserName' 'TeraBox User' } else { 'TeraBox User' }
        $tbDisplayName = 'TeraBox'
        if ($hasActiveLegacyTeraBox) {
            $tbDisplayName = 'TeraBox - recovery needed'
            $tbUName = 'This mounted drive is not linked to a saved account.'
            $tbUserInfo = $null
        }
        if ($tbUName -eq 'TeraBox User') {
            if (-not $hasSavedTeraBoxAccounts) {
                try {
                    $accs = @(Get-CloudAccounts)
                    $primaryTb = $accs | Where-Object { $_.ProviderId -eq 'terabox' } | Select-Object -First 1
                    if ($primaryTb) {
                        if ($primaryTb.DisplayName) { $tbDisplayName = $primaryTb.DisplayName }
                        if ($primaryTb.AccountEmail) { $tbUName = $primaryTb.AccountEmail }
                    }
                } catch { }
            }
            if ($hasActiveLegacyTeraBox) {
                $tbDisplayName = 'TeraBox - recovery needed'
                $tbUName = 'This mounted drive is not linked to a saved account.'
            }
        }
        $tbNameLabel.Text = $tbDisplayName
        $tbAccountText.Text = $tbUName
        $tbErrorText.Visibility = 'Collapsed'

        $tbTotal = if ($tbUserInfo) { [int64](Get-SafeProperty $tbUserInfo 'QuotaTotal' (Get-SafeProperty $tbUserInfo 'QuotaTotalBytes' 0)) } else { 0L }
        $tbUsed = if ($tbUserInfo) { [int64](Get-SafeProperty $tbUserInfo 'QuotaUsed' (Get-SafeProperty $tbUserInfo 'QuotaUsedBytes' 0)) } else { 0L }

        if ($hasActiveLegacyTeraBox) {
            $tbStorageBar.Visibility = 'Collapsed'
            $tbQuotaText.Text = 'Storage: unavailable until this mount is identified.'
            $tbQuotaText.Visibility = 'Visible'
        } elseif ($tbTotal -gt 0) {
            $freeBytes = [Math]::Max(0L, ($tbTotal - $tbUsed))
            $freeGb = [Math]::Round($freeBytes / 1GB, 1)
            $totalGb = [Math]::Round($tbTotal / 1GB, 0)
            $pct = [Math]::Round(($tbUsed / $tbTotal) * 100, 1)

            $tbStorageBar.Value = [Math]::Min(100, [Math]::Max(0, $pct))
            $tbStorageBar.Visibility = 'Visible'
            $tbQuotaText.Text = "$freeGb GB free of $totalGb GB"
            $tbQuotaText.Visibility = 'Visible'
        } else {
            $tbStorageBar.Visibility = 'Collapsed'
            $tbQuotaText.Text = 'Full drive access'
            $tbQuotaText.Visibility = 'Visible'
        }

        if ($tbStatus.MountState -and $tbStatus.MountState.State -eq 'Disconnecting') {
            $tbStatusText.Text = ([string][char]0x25CF + ' Disconnecting (' + [string]$tbStatus.DriveLetter + ':)...')
            $tbStatusText.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.PillWarning)
            $tbActionBtn.Content = 'Disconnecting...'
            $tbActionBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.PillWarning)
            $tbActionBtn.IsEnabled = $false
            $tbLetterCombo.IsEnabled = $false
            $tbExplorerBtn.IsEnabled = $false
            $tbUploadBtn.IsEnabled = $false
        } elseif ($tbStatus.IsMounted) {
            $tbStatusText.Text = ([string][char]0x25CF + ' Mounted (' + $tbStatus.DriveLetter + ':)')
            $tbStatusText.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.PillMounted)

            $tbActionBtn.Content = 'Disconnect'
            $tbActionBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.Danger)
            $tbLetterCombo.IsEnabled = $false
            $tbExplorerBtn.IsEnabled = $true
            $tbUploadBtn.IsEnabled = $true
        } elseif ($tbRestoreStateLabel) {
            $tbStatusText.Text = ([string][char]0x25CF + ' Restoring drive - ' + $tbRestoreStateLabel)
            $tbStatusText.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.PillWarning)
            $tbActionBtn.Content = 'Restoring...'
            $tbActionBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.PillWarning)
            $tbActionBtn.IsEnabled = $false
            $tbLetterCombo.IsEnabled = $false
            $tbExplorerBtn.IsEnabled = $false
            $tbUploadBtn.IsEnabled = $false
        } elseif ($tbStatus.MountState -and $tbStatus.MountState.State -eq 'Mounting') {
            $tbStatusText.Text = ([string][char]0x25CF + ' ' + [string]$tbStatus.MountState.Stage)
            $tbStatusText.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.PillWarning)
            $tbActionBtn.Content = 'Mounting...'
            $tbActionBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.PillWarning)
            $tbActionBtn.IsEnabled = $false
            $tbLetterCombo.IsEnabled = $false
            $tbExplorerBtn.IsEnabled = $false
            $tbUploadBtn.IsEnabled = $false
        } elseif ($tbStatus.MountState -and $tbStatus.MountState.State -eq 'Error') {
            $tbStatusText.Text = ([string][char]0x25CF + ' ' + [string]$tbStatus.MountState.Error)
            $tbStatusText.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.Danger)
            $tbActionBtn.Content = 'Retry'
            $tbActionBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.Accent)
            $tbLetterCombo.IsEnabled = $true
            $tbExplorerBtn.IsEnabled = $false
            $tbUploadBtn.IsEnabled = $false
        } else {
            $tbStatusText.Text = ([string][char]0x25CF + ' Ready to connect')
            $tbStatusText.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.PillConnected)

            $tbActionBtn.Content = 'Connect'
            $tbActionBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.Accent)
            $tbLetterCombo.IsEnabled = $true
            $tbExplorerBtn.IsEnabled = $false
            $tbUploadBtn.IsEnabled = $false
        }
    } else {
        $tbNameLabel.Text = if ($hasActiveLegacyTeraBox) { 'TeraBox - recovery needed' } else { 'TeraBox' }
        $tbState = Get-SafeProperty $tbCheck 'State' ''
        $tbErr = Get-SafeProperty $tbCheck 'Error' ''
        if ($tbState -eq 'Mounting') {
            $tbAccountText.Text = $tbRestoreStateLabel
            $tbErrorText.Visibility = 'Collapsed'
        } elseif ($tbState -eq 'Checking') {
            $tbAccountText.Text = 'Checking saved connection...'
            $tbErrorText.Visibility = 'Collapsed'
        } elseif ($tbState -eq 'AuthenticationExpired') {
            $tbAccountText.Text = 'Session expired. Click Connect to re-authenticate.'
            $tbErrorText.Text = if ($tbErr) { $tbErr } else { 'Session expired.' }
            $tbErrorText.Visibility = 'Visible'
        } elseif ($tbState -eq 'Error') {
            $tbAccountText.Text = 'Could not check saved connection.'
            $tbErrorText.Text = if ($tbErr) { $tbErr } else { 'Connection check failed.' }
            $tbErrorText.Visibility = 'Visible'
        } else {
            $tbAccountText.Text = 'Not connected'
            $tbErrorText.Visibility = 'Collapsed'
        }

        $tbStorageBar.Visibility = 'Collapsed'
        $tbQuotaText.Visibility = 'Collapsed'

        if ($tbState -eq 'Mounting') {
            $tbStatusText.Text = ([string][char]0x25CF + ' Restoring drive - ' + $tbRestoreStateLabel)
            $tbStatusText.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.PillWarning)
        } elseif ($tbState -eq 'Checking') {
            $tbStatusText.Text = ([string][char]0x25CF + ' Checking connection...')
            $tbStatusText.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.PillWarning)
        } else {
            $tbStatusText.Text = ([string][char]0x25CF + ' Disconnected')
            $tbStatusText.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextMuted)
        }

        $tbActionBtn.Content = 'Connect'
        $tbActionBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.Accent)
        $tbLetterCombo.IsEnabled = $true
        $tbExplorerBtn.IsEnabled = $false
        $tbUploadBtn.IsEnabled = $false
    }

    if ($tbStatus.MountState -and $tbStatus.MountState.State -eq 'Disconnecting') {
        $tbActionBtn.Content = 'Disconnecting...'
        $tbActionBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.PillWarning)
        $tbActionBtn.IsEnabled = $false
    } elseif ($tbStatus.IsMounted) {
        $tbStatusText.Text = ([string][char]0x25CF + ' Mounted (' + $tbStatus.DriveLetter + ':)')
        $tbStatusText.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.PillMounted)
        $tbActionBtn.Content = 'Disconnect'
        $tbActionBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.Danger)
        $tbActionBtn.IsEnabled = -not ($script:StartupAutoMountPending -or $script:StartupAutoMountWorker -or $script:ReconnectWorker)
        $tbLetterCombo.IsEnabled = $false
        $tbExplorerBtn.IsEnabled = $true
        $tbUploadBtn.IsEnabled = $true
    }

    $gdCheckState = [string](Get-SafeProperty $gdCheck 'State' 'Error')
    $tbCheckState = [string](Get-SafeProperty $tbCheck 'State' 'Error')
    $gdActionBtn.IsEnabled = (-not $script:StartupAutoMountPending -and -not $script:StartupAutoMountWorker -and -not $script:ReconnectWorker -and -not ($gdStatus.MountState -and $gdStatus.MountState.State -eq 'Disconnecting') -and ($gdCheckState -ne 'Checking' -or $gdStatus.IsMounted) -and -not (Test-LegacyMountBusy 'gdrive'))
    $tbActionBtn.IsEnabled = (-not $script:StartupAutoMountPending -and -not $script:StartupAutoMountWorker -and -not $script:ReconnectWorker -and -not ($tbStatus.MountState -and $tbStatus.MountState.State -eq 'Disconnecting') -and ($tbCheckState -ne 'Checking' -or $tbStatus.IsMounted) -and -not (Test-LegacyMountBusy 'terabox'))

    # 3. Dynamic Multi-Account Cards
    $showGoogleRecovery = $hasActiveLegacyGoogle -or ($gdStatus.MountState -and $gdStatus.MountState.State -in @('Mounting', 'Disconnecting', 'Error', 'AuthRequired'))
    $showTeraBoxRecovery = $hasActiveLegacyTeraBox -or ($tbStatus.MountState -and $tbStatus.MountState.State -in @('Mounting', 'Disconnecting', 'Error', 'AuthRequired'))
    $gdCard.Visibility = if ($showGoogleRecovery) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    $tbCard.Visibility = if ($showTeraBoxRecovery) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }

    $cardSignatureItems = [System.Collections.Generic.List[object]]::new()
    foreach ($account in $allAccounts) {
        $status = $accountUiStatuses[[string]$account.Id]
        $mountState = if ($status.MountState) { $status.MountState } elseif ($script:AccountMountStates.ContainsKey([string]$account.Id)) { $script:AccountMountStates[[string]$account.Id] } else { $null }
        $progress = $script:StartupAutoMountProgress
        if ($script:StartupAutoMountWorker -and $progress.AccountId -eq [string]$account.Id) {
            $mountState = [ordered]@{
                State = 'Mounting'
                Stage = [string]$progress.Stage
                StartedAt = if ($progress.StartedAt) { [DateTime]$progress.StartedAt } else { [DateTime]::UtcNow }
                Error = $null
            }
        }
        $storageRecord = @($script:AnalyticsStorageRecords | Where-Object { $_.AccountId -eq [string]$account.Id } | Select-Object -First 1)
        $cardSignatureItems.Add([pscustomobject]@{
            Id = [string]$account.Id
            ProviderId = [string]$account.ProviderId
            DisplayName = [string]$account.DisplayName
            Email = [string]$account.AccountEmail
            DriveLetter = [string]$account.DriveLetter
            IsMounted = [bool]$status.IsMounted
            IsReadOnly = [bool]$status.IsReadOnly
            MountState = if ($mountState) { [string]$mountState.State + '|' + [string]$mountState.Stage + '|' + [string]$mountState.Error } else { '' }
            MountElapsedBucket = if ($mountState -and $mountState.StartedAt) { [int][Math]::Floor(([DateTime]::UtcNow - [DateTime]$mountState.StartedAt).TotalSeconds / 5) } else { 0 }
            StorageUsed = if ($storageRecord.Count -gt 0) { [int64]$storageRecord[0].UsedBytes } else { -1 }
            StorageTotal = if ($storageRecord.Count -gt 0) { [int64]$storageRecord[0].TotalBytes } else { -1 }
            ResponseMs = if ($storageRecord.Count -gt 0) { [int]$storageRecord[0].ResponseMilliseconds } else { -1 }
        })
    }
    # Update Drives Summary Banner
    if ($drivesSummaryBanner -and $allAccounts) {
        $totalAccountsCount = $allAccounts.Count
        $mountedAccountsCount = @($allAccounts | Where-Object {
            $st = $accountUiStatuses[[string]$_.Id]
            $st -and $st.IsMounted
        }).Count
        $errorAccountsCount = @($allAccounts | Where-Object {
            $script:AccountMountStates.ContainsKey([string]$_.Id) -and $script:AccountMountStates[[string]$_.Id].State -eq 'Error'
        }).Count

        $bannerFill = if ($script:GlassState.Active -and $script:Palette.Name -eq 'Translucent') { $script:Palette.CardGlassBg } else { $script:Palette.CardBg }
        $drivesSummaryBanner.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($bannerFill)
        $drivesSummaryBanner.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBorder)

        if ($script:StartupAutoMountPending -or $script:StartupAutoMountWorker) {
            $bannerIcon.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.PillWarning)
            $bannerTitle.Text = "$mountedAccountsCount of $totalAccountsCount drives connected"
            $bannerSubtitle.Text = "Restoring cloud drives at startup... ($($script:StartupAutoMountProgress.Stage))"
        } elseif ($totalAccountsCount -gt 0) {
            if ($bannerLoopImg) { $bannerLoopImg.Visibility = [System.Windows.Visibility]::Collapsed }
            $bannerIcon.Visibility = [System.Windows.Visibility]::Visible
            if ($mountedAccountsCount -eq $totalAccountsCount) {
                $bannerIcon.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.PillMounted)
                $bannerTitle.Text = "All $totalAccountsCount drives connected"
                $bannerSubtitle.Text = "All virtual cloud drives are active in Windows File Explorer."
            } else {
                $bannerIcon.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($(if ($errorAccountsCount -gt 0) { $script:Palette.Danger } else { $script:Palette.PillWarning }))
                $bannerTitle.Text = "$mountedAccountsCount of $totalAccountsCount drives connected"
                $bannerSubtitle.Text = if ($errorAccountsCount -gt 0) { "$errorAccountsCount drive(s) encountered an error. Click Retry on the card." } else { "$($totalAccountsCount - $mountedAccountsCount) drive(s) ready to connect." }
            }
        } else {
            if ($bannerLoopImg) { $bannerLoopImg.Visibility = [System.Windows.Visibility]::Visible; $bannerIcon.Visibility = [System.Windows.Visibility]::Collapsed }
            $bannerIcon.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.TextMuted)
            $bannerTitle.Text = "No cloud drives connected"
            $bannerSubtitle.Text = "Loop is ready! Click '+ Add Cloud Disk' to mount Google Drive, TeraBox, or VPS."
        }

        $bannerChipsStack.Children.Clear()
        foreach ($acc in $allAccounts) {
            $st = $accountUiStatuses[[string]$acc.Id]
            $chipBorder = [System.Windows.Controls.Border]::new()
            $chipBorder.CornerRadius = [System.Windows.CornerRadius]::new(4)
            $chipBorder.Padding = [System.Windows.Thickness]::new(6, 2, 6, 2)
            $chipBorder.Margin = [System.Windows.Thickness]::new(3, 0, 0, 0)
            $chipColor = if ($st -and $st.IsMounted) { $script:Palette.PillMounted } elseif ($script:AccountMountStates.ContainsKey([string]$acc.Id) -and $script:AccountMountStates[[string]$acc.Id].State -eq 'Error') { $script:Palette.Danger } else { $script:Palette.TextMuted }
            $chipBorder.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($chipColor)
            $chipBorder.BorderThickness = [System.Windows.Thickness]::new(1)
            $chipLabel = New-Label ("$($acc.DriveLetter):") 10 $chipColor $true
            $chipBorder.Child = $chipLabel
            $bannerChipsStack.Children.Add($chipBorder) | Out-Null
        }
        if (Get-Command Update-HabitProgressCard -ErrorAction SilentlyContinue) {
            Update-HabitProgressCard -AccountsCount $totalAccountsCount
        }
    }

    function Invoke-AccountCardReorder([string]$TargetAccId, [int]$Direction) {
        $accounts = @(Get-CloudAccounts)
        $list = [System.Collections.Generic.List[string]]::new()
        if ($script:Settings.CardDisplayOrder -and $script:Settings.CardDisplayOrder.Count -gt 0) {
            foreach ($id in $script:Settings.CardDisplayOrder) { $list.Add([string]$id) }
        } else {
            foreach ($a in $accounts) { $list.Add([string]$a.Id) }
        }
        if (-not $list.Contains($TargetAccId)) { $list.Add($TargetAccId) }
        $idx = $list.IndexOf($TargetAccId)
        $newIdx = $idx + $Direction
        if ($newIdx -ge 0 -and $newIdx -lt $list.Count) {
            $temp = $list[$newIdx]
            $list[$newIdx] = $list[$idx]
            $list[$idx] = $temp
            $script:Settings.CardDisplayOrder = @($list.ToArray())
            Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
            $script:AccountCardsSignature = ''
            Update-AllUIState
        }
    }

    function Invoke-AccountCardDropReorder([string]$DraggedAccId, [string]$TargetAccId, [string]$Position = 'Above') {
        if (-not $DraggedAccId -or -not $TargetAccId -or $DraggedAccId -eq $TargetAccId) { return }
        $accounts = @(Get-CloudAccounts)
        $list = [System.Collections.Generic.List[string]]::new()
        if ($script:Settings.Contains('CardDisplayOrder') -and $script:Settings.CardDisplayOrder -and $script:Settings.CardDisplayOrder.Count -gt 0) {
            foreach ($id in $script:Settings.CardDisplayOrder) {
                if ((-not $list.Contains([string]$id)) -and (@($accounts | Where-Object { [string]$_.Id -eq [string]$id }).Count -gt 0)) {
                    $list.Add([string]$id)
                }
            }
        }
        foreach ($a in $accounts) {
            if (-not $list.Contains([string]$a.Id)) {
                $list.Add([string]$a.Id)
            }
        }
        if (-not $list.Contains($DraggedAccId) -or -not $list.Contains($TargetAccId)) { return }
        $list.Remove($DraggedAccId) | Out-Null
        $targetIdx = $list.IndexOf($TargetAccId)
        $insertIdx = if ($Position -eq 'Below') { $targetIdx + 1 } else { $targetIdx }
        if ($insertIdx -gt $list.Count) { $insertIdx = $list.Count }
        if ($insertIdx -lt 0) { $insertIdx = 0 }
        $list.Insert($insertIdx, $DraggedAccId)
        $script:Settings.CardDisplayOrder = @($list.ToArray())
        try {
            Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues
        } catch {
            Write-NSCloudLog -Severity 'Error' -Operation 'card-reorder' -Message "Failed to persist card display order: $($_.Exception.Message)"
            return
        }
        $script:AccountCardsSignature = ''
        Update-AllUIState
    }

    $cardDisplayOrderStr = if ($script:Settings.Contains('CardDisplayOrder') -and $script:Settings.CardDisplayOrder) { $script:Settings.CardDisplayOrder -join ',' } else { '' }
    $accountCardsSignature = $script:Palette.Name + '|' + $cardDisplayOrderStr + '|' + (ConvertTo-Json -InputObject @($cardSignatureItems.ToArray()) -Depth 4 -Compress)
    $refreshAccountCards = $accountCardsSignature -ne $script:AccountCardsSignature
    if ($refreshAccountCards) {
        $accountsStack.Children.Clear()
    if ($allAccounts -and $allAccounts.Count -gt 0) {
        $p = $script:Palette
        $secLabel = New-Label 'CLOUD DRIVES' 11 $p.TextSecondary $true
        $secLabel.Margin = [System.Windows.Thickness]::new(2, 6, 0, 8)
        $accountsStack.Children.Add($secLabel) | Out-Null

        $orderedAccounts = [System.Collections.Generic.List[object]]::new()
        if ($script:Settings.Contains('CardDisplayOrder') -and $script:Settings.CardDisplayOrder -and $script:Settings.CardDisplayOrder.Count -gt 0) {
            foreach ($ordId in $script:Settings.CardDisplayOrder) {
                $matched = @($allAccounts | Where-Object { [string]$_.Id -eq [string]$ordId })
                if ($matched.Count -gt 0) { $orderedAccounts.Add($matched[0]) }
            }
            foreach ($remAcc in $allAccounts) {
                if (-not ($script:Settings.CardDisplayOrder -contains [string]$remAcc.Id)) {
                    $orderedAccounts.Add($remAcc)
                }
            }
        } else {
            foreach ($remAcc in $allAccounts) { $orderedAccounts.Add($remAcc) }
        }

        foreach ($acc in $orderedAccounts) {
            $aCard = [System.Windows.Controls.Border]::new()
            $aCard.Tag = [string]$acc.Id
            $aCard.AllowDrop = $true
            $accountCardFill = if ($script:GlassState.Active -and $p.Name -eq 'Translucent') { $p.CardGlassBg } else { $p.CardBg }
            $aCard.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($accountCardFill)
            $aCard.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.CardBorder)
            $aCard.BorderThickness = [System.Windows.Thickness]::new(1)
            $aCard.CornerRadius = [System.Windows.CornerRadius]::new(8)
            $aCard.Padding = [System.Windows.Thickness]::new(10, 12, 14, 12)
            $aCard.Margin = [System.Windows.Thickness]::new(0, 0, 0, 10)

            $aCard.Add_DragEnter({
                param($s, $e)
                if ($e.Data.GetDataPresent([System.Windows.DataFormats]::FileDrop)) {
                    $e.Effects = [System.Windows.DragDropEffects]::Copy
                    $s.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.AccentPrimary)
                    $s.BorderThickness = [System.Windows.Thickness]::new(2)
                    $e.Handled = $true
                }
            })

            $aCard.Add_DragOver({
                param($s, $e)
                if ($e.Data.GetDataPresent([System.Windows.DataFormats]::FileDrop)) {
                    $e.Effects = [System.Windows.DragDropEffects]::Copy
                    $e.Handled = $true
                }
            })

            $aCard.Add_DragLeave({
                param($s, $e)
                $s.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBorder)
                $s.BorderThickness = [System.Windows.Thickness]::new(1)
            })

            $cardAccountRef = $acc
            $aCard.Add_Drop({
                param($s, $e)
                $s.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBorder)
                $s.BorderThickness = [System.Windows.Thickness]::new(1)

                if ($e.Data.GetDataPresent([System.Windows.DataFormats]::FileDrop)) {
                    $droppedFiles = [string[]]$e.Data.GetData([System.Windows.DataFormats]::FileDrop)
                    if ($droppedFiles -and $droppedFiles.Count -gt 0) {
                        try {
                            $dropResult = Add-CloudTransferDroppedItems `
                                -DestinationAccount $cardAccountRef `
                                -DroppedPaths $droppedFiles `
                                -ConflictAction 'Skip' `
                                -DeferRemotePreflight

                            $skipCount = [int]$dropResult.SkippedCount
                            $queuedCount = [int]$dropResult.QueuedCount
                            [void](Start-SelectedStagedCacheLinkWorker -Candidates $script:CachedPendingVfsFiles)
                            $newQueuedCount = [int](Get-SafeProperty $dropResult 'NewlyQueuedCount' $queuedCount)
                            $alreadyTrackedCount = [int](Get-SafeProperty $dropResult 'AlreadyTrackedCount' 0)

                            $summaryMsg = if ($newQueuedCount -gt 0 -and $alreadyTrackedCount -gt 0) {
                                "$newQueuedCount selected file(s) queued; $alreadyTrackedCount matching file(s) were already tracked. Cloud destination checks run in the background before transfer."
                            } elseif ($skipCount -gt 0 -and $queuedCount -gt 0 -and $alreadyTrackedCount -gt 0) {
                                "Deduplication: $skipCount file(s) already in cloud. $newQueuedCount new file(s) queued; $alreadyTrackedCount remaining file(s) already in the queue."
                            } elseif ($skipCount -gt 0 -and $queuedCount -gt 0) {
                                "Deduplication: $skipCount file(s) already in cloud (skipped). $queuedCount remaining file(s) queued for transfer."
                            } elseif ($skipCount -gt 0 -and $queuedCount -eq 0) {
                                "Deduplication: All $skipCount file(s) are already confirmed in the cloud. Zero transfers required."
                            } elseif ($alreadyTrackedCount -gt 0 -and $newQueuedCount -gt 0) {
                                "$newQueuedCount new file(s) queued; $alreadyTrackedCount matching file(s) were already queued."
                            } elseif ($alreadyTrackedCount -gt 0) {
                                "$alreadyTrackedCount matching file(s) are already queued. No duplicate jobs were created."
                            } elseif ($newQueuedCount -gt 0) {
                                "Queued $newQueuedCount selected file(s) for cloud transfer. The destination will be checked in the background before bytes are sent."
                            } else {
                                "Queued $queuedCount file(s) for cloud transfer."
                            }

                            if ($notifyIcon) {
                                try {
                                    $notifyIcon.ShowBalloonTip(4000, "NS Cloud Drive - Drag " + [string][char]0x0026 + " Drop", $summaryMsg, [System.Windows.Forms.ToolTipIcon]::Info)
                                } catch { }
                            }
                            Update-AllUIState
                        } catch {
                            if ($notifyIcon) {
                                try {
                                    $notifyIcon.ShowBalloonTip(5000, "NS Cloud Drive - Drop Error", $_.Exception.Message, [System.Windows.Forms.ToolTipIcon]::Warning)
                                } catch { }
                            }
                        }
                    }
                    $e.Handled = $true
                }
            })

            $aGrid = [System.Windows.Controls.Grid]::new()
            $aCard.Child = $aGrid
            $aColGrip = [System.Windows.Controls.ColumnDefinition]::new(); $aColGrip.Width = [System.Windows.GridLength]::Auto
            $aCol0 = [System.Windows.Controls.ColumnDefinition]::new(); $aCol0.Width = [System.Windows.GridLength]::Auto
            $aCol1 = [System.Windows.Controls.ColumnDefinition]::new(); $aCol1.Width = [System.Windows.GridLength]::new(1, [System.Windows.GridUnitType]::Star)
            $aCol2 = [System.Windows.Controls.ColumnDefinition]::new(); $aCol2.Width = [System.Windows.GridLength]::Auto
            $aGrid.ColumnDefinitions.Add($aColGrip)
            $aGrid.ColumnDefinitions.Add($aCol0)
            $aGrid.ColumnDefinitions.Add($aCol1)
            $aGrid.ColumnDefinitions.Add($aCol2)

            $aGripHandle = [System.Windows.Controls.Border]::new()
            $aGripHandle.Tag = [string]$acc.Id
            $aGripHandle.Width = 24
            $aGripHandle.Height = 36
            $aGripHandle.CornerRadius = [System.Windows.CornerRadius]::new(4)
            $aGripHandle.Padding = [System.Windows.Thickness]::new(2, 4, 2, 4)
            $aGripHandle.Margin = [System.Windows.Thickness]::new(0, 0, 10, 0)
            $aGripHandle.VerticalAlignment = 'Center'
            $aGripHandle.HorizontalAlignment = 'Center'
            $aGripHandle.Cursor = [System.Windows.Input.Cursors]::SizeAll
            $aGripHandle.ToolTip = 'Click and drag to reorder cloud drives'
            $aGripHandle.Background = [System.Windows.Media.Brushes]::Transparent

            $aGripHandle.Add_MouseEnter({
                param($s, $e)
                if (-not ($script:CardDragState -and $script:CardDragState.IsDragging)) {
                    $s.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.ButtonBg)
                }
            })
            $aGripHandle.Add_MouseLeave({
                param($s, $e)
                $s.Background = [System.Windows.Media.Brushes]::Transparent
            })

            $aGripIcon = New-Label ([string][char]0x2807 + [string][char]0x2807) 16 $p.TextMuted $false
            $aGripIcon.HorizontalAlignment = 'Center'
            $aGripIcon.VerticalAlignment = 'Center'
            $aGripIcon.IsHitTestVisible = $false
            $aGripHandle.Child = $aGripIcon

            $aCard.Add_PreviewMouseLeftButtonDown({
                param($s, $e)
                # Check if click originated inside an interactive control
                $isInteractive = $false
                $cur = $e.OriginalSource
                while ($cur -and $cur -ne $s) {
                    if ($cur -is [System.Windows.Controls.Primitives.ButtonBase] -or
                        $cur -is [System.Windows.Controls.ComboBox] -or
                        $cur -is [System.Windows.Controls.TextBox] -or
                        $cur -is [System.Windows.Controls.PasswordBox] -or
                        $cur -is [System.Windows.Controls.CheckBox] -or
                        $cur -is [System.Windows.Controls.Primitives.ScrollBar] -or
                        $cur -is [System.Windows.Controls.Primitives.Thumb]) {
                        $isInteractive = $true
                        break
                    }
                    $parent = $null
                    try {
                        if ($cur -is [System.Windows.Media.Visual] -or $cur -is [System.Windows.Media.Media3D.Visual3D]) {
                            $parent = [System.Windows.Media.VisualTreeHelper]::GetParent($cur)
                        }
                    } catch { }
                    if (-not $parent -and ($cur -is [System.Windows.FrameworkElement] -or $cur -is [System.Windows.FrameworkContentElement])) {
                        $parent = $cur.Parent
                    }
                    $cur = $parent
                }
                if ($isInteractive) { return }

                $script:CardDragState.StartPoint = $e.GetPosition($window)
                $script:CardDragState.DraggedAccId = [string]$s.Tag
                $script:CardDragState.DraggedCard = $s
                $script:CardDragState.TargetAccId = ''
                $script:CardDragState.TargetCard = $null
                $script:CardDragState.DropPosition = 'None'
                $script:CardDragState.IsDragging = $false
                $s.CaptureMouse() | Out-Null
                $e.Handled = $true
            })

            $aCard.Add_MouseMove({
                param($mSender, $mArgs)
                if (-not $mSender.IsMouseCaptured) { return }
                if ($mArgs.LeftButton -ne [System.Windows.Input.MouseButtonState]::Pressed) { return }
                if ($null -eq $script:CardDragState.StartPoint) { return }

                $currPoint = $mArgs.GetPosition($window)
                $diff = $currPoint - $script:CardDragState.StartPoint
                $dragThresholdH = [System.Windows.SystemParameters]::MinimumHorizontalDragDistance
                $dragThresholdV = [System.Windows.SystemParameters]::MinimumVerticalDragDistance

                if (-not $script:CardDragState.IsDragging) {
                    if ([Math]::Abs($diff.X) -ge $dragThresholdH -or [Math]::Abs($diff.Y) -ge $dragThresholdV) {
                        $script:CardDragState.IsDragging = $true
                        if ($script:CardDragState.DraggedCard) {
                            $script:CardDragState.DraggedCard.Opacity = 0.50
                            if ($script:CardDragState.DraggedCard -is [System.Windows.FrameworkElement]) {
                                $script:CardDragState.DraggedCard.Cursor = [System.Windows.Input.Cursors]::SizeAll
                            }
                        }
                    }
                }

                if (-not $script:CardDragState.IsDragging) { return }

                if ($mainScroll) {
                    try {
                        $scrollPos = $mArgs.GetPosition($mainScroll)
                        $scrollH = $mainScroll.ActualHeight
                        if ($scrollH -gt 0) {
                            if ($scrollPos.Y -lt 40 -and $scrollPos.Y -gt -30) {
                                $mainScroll.ScrollToVerticalOffset($mainScroll.VerticalOffset - 12)
                            } elseif ($scrollPos.Y -gt ($scrollH - 40) -and $scrollPos.Y -lt ($scrollH + 30)) {
                                $mainScroll.ScrollToVerticalOffset($mainScroll.VerticalOffset + 12)
                            }
                        }
                    } catch { }
                }

                $cardBorders = [System.Collections.Generic.List[System.Windows.Controls.Border]]::new()
                $cardList = [System.Collections.Generic.List[string]]::new()
                foreach ($ch in $accountsStack.Children) {
                    if ($ch -is [System.Windows.Controls.Border] -and $ch.Tag) {
                        $cardBorders.Add($ch)
                        $cardList.Add([string]$ch.Tag)
                    }
                }

                $targetCard = $null
                $targetTop = 0.0
                $targetH = 0.0
                $ptrY = $mArgs.GetPosition($accountsStack).Y
                $minDist = [double]::MaxValue

                for ($ci = 0; $ci -lt $cardBorders.Count; $ci++) {
                    $c = $cardBorders[$ci]
                    try {
                        $cTop = $c.TransformToAncestor($accountsStack).Transform([System.Windows.Point]::new(0, 0)).Y
                        $cH = $c.ActualHeight
                        if ($cH -le 0) { $cH = $c.RenderSize.Height }
                        $cMid = $cTop + ($cH / 2.0)

                        if ($ptrY -ge $cTop -and $ptrY -le ($cTop + $cH)) {
                            $targetCard = $c
                            $targetTop = $cTop
                            $targetH = $cH
                            break
                        }

                        $dist = [Math]::Abs($ptrY - $cMid)
                        if ($dist -lt $minDist) {
                            $minDist = $dist
                            $targetCard = $c
                            $targetTop = $cTop
                            $targetH = $cH
                        }
                    } catch { }
                }

                $dropPos = 'None'
                if ($targetCard -and $targetCard.Tag) {
                    $draggedIdx = $cardList.IndexOf([string]$script:CardDragState.DraggedAccId)
                    $targetIdx = $cardList.IndexOf([string]$targetCard.Tag)
                    if ($draggedIdx -ge 0 -and $targetIdx -ge 0 -and $draggedIdx -ne $targetIdx) {
                        if ($draggedIdx -lt $targetIdx) {
                            if ($ptrY -gt ($targetTop + ($targetH * 0.25))) {
                                $dropPos = 'Below'
                            } else {
                                $dropPos = 'Above'
                            }
                        } else {
                            if ($ptrY -lt ($targetTop + ($targetH * 0.75))) {
                                $dropPos = 'Above'
                            } else {
                                $dropPos = 'Below'
                            }
                        }
                    }
                }

                $accentBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.Accent)
                $cardBorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBorder)
                $t1 = [System.Windows.Thickness]::new(1)
                $tAbove = [System.Windows.Thickness]::new(1, 3, 1, 1)
                $tBelow = [System.Windows.Thickness]::new(1, 1, 1, 3)

                if ($targetCard -and $script:CardDragState.DraggedCard -and $targetCard -eq $script:CardDragState.DraggedCard) {
                    $script:CardDragState.TargetAccId = ''
                    $script:CardDragState.TargetCard = $null
                    $script:CardDragState.DropPosition = 'None'

                    foreach ($child in $cardBorders) {
                        if ($child -eq $script:CardDragState.DraggedCard) {
                            $child.Opacity = 0.50
                            $child.BorderBrush = $accentBrush
                            $child.BorderThickness = $t1
                        } else {
                            $child.Opacity = 1.0
                            $child.BorderBrush = $cardBorderBrush
                            $child.BorderThickness = $t1
                        }
                    }
                } elseif ($targetCard -and ($dropPos -eq 'Above' -or $dropPos -eq 'Below')) {
                    $script:CardDragState.TargetAccId = [string]$targetCard.Tag
                    $script:CardDragState.TargetCard = $targetCard
                    $script:CardDragState.DropPosition = $dropPos

                    foreach ($child in $cardBorders) {
                        if ($child -eq $script:CardDragState.DraggedCard) {
                            $child.Opacity = 0.50
                            $child.BorderBrush = $accentBrush
                            $child.BorderThickness = $t1
                        } elseif ($child -eq $targetCard) {
                            $child.Opacity = 1.0
                            $child.BorderBrush = $accentBrush
                            $child.BorderThickness = if ($dropPos -eq 'Above') { $tAbove } else { $tBelow }
                        } else {
                            $child.Opacity = 1.0
                            $child.BorderBrush = $cardBorderBrush
                            $child.BorderThickness = $t1
                        }
                    }
                } else {
                    $script:CardDragState.TargetAccId = ''
                    $script:CardDragState.TargetCard = $null
                    $script:CardDragState.DropPosition = 'None'

                    foreach ($child in $cardBorders) {
                        if ($child -eq $script:CardDragState.DraggedCard) {
                            $child.Opacity = 0.50
                            $child.BorderBrush = $accentBrush
                            $child.BorderThickness = $t1
                        } else {
                            $child.Opacity = 1.0
                            $child.BorderBrush = $cardBorderBrush
                            $child.BorderThickness = $t1
                        }
                    }
                }
            })

            $aCard.Add_PreviewMouseLeftButtonUp({
                param($s, $e)
                if ($s -is [System.Windows.FrameworkElement]) {
                    $s.Cursor = $null
                }
                $wasDragging = [bool]$script:CardDragState.IsDragging
                $draggedId   = [string]$script:CardDragState.DraggedAccId
                $targetId    = [string]$script:CardDragState.TargetAccId
                $pos         = [string]$script:CardDragState.DropPosition

                if ($s.IsMouseCaptured) {
                    $s.ReleaseMouseCapture()
                }

                if ($accountsStack) {
                    $cb = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBorder)
                    $t1 = [System.Windows.Thickness]::new(1)
                    foreach ($child in $accountsStack.Children) {
                        if ($child -is [System.Windows.Controls.Border]) {
                            $child.Opacity = 1.0
                            $child.BorderBrush = $cb
                            $child.BorderThickness = $t1
                        }
                    }
                }

                $script:CardDragState.IsDragging   = $false
                $script:CardDragState.StartPoint   = $null
                $script:CardDragState.DraggedAccId = ''
                $script:CardDragState.TargetAccId  = ''
                $script:CardDragState.TargetCard   = $null
                $script:CardDragState.DraggedCard  = $null
                $script:CardDragState.DropPosition = 'None'

                if ($wasDragging -and $draggedId -and $targetId -and $draggedId -ne $targetId -and ($pos -eq 'Above' -or $pos -eq 'Below')) {
                    Invoke-AccountCardDropReorder -DraggedAccId $draggedId -TargetAccId $targetId -Position $pos
                }
            })

            $aCard.Add_LostMouseCapture({
                param($s, $e)
                if ($s -is [System.Windows.FrameworkElement]) {
                    $s.Cursor = $null
                }
                if ($accountsStack) {
                    $cb = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.CardBorder)
                    $t1 = [System.Windows.Thickness]::new(1)
                    foreach ($child in $accountsStack.Children) {
                        if ($child -is [System.Windows.Controls.Border]) {
                            $child.Opacity = 1.0
                            $child.BorderBrush = $cb
                            $child.BorderThickness = $t1
                        }
                    }
                }
                $script:CardDragState.IsDragging   = $false
                $script:CardDragState.StartPoint   = $null
                $script:CardDragState.DraggedAccId = ''
                $script:CardDragState.TargetAccId  = ''
                $script:CardDragState.TargetCard   = $null
                $script:CardDragState.DraggedCard  = $null
                $script:CardDragState.DropPosition = 'None'
            })

            [System.Windows.Controls.Grid]::SetColumn($aGripHandle, 0)
            $aGrid.Children.Add($aGripHandle) | Out-Null

            $aDiskIcon = New-AccountDiskIcon $acc.ProviderId
            [System.Windows.Controls.Grid]::SetColumn($aDiskIcon, 1)
            $aGrid.Children.Add($aDiskIcon) | Out-Null

            $aInfoStack = [System.Windows.Controls.StackPanel]::new()
            $aInfoStack.VerticalAlignment = 'Center'
            [System.Windows.Controls.Grid]::SetColumn($aInfoStack, 2)
            $aGrid.Children.Add($aInfoStack) | Out-Null

            $aProviderName = switch ([string]$acc.ProviderId) {
                'gdrive' { 'Google Drive'; break }
                'terabox' { 'TeraBox'; break }
                default { 'Unknown provider' }
            }
            $aProviderLabel = New-Label $aProviderName 11 $p.TextMuted $true
            $aInfoStack.Children.Add($aProviderLabel) | Out-Null
            $aName = New-Label $acc.DisplayName 15 $p.TextPrimary $true
            $aInfoStack.Children.Add($aName) | Out-Null

            $aEmailText = if ($acc.AccountEmail) { $acc.AccountEmail } else { 'Drive: ' + $acc.DriveLetter + ':' }
            $aEmail = New-Label $aEmailText 11 $p.TextSecondary
            $aEmail.Margin = [System.Windows.Thickness]::new(0, 1, 0, 6)
            $aInfoStack.Children.Add($aEmail) | Out-Null
            $aStorageRecord = @($script:AnalyticsStorageRecords | Where-Object { $_.AccountId -eq [string]$acc.Id } | Select-Object -First 1)
            $aStorageText = if ($aStorageRecord.Count -gt 0) {
                $quota = $aStorageRecord[0]
                $freeBytes = [Math]::Max([int64]0, ([int64]$quota.TotalBytes - [int64]$quota.UsedBytes))
                "Storage: $(Format-AnalyticsBytes ([int64]$quota.UsedBytes)) used / $(Format-AnalyticsBytes $freeBytes) free | $($quota.ResponseMilliseconds) ms response"
            } else {
                'Storage: open Analytics to check verified quota'
            }
            $aStorage = New-Label $aStorageText 11 $p.TextSecondary
            $aStorage.Margin = [System.Windows.Thickness]::new(0, 0, 0, 6)
            $aInfoStack.Children.Add($aStorage) | Out-Null

            $aActionRow = [System.Windows.Controls.StackPanel]::new()
            $aActionRow.Orientation = 'Horizontal'
            $aActionRow.VerticalAlignment = 'Center'
            $aInfoStack.Children.Add($aActionRow) | Out-Null

            $aStatus = Get-CachedUiDriveStatus -AccountId $acc.Id -ProviderId $acc.ProviderId -DriveLetter $acc.DriveLetter
            $aMountState = if ($aStatus.MountState) { $aStatus.MountState } elseif ($script:AccountMountStates.ContainsKey([string]$acc.Id)) { $script:AccountMountStates[[string]$acc.Id] } else { $null }
            if ($script:StartupAutoMountPending -and -not $aStatus.IsMounted -and [bool]$acc.AutoMount) {
                $aMountState = [ordered]@{
                    State = 'Waiting'
                    Stage = 'Waiting for startup restoration'
                    StartedAt = [DateTime]::UtcNow
                    Error = $null
                }
            } elseif ($script:StartupAutoMountWorker -and [bool]$acc.AutoMount -and -not $aStatus.IsMounted) {
                $prog = $script:StartupAutoMountProgress
                if ($prog.AccountStages -and $prog.AccountStages.ContainsKey([string]$acc.Id)) {
                    $st = $prog.AccountStages[[string]$acc.Id]
                    $aMountState = [ordered]@{
                        State = [string]$st.State
                        Stage = [string]$st.Stage
                        StartedAt = if ($st.StageStartedAt) { [DateTime]$st.StageStartedAt } else { [DateTime]::UtcNow }
                        Error = [string]$st.Error
                    }
                } elseif ($prog.AccountId -eq [string]$acc.Id) {
                    $aMountState = [ordered]@{
                        State = 'Mounting'
                        Stage = [string]$prog.Stage
                        StartedAt = if ($prog.StartedAt) { [DateTime]$prog.StartedAt } else { [DateTime]::UtcNow }
                        Error = $null
                    }
                } else {
                    $aMountState = [ordered]@{
                        State = 'Queued'
                        Stage = 'Queued'
                        StartedAt = [DateTime]::UtcNow
                        Error = $null
                    }
                }
            }

            $aBtn = [System.Windows.Controls.Button]::new()
            $aBtn.Padding = [System.Windows.Thickness]::new(16, 5, 16, 5)
            $aBtn.Height = 28
            $aBtn.MinWidth = 85
            $aBtn.FontWeight = [System.Windows.FontWeights]::SemiBold
            $aBtn.FontSize = 12
            $aBtn.BorderThickness = [System.Windows.Thickness]::new(0)
            $aBtn.Cursor = [System.Windows.Input.Cursors]::Hand

            $aBtn.Tag = [string]$acc.Id
            if ($aMountState -and $aMountState.State -eq 'Disconnecting') {
                $aBtn.Content = 'Disconnecting...'
                $aBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.Danger)
                $aBtn.Foreground = [System.Windows.Media.Brushes]::White
            } elseif ($aStatus.IsMounted) {
                $aBtn.Content = 'Disconnect'
                $aBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.Danger)
                $aBtn.Foreground = [System.Windows.Media.Brushes]::White
            } else {
                $aBtn.Content = if ($aMountState -and $aMountState.State -in @('Mounting', 'Checking')) { 'Mounting...' } elseif ($aMountState -and $aMountState.State -eq 'Queued') { 'Queued' } elseif ($aMountState -and $aMountState.State -eq 'Waiting') { 'Waiting...' } elseif ($aMountState -and $aMountState.State -in @('Error', 'AuthRequired')) { 'Retry' } else { 'Connect' }
                $aBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($p.Accent)
                $aBtn.Foreground = [System.Windows.Media.Brushes]::White
            }
            $aBtn.Add_Click({
                param($sender, $eventArgs)
                $selectedAccount = Get-CloudAccount -AccountId ([string]$sender.Tag)
                if (-not $selectedAccount) { return }
                $state = if ($script:AccountMountStates.ContainsKey([string]$selectedAccount.Id)) { $script:AccountMountStates[[string]$selectedAccount.Id] } else { $null }
                if ($state -and $state.State -in @('Mounting', 'Disconnecting')) { return }
                $selectedStatus = Get-CachedUiDriveStatus -ProviderId ([string]$selectedAccount.ProviderId) -AccountId ([string]$selectedAccount.Id) -DriveLetter ([string]$selectedAccount.DriveLetter)
                try {
                    Set-CloudAccountMountRequested -AccountId ([string]$selectedAccount.Id) -Requested:(-not $selectedStatus.IsMounted)
                } catch {
                    [System.Windows.MessageBox]::Show('The connection preference could not be saved.', 'NS Cloud Drive') | Out-Null
                    return
                }
                if ($selectedStatus.IsMounted) {
                    $started = Start-ScopedDriveDisconnect -ProviderId ([string]$selectedAccount.ProviderId) -AccountId ([string]$selectedAccount.Id) -DriveLetter ([string]$selectedAccount.DriveLetter)
                    if (-not $started) {
                        try {
                            Set-CloudAccountMountRequested -AccountId ([string]$selectedAccount.Id) -Requested:([bool]$selectedAccount.MountRequested)
                        } catch {
                            [System.Windows.MessageBox]::Show('The previous connection preference could not be restored.', 'NS Cloud Drive') | Out-Null
                        }
                        return
                    }
                } else {
                    $null = $script:ManualMountRequests.Add([string]$selectedAccount.Id)
                    Invoke-AutoReconnectWatchdog -AccountId ([string]$selectedAccount.Id)
                }
                Update-AllUIState
            })
            $aActionRow.Children.Add($aBtn) | Out-Null
            $aBtn.IsEnabled = -not ($aMountState -and $aMountState.State -in @('Mounting', 'Disconnecting', 'Checking', 'Queued', 'Waiting'))

            $aInLabel = New-Label 'in' 12 $p.TextSecondary
            $aInLabel.VerticalAlignment = 'Center'
            $aInLabel.Margin = [System.Windows.Thickness]::new(8, 0, 8, 0)
            $aActionRow.Children.Add($aInLabel) | Out-Null

            $aCombo = [System.Windows.Controls.ComboBox]::new()
            $aCombo.Tag = [string]$acc.Id
            $aCombo.Width = 56
            $aCombo.Height = 28
            $aCombo.VerticalContentAlignment = 'Center'
            $aCombo.IsEnabled = (-not $aStatus.IsMounted)
            foreach ($l in $driveLetters) { [void]$aCombo.Items.Add("$($l):") }
            $aCombo.SelectedItem = "$($acc.DriveLetter):"
            $aCombo.Add_SelectionChanged({
                param($sender, $eventArgs)
                if ($sender.SelectedItem) {
                    $selectedAccount = Get-CloudAccount -AccountId ([string]$sender.Tag)
                    if (-not $selectedAccount) { return }
                    $mountState = if ($script:AccountMountStates.ContainsKey([string]$selectedAccount.Id)) { $script:AccountMountStates[[string]$selectedAccount.Id] } else { $null }
                    if ($mountState -and $mountState.State -in @('Mounting', 'Disconnecting')) {
                        $sender.SelectedItem = "$([string]$selectedAccount.DriveLetter):"
                        return
                    }
                    $sel = $sender.SelectedItem.ToString().TrimEnd(':')
                    $previousLetter = [string]$selectedAccount.DriveLetter
                    if ($sel -eq $previousLetter) { return }
                    $updatedAccount = @{} + $selectedAccount
                    $updatedAccount.DriveLetter = $sel
                    try {
                        # Persist first: if another account owns that letter the
                        # save is rejected, the combo reverts, and the card keeps
                        # its previous letter everywhere.
                        Update-CloudAccount -Account $updatedAccount | Out-Null
                        Remove-ProviderExplorerIcon -ProviderId ([string]$selectedAccount.ProviderId) -DriveLetter $previousLetter
                        Register-ProviderExplorerIcon -ProviderId ([string]$selectedAccount.ProviderId) -DriveLetter $sel
                    } catch {
                        $sender.SelectedItem = "${previousLetter}:"
                        [System.Windows.MessageBox]::Show((Format-SanitizedDiagnosticMessage $_.Exception.Message), 'Drive letter unavailable', [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Warning) | Out-Null
                    }
                }
            })
            $aActionRow.Children.Add($aCombo) | Out-Null

            $aExpBtn = New-QuickIconButton ([char]::ConvertFromUtf32(0x1F4C1)) 'Open in Windows File Explorer'
            $aExpBtn.Tag = [string]$acc.Id
            $aExpBtn.IsEnabled = $aStatus.IsMounted
            $aExpBtn.Add_Click({
                param($sender, $eventArgs)
                $selectedAccount = Get-CloudAccount -AccountId ([string]$sender.Tag)
                if ($selectedAccount) { Start-ExplorerWindow ($selectedAccount.DriveLetter + ':\') }
            })
            $aActionRow.Children.Add($aExpBtn) | Out-Null

            $aSetBtn = New-QuickIconButton ([string][char]0x2699) 'Account Options'
            $aSetBtn.Tag = [string]$acc.Id
            $aSetBtn.Add_Click({
                param($sender, $eventArgs)
                $selectedAccount = Get-CloudAccount -AccountId ([string]$sender.Tag)
                if (-not $selectedAccount) { return }
                $previous = @{} + $selectedAccount
                $wasMounted = (Get-CachedUiDriveStatus -AccountId $previous.Id -ProviderId $previous.ProviderId -DriveLetter $previous.DriveLetter).IsMounted
                $savedAcc = Show-CloudAccountSetupModal -Owner $window -ProviderId $selectedAccount.ProviderId -InitialAccount $selectedAccount -Theme $script:Settings.Theme
                if ($savedAcc) {
                    $mountOptionsChanged = ($previous.DisplayName -ne $savedAcc.DisplayName) -or
                        ($previous.DriveLetter -ne $savedAcc.DriveLetter) -or
                        ([bool]$previous.ReadOnly -ne [bool]$savedAcc.ReadOnly) -or
                        ($previous.CacheDirectory -ne $savedAcc.CacheDirectory) -or
                        ([int]$previous.CacheMaxGigabytes -ne [int]$savedAcc.CacheMaxGigabytes)
                    if ($wasMounted -and $mountOptionsChanged) {
                        [void](Start-ScopedDriveDisconnect -ProviderId ([string]$previous.ProviderId) -AccountId ([string]$previous.Id) -DriveLetter ([string]$previous.DriveLetter) -ReconnectAfterSuccess)
                    }
                    Update-AllUIState
                }
            })
            $aActionRow.Children.Add($aSetBtn) | Out-Null

            $aUpBtn = New-QuickIconButton ([string][char]0x2191) 'Upload Files'
            $aUpBtn.Tag = [string]$acc.Id
            $aUpBtn.IsEnabled = $aStatus.IsMounted
            $aUpBtn.Add_Click({
                param($sender, $eventArgs)
                $selectedAccount = Get-CloudAccount -AccountId ([string]$sender.Tag)
                if ($selectedAccount) { Show-UploadDialog -DriveLetter $selectedAccount.DriveLetter -ParentWindow $window }
            })
            $aActionRow.Children.Add($aUpBtn) | Out-Null

            if ($acc.ProviderId -eq 'vps') {
                $aAgentBtn = New-QuickIconButton ([string][char]0x21C5) 'Agent Fast Transfer (Local <-> VPS)'
                $aAgentBtn.Tag = [string]$acc.Id
                $aAgentBtn.Add_Click({
                    param($sender, $eventArgs)
                    if (Get-Command 'Show-AgentTransferDialog' -ErrorAction SilentlyContinue) {
                        Show-AgentTransferDialog -Owner $window -InitialAccountId ([string]$sender.Tag) -Theme $script:Settings.Theme
                    }
                })
                $aActionRow.Children.Add($aAgentBtn) | Out-Null
            }

            $aRemBtn = New-QuickIconButton ([string][char]0x2715) 'Disconnect and Remove'
            $aRemBtn.Tag = [string]$acc.Id
            $aRemBtn.Add_Click({
                param($sender, $eventArgs)
                # Never tear an account down while a startup restore or reconnect
                # worker may be saving/mounting it concurrently; the worker would
                # resurrect a phantom mount for a deleted account.
                if ($script:StartupAutoMountPending -or $script:StartupAutoMountWorker -or $script:ReconnectWorker) { return }
                $selectedAccount = Get-CloudAccount -AccountId ([string]$sender.Tag)
                if (-not $selectedAccount) { return }
                [void](Start-ScopedDriveDisconnect -ProviderId ([string]$selectedAccount.ProviderId) -AccountId ([string]$selectedAccount.Id) -DriveLetter ([string]$selectedAccount.DriveLetter) -RemoveAccount)
                Update-AllUIState
            })
            $aRemBtn.IsEnabled = -not ($aMountState -and $aMountState.State -in @('Mounting', 'Disconnecting'))
            $aActionRow.Children.Add($aRemBtn) | Out-Null

            # Col 3: Status
            $aRightStack = [System.Windows.Controls.StackPanel]::new()
            $aRightStack.VerticalAlignment = 'Center'
            $aRightStack.HorizontalAlignment = 'Right'
            $aRightStack.Width = 220
            $aRightStack.Margin = [System.Windows.Thickness]::new(12, 0, 0, 0)
            [System.Windows.Controls.Grid]::SetColumn($aRightStack, 3)
            $aGrid.Children.Add($aRightStack) | Out-Null

            $mountElapsed = if ($aMountState -and $aMountState.StartedAt) { [Math]::Max(0, [int]([DateTime]::UtcNow - [DateTime]$aMountState.StartedAt).TotalSeconds) } else { 0 }
            # Surface the mount's real access mode: IsReadOnly comes from the
            # running rclone process's command line, so '(read-only)' reflects
            # what actually applies to this drive, not just the saved setting.
            $roSuffix = if ($aStatus.IsReadOnly) { ' (read-only)' } else { '' }
            $pillText = if ($aMountState -and $aMountState.State -eq 'Disconnecting') {
                [string][char]0x25CF + ' Disconnecting (' + $mountElapsed + 's)'
            } elseif ($aStatus.IsMounted) {
                [string][char]0x25CF + ' Mounted (' + $aStatus.DriveLetter + ':' + $roSuffix + ')'
            } elseif ($aMountState -and $aMountState.State -eq 'Waiting') {
                [string][char]0x25CF + ' Waiting for startup restoration'
            } elseif ($aMountState -and $aMountState.State -eq 'Queued') {
                [string][char]0x25CF + ' Queued'
            } elseif ($aMountState -and $aMountState.State -eq 'Checking') {
                [string][char]0x25CF + ' Checking existing mount (' + $mountElapsed + 's)'
            } elseif ($aMountState -and $aMountState.State -eq 'Mounting') {
                $mountStage = if ($aMountState.Stage) { [string]$aMountState.Stage } else { 'Mounting' }
                [string][char]0x25CF + ' ' + $mountStage + ' (' + $mountElapsed + 's)'
            } elseif ($aMountState -and $aMountState.State -eq 'Error') {
                [string][char]0x25CF + ' Connection failed'
            } elseif ($aMountState -and $aMountState.State -eq 'AuthRequired') {
                [string][char]0x25CF + ' Sign-in required'
            } else {
                [string][char]0x25CF + ' Ready to connect'
            }
            $pillColor = if ($aMountState -and $aMountState.State -eq 'Disconnecting') {
                $p.PillWarning
            } elseif ($aStatus.IsMounted) {
                $p.PillMounted
            } elseif ($aMountState -and $aMountState.State -eq 'Error') {
                $p.Danger
            } elseif ($aMountState -and $aMountState.State -in @('Mounting', 'Checking', 'Queued')) {
                $p.PillWarning
            } elseif ($aMountState -and $aMountState.State -eq 'AuthRequired') {
                $p.PillWarning
            } elseif ($aMountState -and $aMountState.State -eq 'Waiting') {
                $p.TextMuted
            } else {
                $p.PillConnected
            }
            $aStatusLbl = New-Label $pillText 11 $pillColor $true
            $aStatusLbl.HorizontalAlignment = 'Right'
            if ($aMountState -and $aMountState.Error) {
                $aStatusLbl.ToolTip = [string]$aMountState.Error
            } elseif ($aMountState -and $aMountState.State -eq 'AuthRequired') {
                $aStatusLbl.ToolTip = 'Google Drive authorization expired or revoked. Please reconnect your account.'
            }
            $aRightStack.Children.Add($aStatusLbl) | Out-Null

            $accountsStack.Children.Add($aCard) | Out-Null
        }
    }
        $script:AccountCardsSignature = $accountCardsSignature
    }
}

# ==============================================================================
# ACTION EVENT HANDLERS
# ==============================================================================

function Show-UploadDialog([string]$DriveLetter, [System.Windows.Window]$ParentWindow) {
    $cleanLetter = $DriveLetter.ToUpperInvariant().TrimEnd(':').TrimEnd('\')
    $driveRoot = $cleanLetter + ':\'
    if (-not (Test-Path -LiteralPath $driveRoot)) {
        [System.Windows.MessageBox]::Show('Drive ' + $driveRoot + ' is not mounted or accessible. Please mount the drive first.', 'Upload to Cloud Drive', [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Warning) | Out-Null
        return
    }

    $dlg = [Microsoft.Win32.OpenFileDialog]::new()
    $dlg.Title = 'Select File(s) to Upload to ' + $cleanLetter + ':'
    $dlg.Multiselect = $true
    $dlg.CheckFileExists = $true

    $res = $dlg.ShowDialog($ParentWindow)
    if ($res -eq $true -and $dlg.FileNames.Length -gt 0) {
        $selectedPaths = [System.Collections.Generic.List[string]]::new()
        $failed = 0
        $errMsgs = @()

        # Resolve associated cloud account for pre-flight verification
        $matchingAccount = $null
        try {
            $accounts = Get-CloudAccounts
            foreach ($a in $accounts) {
                if ($a.DriveLetter -and $a.DriveLetter.ToUpperInvariant().TrimEnd(':') -eq $cleanLetter) {
                    $matchingAccount = $a
                    break
                }
            }
        } catch { }
        if (-not $matchingAccount) {
            if ($cleanLetter -eq $script:GDriveLetter) {
                $matchingAccount = @{ ProviderId = 'gdrive'; DisplayName = 'Google Drive'; Id = '' }
            } elseif ($cleanLetter -eq $script:TeraBoxLetter) {
                $matchingAccount = @{ ProviderId = 'terabox'; DisplayName = 'TeraBox'; Id = '' }
            }
        }

        foreach ($srcFile in $dlg.FileNames) {
            try {
                $fi = [System.IO.FileInfo]::new($srcFile)
                $selectedPaths.Add($fi.FullName)
            } catch {
                $failed++
                $errMsgs += "$([System.IO.Path]::GetFileName($srcFile)): $(Format-SanitizedDiagnosticMessage $_.Exception.Message)"
            }
        }

        $queued = 0
        $alreadyTracked = 0
        if ($selectedPaths.Count -gt 0) {
            try {
                $dropResult = Add-CloudTransferDroppedItems `
                    -DestinationAccount $matchingAccount `
                    -DroppedPaths ([string[]]$selectedPaths.ToArray()) `
                    -ConflictAction 'Skip' `
                    -BatchName ('Selected upload ' + [DateTime]::Now.ToString('yyyy-MM-dd HH:mm')) `
                    -DeferRemotePreflight
                $queued = [int](Get-SafeProperty $dropResult 'NewlyQueuedCount' (Get-SafeProperty $dropResult 'QueuedCount' 0))
                $alreadyTracked = [int](Get-SafeProperty $dropResult 'AlreadyTrackedCount' 0)
                [void](Start-SelectedStagedCacheLinkWorker -Candidates $script:CachedPendingVfsFiles)
                if (Get-Command Request-CloudTransferQueueProcessing -ErrorAction SilentlyContinue) {
                    [void](Request-CloudTransferQueueProcessing)
                }
                Update-AllUIState
            } catch {
                $failed += $selectedPaths.Count
                $errMsgs += Format-SanitizedDiagnosticMessage $_.Exception.Message
            }
        }

        if ($queued -gt 0 -or $alreadyTracked -gt 0) {
            $providerName = [string](Get-SafeProperty $matchingAccount 'DisplayName' (Get-SafeProperty $matchingAccount 'ProviderId' 'cloud provider'))
            $msg = "Queued $queued selected file(s) for $providerName; $alreadyTracked matching file(s) were already tracked.`n`n" +
                   "The transfer checks provider limits and the cloud destination before sending, then skips exact matches. Only files from this selection are queued. The original local files are left in place."
            if ($failed -gt 0) { $msg += "`n`nRejected / Failed: $failed file(s)`n`nDetails:`n" + ($errMsgs -join "`n") }
            [System.Windows.MessageBox]::Show($msg, 'Files Queued for Cloud Upload', [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Information) | Out-Null
        } elseif ($failed -gt 0) {
            $msg = "Upload could not be queued for $failed file(s):`n`n" + ($errMsgs -join "`n`n")
            [System.Windows.MessageBox]::Show($msg, 'Upload Notice', [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Warning) | Out-Null
        } else {
            [System.Windows.MessageBox]::Show('No eligible files were selected for upload.', 'Upload Notice', [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Information) | Out-Null
        }
    }
}

# ------------------------------------------------------------------------------
# GOOGLE DRIVE: Connect / Disconnect Action
# ------------------------------------------------------------------------------
$gdActionBtn.Add_Click({
    if ($script:StartupAutoMountPending -or $script:StartupAutoMountWorker -or $script:ReconnectWorker) { return }
    $gdStatus = Get-CachedUiDriveStatus -ProviderId 'gdrive'
    if ($gdStatus.IsMounted) {
        $gdStatusText.Text = [string][char]0x25CF + ' Disconnecting...'
        $gdStatusText.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.PillWarning)
        $gdActionBtn.IsEnabled = $false
        [void](Start-ScopedDriveDisconnect -ProviderId 'gdrive' -DriveLetter ([string]$gdStatus.DriveLetter))
        Update-AllUIState
        return
    }

    try {
        $created = Connect-NewCloudAccount -Owner $window -ProviderId 'gdrive'
        if ($created) {
            [void]$script:ManualMountRequests.Add([string]$created.Id)
            Invoke-AutoReconnectWatchdog -AccountId ([string]$created.Id)
        }
        Update-AllUIState
    } catch {
        $gdErrorText.Text = Format-SanitizedDiagnosticMessage ([string]$_.Exception.Message)
        $gdErrorText.Visibility = 'Visible'
        Update-AllUIState
    }
})

$gdExplorerBtn.Add_Click({
    $status = Get-VirtualDriveStatus -ProviderId 'gdrive'
    if ($status.IsMounted) {
        Start-ExplorerWindow $status.DriveRoot
    }
})

$gdSettingsBtn.Add_Click({
    $selectedStatus = Get-CachedUiDriveStatus -ProviderId 'gdrive'
    $selectedLetter = ([string]$selectedStatus.DriveLetter).TrimEnd(':').TrimEnd('\')
    $existing = Get-CloudAccounts | Where-Object {
        $_.ProviderId -eq 'gdrive' -and
        ([string]$_.DriveLetter).TrimEnd(':').TrimEnd('\') -eq $selectedLetter
    } | Select-Object -First 1
    if (-not $existing) {
        [System.Windows.MessageBox]::Show('This mounted Google Drive is not linked to a saved account. Use Add Cloud Disk to create a verified account record; this will not change the existing mount or its credentials.', 'NS Cloud Drive', [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Information) | Out-Null
        return
    }
    $res = Show-CloudAccountSetupModal -Owner $window -ProviderId 'gdrive' -InitialAccount $existing -Theme $script:Settings.Theme
    if ($res) {
        Update-AllUIState
    }
})

$gdUploadBtn.Add_Click({
    Show-UploadDialog -DriveLetter $script:GDriveLetter -ParentWindow $window
})

$gdRemoveBtn.Add_Click({
    $conf = [System.Windows.MessageBox]::Show('Are you sure you want to disconnect and remove Google Drive?', 'Remove Cloud Drive', [System.Windows.MessageBoxButton]::YesNo, [System.Windows.MessageBoxImage]::Question)
    if ($conf -eq [System.Windows.MessageBoxResult]::Yes) {
        [void](Start-ScopedDriveDisconnect -ProviderId 'gdrive' -DriveLetter $script:GDriveLetter -RemoveLegacySession)
        Update-AllUIState
    }
})

# ------------------------------------------------------------------------------
# TERABOX: Connect / Disconnect Action
# ------------------------------------------------------------------------------
$tbActionBtn.Add_Click({
    if ($script:StartupAutoMountPending -or $script:StartupAutoMountWorker -or $script:ReconnectWorker) { return }
    $tbStatus = Get-CachedUiDriveStatus -ProviderId 'terabox'
    if ($tbStatus.IsMounted) {
        $tbStatusText.Text = [string][char]0x25CF + ' Disconnecting...'
        $tbStatusText.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:Palette.PillWarning)
        $tbActionBtn.IsEnabled = $false
        [void](Start-ScopedDriveDisconnect -ProviderId 'terabox' -DriveLetter ([string]$tbStatus.DriveLetter))
        Update-AllUIState
        return
    }

    try {
        $created = Connect-NewCloudAccount -Owner $window -ProviderId 'terabox'
        if ($created) {
            [void]$script:ManualMountRequests.Add([string]$created.Id)
            Invoke-AutoReconnectWatchdog -AccountId ([string]$created.Id)
        }
        Update-AllUIState
    } catch {
        $tbErrorText.Text = Format-SanitizedDiagnosticMessage ([string]$_.Exception.Message)
        $tbErrorText.Visibility = 'Visible'
        Update-AllUIState
    }
})

$tbExplorerBtn.Add_Click({
    $status = Get-VirtualDriveStatus -ProviderId 'terabox'
    if ($status.IsMounted) {
        Start-ExplorerWindow $status.DriveRoot
    }
})

$tbSettingsBtn.Add_Click({
    $selectedStatus = Get-CachedUiDriveStatus -ProviderId 'terabox'
    $selectedLetter = ([string]$selectedStatus.DriveLetter).TrimEnd(':').TrimEnd('\')
    $existing = Get-CloudAccounts | Where-Object {
        $_.ProviderId -eq 'terabox' -and
        ([string]$_.DriveLetter).TrimEnd(':').TrimEnd('\') -eq $selectedLetter
    } | Select-Object -First 1
    if (-not $existing) {
        [System.Windows.MessageBox]::Show('This mounted TeraBox connection is not linked to a saved account. Use Add Cloud Disk to create a verified account record; this will not change the existing mount or its session.', 'NS Cloud Drive', [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Information) | Out-Null
        return
    }
    $res = Show-CloudAccountSetupModal -Owner $window -ProviderId 'terabox' -InitialAccount $existing -Theme $script:Settings.Theme
    if ($res) {
        Update-AllUIState
    }
})

$tbUploadBtn.Add_Click({
    Show-UploadDialog -DriveLetter $script:TeraBoxLetter -ParentWindow $window
})

$tbRemoveBtn.Add_Click({
    $conf = [System.Windows.MessageBox]::Show('Are you sure you want to disconnect and remove TeraBox?', 'Remove Cloud Drive', [System.Windows.MessageBoxButton]::YesNo, [System.Windows.MessageBoxImage]::Question)
    if ($conf -eq [System.Windows.MessageBoxResult]::Yes) {
        [void](Start-ScopedDriveDisconnect -ProviderId 'terabox' -DriveLetter $script:TeraBoxLetter -RemoveLegacySession)
        Update-AllUIState
    }
})

# ==============================================================================
# SYSTEM TRAY INTEGRATION
# ==============================================================================
$notifyIcon = [System.Windows.Forms.NotifyIcon]::new()
$script:CustomNotifyIcon = $null
$appLogoPath = Join-Path $PSScriptRoot '..\assets\logos\clouddrive.png'
$appIcoPath = Join-Path $PSScriptRoot '..\assets\logos\clouddrive.ico'
$chosenIconPath = if (Test-Path -LiteralPath $appIcoPath -PathType Leaf) { $appIcoPath } else { $appLogoPath }
if (Test-Path -LiteralPath $chosenIconPath -PathType Leaf) {
    try {
        $script:CustomNotifyIcon = Get-AppNotifyIcon $chosenIconPath
        $notifyIcon.Icon = $script:CustomNotifyIcon
    } catch {
        try {
            $script:CustomNotifyIcon = Get-AppNotifyIcon $appLogoPath
            $notifyIcon.Icon = $script:CustomNotifyIcon
        } catch {
            $notifyIcon.Icon = [System.Drawing.SystemIcons]::Application
        }
    }
} else {
    $notifyIcon.Icon = [System.Drawing.SystemIcons]::Application
}
$notifyIcon.Text = 'NS Cloud Drive'
$notifyIcon.Visible = (-not $script:DaemonControlledMode)

$trayMenu = [System.Windows.Forms.ContextMenuStrip]::new()
$menuOpen = $trayMenu.Items.Add('Open NS Cloud Drive')
$menuOpen.Font = [System.Drawing.Font]::new($trayMenu.Font, [System.Drawing.FontStyle]::Bold)
$menuOpen.Add_Click({
    Show-AndRestoreMainWindow
})

$trayMenu.Items.Add('-') | Out-Null

$menuOpenGD = $trayMenu.Items.Add('Open Google Drive (' + $script:GDriveLetter + ':\)')
$menuOpenGD.Add_Click({
    $gdStatus = Get-VirtualDriveStatus -ProviderId 'gdrive'
    if ($gdStatus.IsMounted) {
        Start-ExplorerWindow $gdStatus.DriveRoot
    }
})

$menuOpenTB = $trayMenu.Items.Add('Open TeraBox (' + $script:TeraBoxLetter + ':\)')
$menuOpenTB.Add_Click({
    $tbStatus = Get-VirtualDriveStatus -ProviderId 'terabox'
    if ($tbStatus.IsMounted) {
        Start-ExplorerWindow $tbStatus.DriveRoot
    }
})

$trayMenu.Items.Add('-') | Out-Null
$menuTransfers = $trayMenu.Items.Add('Transfer Center & History...')
$menuTransfers.Add_Click({
    Show-TransferCenterModal -Owner $window
})
$trayMenu.Items.Add('-') | Out-Null
$snoozeSubMenu = [System.Windows.Forms.ToolStripMenuItem]::new('Snooze Notifications')
$snooze15 = $snoozeSubMenu.DropDownItems.Add('Snooze 15 minutes')
$snooze15.Add_Click({
    Set-NotificationSnooze -Minutes 15 -Settings $script:Settings | Out-Null
    if (Get-Command Update-NotificationSettingsUI -ErrorAction SilentlyContinue) { Update-NotificationSettingsUI }
})
$snooze60 = $snoozeSubMenu.DropDownItems.Add('Snooze 1 hour')
$snooze60.Add_Click({
    Set-NotificationSnooze -Minutes 60 -Settings $script:Settings | Out-Null
    if (Get-Command Update-NotificationSettingsUI -ErrorAction SilentlyContinue) { Update-NotificationSettingsUI }
})
$snooze240 = $snoozeSubMenu.DropDownItems.Add('Snooze 4 hours')
$snooze240.Add_Click({
    Set-NotificationSnooze -Minutes 240 -Settings $script:Settings | Out-Null
    if (Get-Command Update-NotificationSettingsUI -ErrorAction SilentlyContinue) { Update-NotificationSettingsUI }
})
$snoozeClear = $snoozeSubMenu.DropDownItems.Add('Clear Snooze (Unmute)')
$snoozeClear.Add_Click({
    Set-NotificationSnooze -Minutes 0 -Settings $script:Settings | Out-Null
    if (Get-Command Update-NotificationSettingsUI -ErrorAction SilentlyContinue) { Update-NotificationSettingsUI }
})
$trayMenu.Items.Add($snoozeSubMenu) | Out-Null
$menuExit = $trayMenu.Items.Add('Exit NS Cloud Drive')
$menuExit.Add_Click({
    $script:IsExiting = $true
    $script:UiExitCompleted = $true
    try { if ($timer) { $timer.Stop() } } catch { }
    try {
        if ($script:StartupAutoMountTimer) {
            $script:StartupAutoMountTimer.Stop()
            $script:StartupAutoMountTimer = $null
        }
    } catch { }
    Stop-NSUiBackgroundWorkersAndPool
    try { if (Get-Command 'Stop-AgentWebhookServer' -ErrorAction SilentlyContinue) { Stop-AgentWebhookServer | Out-Null } } catch { }
    Stop-VirtualDriveMount | Out-Null
    Invoke-NSExitCacheCleanup
    Remove-NSCloudDriveOwnedExplorerIcons
    $notifyIcon.Visible = $false
    $notifyIcon.Dispose()
    Dispose-AppNotifyIcon
    if (([System.Management.Automation.PSTypeName]'NSCloudDrive.WindowRestoreHelper').Type) {
        try { [NSCloudDrive.WindowRestoreHelper]::StopListening() } catch { }
    }
    if ($script:RestoreEvent) {
        try { $script:RestoreEvent.Dispose() } catch { }
        $script:RestoreEvent = $null
    }
    if ($script:AppMutex) {
        try { $script:AppMutex.ReleaseMutex() } catch { }
        $script:AppMutex.Dispose()
        $script:AppMutex = $null
    }
    $window.Close()
})

$notifyIcon.ContextMenuStrip = $trayMenu
$notifyIcon.Add_DoubleClick({
    Show-AndRestoreMainWindow
})

$notifyIcon.Add_BalloonTipClicked({
    Show-AndRestoreMainWindow
    try {
        Show-TransferCenterModal -Owner $window
    } catch { }
})

$window.Add_Closing({
    param($sender, $eventArgs)
    try {
        if (Get-Command Save-UsageLedger -ErrorAction SilentlyContinue) {
            [void](Save-UsageLedger -Force)
        }
    } catch { }
    if (-not $script:IsExiting) {
        if ($script:Settings.MinimizeToTrayOnClose) {
            $eventArgs.Cancel = $true
            Stop-AnalyticsCollection
            Stop-ActiveUpdateTimers
            if ($script:DaemonControlledMode -and $script:AppRunningLive) {
                if (Test-HasActiveTransferBatchJobs) {
                    $script:PendingAutoExitAfterBatch = $true
                    $window.Hide()
                    Invoke-MemoryTrim -CollectGC
                } else {
                    # Defer Shutdown(0) until after the current Window.Closing frame unwinds
                    [void]$window.Dispatcher.BeginInvoke([System.Windows.Threading.DispatcherPriority]::Normal, [Action]{
                        Invoke-DaemonControlledUiExit
                    })
                }
            } else {
                $window.Hide()
                Invoke-MemoryTrim -CollectGC
                $notifyIcon.ShowBalloonTip(2000, 'NS Cloud Drive', 'Running in background. Double-click tray icon to open.', [System.Windows.Forms.ToolTipIcon]::Info)
            }
        } else {
            $script:IsExiting = $true
            $script:UiExitCompleted = $true
            try { if ($timer) { $timer.Stop() } } catch { }
            try {
                if ($script:StartupAutoMountTimer) {
                    $script:StartupAutoMountTimer.Stop()
                    $script:StartupAutoMountTimer = $null
                }
            } catch { }
            Stop-NSUiBackgroundWorkersAndPool
            try { if (-not $script:DaemonControlledMode -and (Get-Command 'Stop-AgentWebhookServer' -ErrorAction SilentlyContinue)) { Stop-AgentWebhookServer | Out-Null } } catch { }
            Stop-VirtualDriveMount | Out-Null
            if (-not $script:DaemonControlledMode) { Invoke-NSExitCacheCleanup }
            Remove-NSCloudDriveOwnedExplorerIcons
            if ($script:DaemonControlledMode -and $script:AppRunningLive) {
                try {
                    $exitEvt = [System.Threading.EventWaitHandle]::OpenExisting('Local\NSCloudDrive_DaemonExit_Event')
                    $exitEvt.Set() | Out-Null
                    $exitEvt.Dispose()
                } catch { }
            }
            $notifyIcon.Visible = $false
            $notifyIcon.Dispose()
            Dispose-AppNotifyIcon
            if (([System.Management.Automation.PSTypeName]'NSCloudDrive.WindowRestoreHelper').Type) {
                try { [NSCloudDrive.WindowRestoreHelper]::StopListening() } catch { }
            }
            if ($script:RestoreEvent) {
                try { $script:RestoreEvent.Dispose() } catch { }
                $script:RestoreEvent = $null
            }
            if ($script:AppMutex) {
                try { $script:AppMutex.ReleaseMutex() } catch { }
                $script:AppMutex.Dispose()
                $script:AppMutex = $null
            }
            Invoke-MemoryTrim -CollectGC
            if ($script:DaemonControlledMode -and $script:AppRunningLive) {
                try {
                    if ([System.Windows.Application]::Current) {
                        [System.Windows.Application]::Current.Shutdown(0)
                    }
                } catch { }
            }
        }
    }
})

$window.Add_IsVisibleChanged({
    if (-not $window.IsVisible) {
        Stop-AnalyticsCollection
    } else {
        if ($timer) { $timer.Interval = [TimeSpan]::FromSeconds(1) }
        Update-AllUIState
    }
})
$window.Add_StateChanged({
    if ($window.WindowState -eq [System.Windows.WindowState]::Minimized) {
        Stop-AnalyticsCollection
        Invoke-MemoryTrim -CollectGC
    }
})

$window.Add_Activated({
    Update-AllUIState
})

# ==============================================================================
# EXPLORER DRIVE ICON LIFECYCLE
# ==============================================================================
# Only verified mounts get their Explorer icon registered, and only icons this
# application stamped are removed. Registration is per-user (HKCU DriveIcons),
# fails closed on foreign registrations, and never blocks the mount flow.
function Register-ProviderExplorerIcon([string]$ProviderId, [string]$DriveLetter) {
    if ([string]::IsNullOrWhiteSpace($DriveLetter) -or [string]::IsNullOrWhiteSpace($ProviderId)) { return }
    $cleanLetter = ([string]$DriveLetter).ToUpperInvariant().TrimEnd(':').TrimEnd('\')
    if ($cleanLetter.Length -ne 1) { return }
    try { Invoke-NSCloudDriveExplorerIconRegistration -Action Register -DriveLetter $cleanLetter -ProviderId ([string]$ProviderId) | Out-Null } catch { }
}

# Registers the Explorer icon for a mounted saved account by resolving its
# provider from the persisted record (mount results only carry ids/letters).
function Register-ProviderExplorerIconViaAccount([string]$AccountId, [string]$DriveLetter) {
    try {
        $account = Get-CloudAccount -AccountId $AccountId
        if ($account) { Register-ProviderExplorerIcon -ProviderId ([string]$account.ProviderId) -DriveLetter $DriveLetter }
    } catch { }
}

function Remove-ProviderExplorerIcon([string]$ProviderId, [string]$DriveLetter) {
    if ([string]::IsNullOrWhiteSpace($DriveLetter)) { return }
    $cleanLetter = ([string]$DriveLetter).ToUpperInvariant().TrimEnd(':').TrimEnd('\')
    if ($cleanLetter.Length -ne 1) { return }
    try { Invoke-NSCloudDriveExplorerIconRegistration -Action Remove -DriveLetter $cleanLetter -ProviderId ([string]$ProviderId) | Out-Null } catch { }
}

# Removes every Explorer icon this application owns (per the NSCloudDriveOwner
# stamp), regardless of which letter currently maps to which provider. Used on
# shutdown and provider removal so app-owned letters stay clean when idle.
function Remove-NSCloudDriveOwnedExplorerIcons {
    $letters = @($script:GDriveLetter, $script:TeraBoxLetter)
    try { $letters += @((Get-CloudAccounts) | ForEach-Object { ([string]$_.DriveLetter).ToUpperInvariant().TrimEnd(':').TrimEnd('\') }) } catch { }
    foreach ($letter in ($letters | Select-Object -Unique)) {
        if ([string]::IsNullOrWhiteSpace($letter)) { continue }
        if ($letter.Length -ne 1 -or $letter -notmatch '^[A-Z]$') { continue }
        try {
            $registration = Get-NSCloudDriveExplorerIconRegistration $letter
            if ($registration.IsOwned -and $registration.IconPath) {
                $rawIconPath = ([string]$registration.IconPath) -replace ',0$',''
                Remove-NSCloudDriveExplorerIcon -DriveLetter $letter -ExpectedIconPath $rawIconPath | Out-Null
            }
        } catch { }
    }
}

# ==============================================================================
# LEGACY PROVIDER-CARD MOUNT WORKERS
# ==============================================================================
# The provider cards at the top of the Disks view connect credentials stored in
# the legacy (account-less) token files. Their mounts used to run inline in the
# WPF click handler and could freeze the window for up to 90 seconds. These
# helpers dispatch each legacy mount to the same cancellable background runspace
# machinery used for saved accounts, keyed per provider so a duplicate click can
# never start a second rclone mount for the same drive.
function Test-LegacyMountBusy([string]$ProviderId) {
    $providerKey = ([string]$ProviderId).ToLowerInvariant()
    if ($script:LegacyMountWorkers.ContainsKey($providerKey) -and $script:LegacyMountWorkers[$providerKey]) { return $true }
    if ($script:LegacyMountStates.ContainsKey($providerKey) -and $script:LegacyMountStates[$providerKey] -and $script:LegacyMountStates[$providerKey].State -eq 'Mounting') { return $true }
    return $false
}

function Start-LegacyMountWorker {
    param(
        [Parameter(Mandatory = $true)][string]$ProviderId,
        [Parameter(Mandatory = $true)][string]$DriveLetter,
        [string]$DisplayName = '',
        [string]$AccountId = ''
    )
    $providerKey = $ProviderId.ToLowerInvariant()
    if (Test-LegacyMountBusy $providerKey) { return $false }

    $cleanLetter = $DriveLetter.ToUpperInvariant().TrimEnd(':').TrimEnd('\')
    if ([string]::IsNullOrWhiteSpace($AccountId) -and $providerKey -eq 'terabox') {
        try {
            $matchedTb = @(Get-CloudAccounts | Where-Object {
                $_.ProviderId -eq 'terabox' -and
                ([string]$_.DriveLetter).ToUpperInvariant().TrimEnd(':', '\') -eq $cleanLetter
            }) | Select-Object -First 1
            if ($matchedTb) {
                $AccountId = [string]$matchedTb.Id
            }
        } catch { }
    }
    $progress = [hashtable]::Synchronized(@{ Stage = 'Starting mount worker'; DriveLetter = $cleanLetter; Error = $null; StartedAt = [DateTime]::UtcNow })
    $script:LegacyMountStates[$providerKey] = [ordered]@{
        State = 'Mounting'; Stage = 'Starting mount worker'; Error = $null
        DriveLetter = $cleanLetter; StartedAt = [DateTime]::UtcNow; UpdatedAt = [DateTime]::UtcNow
    }
    try {
        $script:LegacyMountWorkers[$providerKey] = Start-NSBackgroundOperation -ArgumentList @(
            $PSScriptRoot, $script:CacheDirectory, [int]$script:Settings.CacheMaxGigabytes, $providerKey, $cleanLetter, $DisplayName, $AccountId, $progress
        ) -ScriptBlock {
            param([string]$sourceRoot, [string]$cacheDirectory, [int]$cacheMaxGigabytes, [string]$providerKey, [string]$driveLetter, [string]$displayName, [string]$accountId, [hashtable]$progress)
            $ErrorActionPreference = 'Stop'
            . (Join-Path $sourceRoot 'models\ConnectionState.ps1')
            . (Join-Path $sourceRoot 'providers\GoogleDriveProvider.ps1')
            . (Join-Path $sourceRoot 'providers\TeraBoxProvider.ps1')
            . (Join-Path $sourceRoot 'services\VirtualDriveManager.ps1')

            if ($providerKey -eq 'gdrive') {
                $mountResult = Invoke-GoogleDriveMountWithRetry -RemoteName 'gdrive' -DriveLetter $driveLetter `
                    -VolumeLabel $(if ($displayName) { $displayName } else { 'Google Drive' }) `
                    -CacheDirectory $cacheDirectory -CacheMaxGigabytes $cacheMaxGigabytes -Progress $progress
                return [pscustomobject]@{
                    WorkerKey   = "__${providerKey}_legacy__"
                    ProviderId  = $providerKey
                    State       = $mountResult.State
                    Error       = $mountResult.Error
                    DriveLetter = $mountResult.DriveLetter
                }
            } elseif ($providerKey -eq 'terabox') {
                $progress.Stage = 'Validating TeraBox session'
                $check = Test-TeraBoxBackendSession -AccountId $accountId
                if (-not $check.IsValid) {
                    $checkState = [string](Get-SafeProperty $check 'State' 'Error')
                    return [pscustomobject]@{ WorkerKey = "__${providerKey}_legacy__"; ProviderId = $providerKey; State = if ($checkState -eq 'Disconnected') { 'Disconnected' } else { 'AuthRequired' }; Error = (Get-SafeProperty $check 'Error' 'Provider returned an incomplete status response.'); DriveLetter = $driveLetter }
                }
                $progress.Stage = "Starting and verifying ${driveLetter}: mount"
                $environment = Get-TeraBoxRcloneEnvironment -AccountId $accountId
                Start-VirtualDriveMount -RemoteName 'terabox' -ProviderId 'terabox' -AccountId $accountId -DriveLetter $driveLetter `
                    -VolumeLabel $(if ($displayName) { $displayName } else { 'TeraBox' }) `
                    -CacheDirectory $cacheDirectory -CacheMaxGigabytes $cacheMaxGigabytes -EnvironmentVariables $environment | Out-Null
            } else {
                return [pscustomobject]@{ WorkerKey = "__${providerKey}_legacy__"; ProviderId = $providerKey; State = 'Error'; Error = "Unknown provider '$providerKey'."; DriveLetter = $driveLetter }
            }

            return [pscustomobject]@{ WorkerKey = "__${providerKey}_legacy__"; ProviderId = $providerKey; State = 'Mounted'; Error = $null; DriveLetter = $driveLetter }
        }
        return $true
    } catch {
        $script:LegacyMountStates[$providerKey] = [ordered]@{
            State = 'Error'; Stage = 'Could not start mount worker'
            Error = Format-SanitizedDiagnosticMessage ([string]$_.Exception.Message)
            DriveLetter = $cleanLetter; StartedAt = $null; UpdatedAt = [DateTime]::UtcNow
        }
        return $false
    }
}

function Complete-AvailableLegacyMountWorkers {
    foreach ($providerKey in @($script:LegacyMountWorkers.Keys)) {
        $operation = $script:LegacyMountWorkers[$providerKey]
        if (-not $operation -or -not (Test-NSBackgroundOperationCompleted $operation)) { continue }
        $script:LegacyMountWorkers.Remove($providerKey)
        $previous = if ($script:LegacyMountStates.ContainsKey($providerKey)) { $script:LegacyMountStates[$providerKey] } else { $null }
        $final = [ordered]@{
            State = 'Error'; Stage = 'Mount worker stopped'
            Error = 'The mount worker stopped unexpectedly.'
            DriveLetter = if ($previous) { [string]$previous.DriveLetter } else { '' }
            StartedAt = $null; UpdatedAt = [DateTime]::UtcNow
        }
        try {
            $completed = Complete-NSBackgroundOperation $operation
            $result = if ($completed.Output.Count -gt 0) { $completed.Output[-1] } else { $null }
            if ($result -and $result.WorkerKey) {
                $final = [ordered]@{
                    State = if ($result.State -in @('Mounted', 'ExistingProcess')) { 'Mounted' } else { [string]$result.State }
                    Stage = if ($result.State -in @('Mounted', 'ExistingProcess')) { 'Filesystem verified' } else { 'Mount attempt finished' }
                    Error = if ($result.Error) { [string]$result.Error } else { $null }
                    DriveLetter = if ($result.DriveLetter) { [string]$result.DriveLetter } else { $final.DriveLetter }
                    StartedAt = $null; UpdatedAt = [DateTime]::UtcNow
                }
            } elseif ($completed.HadErrors -and $completed.Errors.Count -gt 0) {
                $final.Error = Format-SanitizedDiagnosticMessage ([string]$completed.Errors[0].Exception.Message)
            }
        } catch { }
        $script:LegacyMountStates[$providerKey] = $final
        # Shared-log entry so the Logs page shows legacy card mount outcomes.
        try {
            $legacySeverity = 'Info'
            if ($final.State -eq 'Error') { $legacySeverity = 'Error' }
            elseif ($final.State -eq 'AuthRequired') { $legacySeverity = 'Warning' }
            $legacyRecovered = if ($final.State -in @('Mounted', 'Connected')) { $true } elseif ($final.State -eq 'Error') { $false } else { $null }
            Write-NSCloudLog -Severity $legacySeverity -Provider $providerKey -Operation 'legacy-mount' `
                -Message ("Legacy mount finished: $(if ($final.State) { [string]$final.State } else { 'unknown' })$(if ($final.DriveLetter) { " on $($final.DriveLetter):" })$(if ($final.Error) { " - $($final.Error)" })") `
                -Recovered $legacyRecovered
        } catch { }
        if ($final.State -eq 'Mounted') {
            Register-ProviderExplorerIcon -ProviderId $providerKey -DriveLetter ([string]$final.DriveLetter)
            if ($script:Settings.OpenExplorerOnMount -and $final.DriveLetter) {
                try { Start-ExplorerWindow ($final.DriveLetter + ':\') } catch { }
            }
        }
    }
}

# ==============================================================================
# AUTO-RECONNECT WATCHDOG
# ==============================================================================
# Invoked from the background DispatcherTimer.  When a configured account has
# AutoMount=true and its drive is no longer accessible, this function schedules
# and executes a remount attempt with exponential backoff.
#
# Backoff schedule (per account):
#   failure 0 (first attempt) : retry after 30 s
#   failure 1                 : retry after 60 s
#   failure 2                 : retry after 120 s
#   failure 3+                : retry after 300 s (5 min cap)
#
# The watchdog does nothing when $script:IsConnecting is set (manual connect
# in progress) or when AutoMountDrives is disabled in settings.
function Invoke-AutoReconnectWatchdog {
    param([string]$AccountId = '')
    # A legacy provider card is already mounting with this backend; a second
    # rclone mount for the same drive would fail with a letter conflict. Until
    # it finishes, new requests wait instead of racing the running mount.
    if (Test-LegacyMountBusy 'gdrive' -or Test-LegacyMountBusy 'terabox') { return }
    if ($script:IsConnecting -or ([string]::IsNullOrWhiteSpace($AccountId) -and -not $script:Settings.AutoMountDrives)) { return }
    if ($script:ReconnectWorker -or $script:StartupAutoMountWorker -or $script:StartupAutoMountPending) {
        if (-not [string]::IsNullOrWhiteSpace($AccountId)) {
            if (-not $script:PendingManualMountAccountIds.Contains($AccountId)) { $script:PendingManualMountAccountIds.Enqueue($AccountId) }
            $account = Get-CloudAccount -AccountId $AccountId
            if ($account) { $script:AccountMountStates[$AccountId] = [ordered]@{ State = 'Mounting'; Stage = 'Queued behind another mount'; Error = $null; DriveLetter = [string]$account.DriveLetter; StartedAt = [DateTime]::UtcNow; UpdatedAt = [DateTime]::UtcNow } }
        }
        return
    }

    try {
        $accounts = @(Get-CloudAccounts)
        $legacyMode = ($accounts.Count -eq 0)
        $workerAccounts = if (-not [string]::IsNullOrWhiteSpace($AccountId)) {
            $account = Get-CloudAccount -AccountId $AccountId
            if (-not $account) { throw 'The saved account could not be found.' }
            @([pscustomobject]@{ WorkerKey = [string]$account.Id; Id = [string]$account.Id; ProviderId = [string]$account.ProviderId; DriveLetter = [string]$account.DriveLetter; DisplayName = [string]$account.DisplayName; AutoMount = $true; ReadOnly = [bool]$account.ReadOnly; CacheDirectory = [string]$account.CacheDirectory; CacheMaxGigabytes = [int]$account.CacheMaxGigabytes })
        } elseif ($legacyMode) {
            @(
                [pscustomobject]@{ WorkerKey = '__gdrive_primary__'; Id = ''; ProviderId = 'gdrive'; DriveLetter = $script:GDriveLetter; DisplayName = 'Google Drive'; AutoMount = $true; ReadOnly = $false; CacheDirectory = ''; CacheMaxGigabytes = 0 },
                [pscustomobject]@{ WorkerKey = '__terabox_primary__'; Id = ''; ProviderId = 'terabox'; DriveLetter = $script:TeraBoxLetter; DisplayName = 'TeraBox'; AutoMount = $true; ReadOnly = $false; CacheDirectory = ''; CacheMaxGigabytes = 0 }
            )
        } else {
            @($accounts | Where-Object { $_.AutoMount -and $_.MountRequested } | ForEach-Object {
                [pscustomobject]@{
                    WorkerKey = [string]$_.Id
                    Id = [string]$_.Id
                    ProviderId = [string]$_.ProviderId
                    DriveLetter = [string]$_.DriveLetter
                    DisplayName = [string]$_.DisplayName
                    AutoMount = [bool]$_.AutoMount
                    ReadOnly = [bool]$_.ReadOnly
                    CacheDirectory = [string]$_.CacheDirectory
                    CacheMaxGigabytes = [int]$_.CacheMaxGigabytes
                }
            })
        }

        $nextAllowed = @{}
        foreach ($key in $script:ReconnectNextAllowed.Keys) { $nextAllowed[$key] = $script:ReconnectNextAllowed[$key] }
        $failureCounts = @{}
        foreach ($key in $script:ReconnectFailCount.Keys) { $failureCounts[$key] = [int]$script:ReconnectFailCount[$key] }
        $cacheDirectory = $script:CacheDirectory
        $cacheMaxGigabytes = [int]$script:Settings.CacheMaxGigabytes
        $mountProgress = New-MountOperationState -State 'Mounting' -Stage 'Starting mount worker' -AccountId $AccountId
        if (-not [string]::IsNullOrWhiteSpace($AccountId)) {
            $mountProgress.DriveLetter = [string]$workerAccounts[0].DriveLetter
            $script:AccountMountStates[$AccountId] = $mountProgress
        }

        $script:ReconnectWorkerAccountId = $AccountId
        $script:ReconnectWorkerProgress = $mountProgress
        $script:ReconnectWorker = Start-NSBackgroundOperation -ArgumentList @(
            $PSScriptRoot, $cacheDirectory, $cacheMaxGigabytes, $workerAccounts, $nextAllowed, $failureCounts, $mountProgress, $AccountId
        ) -ScriptBlock {
            param([string]$sourceRoot, [string]$cacheDirectory, [int]$cacheMaxGigabytes, [object[]]$accounts, [hashtable]$nextAllowed, [hashtable]$failureCounts, [hashtable]$mountProgress, [string]$accountIdFilter)
            $ErrorActionPreference = 'Stop'
            . (Join-Path $sourceRoot 'models\ConnectionState.ps1')
            . (Join-Path $sourceRoot 'providers\GoogleDriveProvider.ps1')
            . (Join-Path $sourceRoot 'providers\TeraBoxProvider.ps1')
            . (Join-Path $sourceRoot 'services\VirtualDriveManager.ps1')

            function Get-VerifiedRclonePath {
                $r = Find-RcloneBinary
                if ($r -and (Test-Path -LiteralPath $r -PathType Leaf)) {
                    return $r
                }
                return $null
            }

            if ([string]::IsNullOrWhiteSpace($accountIdFilter) -and (Get-Command 'Test-VirtualDriveSharedDaemonHealth' -ErrorAction SilentlyContinue)) {
                try {
                    $sharedHealth = Test-VirtualDriveSharedDaemonHealth
                    if ($sharedHealth.HasConfiguredMounts -and -not $sharedHealth.Healthy -and (Get-Command 'Restore-VirtualDriveSharedDaemonMounts' -ErrorAction SilentlyContinue)) {
                        [void](Restore-VirtualDriveSharedDaemonMounts -TimeoutSeconds 90)
                    }
                } catch { }
            }

            $now = [DateTime]::UtcNow
            foreach ($account in $accounts) {
                if (-not $account.AutoMount) { continue }
                $accountCacheDirectory = if ($account.CacheDirectory) { [string]$account.CacheDirectory } else { $cacheDirectory }
                $accountCacheMaxGigabytes = if ([int]$account.CacheMaxGigabytes -gt 0) { [int]$account.CacheMaxGigabytes } else { $cacheMaxGigabytes }
                $key = [string]$account.WorkerKey
                if ($mountProgress.AccountId -eq $key) { $mountProgress.Stage = 'Checking existing mount'; $mountProgress.DriveLetter = [string]$account.DriveLetter }
                try {
                    $status = Get-VirtualDriveStatus -AccountId $account.Id -ProviderId $account.ProviderId
                    if ($status.ProcessRunning) {
                        if ($status.IsMounted) {
                            [pscustomobject]@{ WorkerKey = $key; State = 'ExistingProcess'; HealthCheck = 'NotProbed'; FailureCount = 0; NextAllowed = $null; Error = $null; DriveLetter = $account.DriveLetter }
                        } else {
                            [pscustomobject]@{ WorkerKey = $key; State = 'Error'; FailureCount = [int]($failureCounts[$key] + 1); NextAllowed = $now.AddSeconds(30); Error = 'The account mount process is still running, but its drive letter is not present. It was not restarted.'; DriveLetter = $account.DriveLetter }
                        }
                        continue
                    }

                    $retryAt = if ($nextAllowed.ContainsKey($key)) { [DateTime]$nextAllowed[$key] } else { [DateTime]::MinValue }
                    if ($mountProgress.AccountId -ne $key -and $now -lt $retryAt) {
                        [pscustomobject]@{ WorkerKey = $key; State = 'Backoff'; FailureCount = [int]$failureCounts[$key]; NextAllowed = $retryAt; Error = $null }
                        continue
                    }

                    if ($account.ProviderId -eq 'gdrive') {
                        if ($mountProgress.AccountId -eq $key) { $mountProgress.Stage = 'Validating Google Drive credentials' }
                        if ($key -like '__*') {
                            $check = Test-GoogleDriveBackendSession
                            if (-not $check.IsValid) {
                                [pscustomobject]@{ WorkerKey = $key; State = 'Disconnected'; FailureCount = 0; NextAllowed = $null; Error = $null }
                                continue
                            }
                        } else {
                            $check = Test-GoogleDriveBackendSession -AccountId $account.Id -Force
                            if (-not $check.IsValid) {
                                [pscustomobject]@{ WorkerKey = $key; State = 'AuthRequired'; FailureCount = 0; NextAllowed = $null; Error = (Format-SanitizedDiagnosticMessage ([string]$check.Error)); DriveLetter = $account.DriveLetter }
                                continue
                            }
                        }
                        $mountProg = if ($mountProgress.AccountId -eq $key) { $mountProgress } else { $null }
                        $gdriveAccId = if ($key -like '__*') { '' } else { $account.Id }
                        $mountResult = Invoke-GoogleDriveMountWithRetry -RemoteName 'gdrive' -AccountId $gdriveAccId `
                            -DriveLetter $account.DriveLetter -VolumeLabel $account.DisplayName `
                            -CacheDirectory $accountCacheDirectory -CacheMaxGigabytes $accountCacheMaxGigabytes `
                            -ReadOnly:$([bool]$account.ReadOnly) -Progress $mountProg
                        if (-not $mountResult.Success) {
                            $failCnt = if ($mountResult.State -eq 'AuthRequired') { 0 } else { [int]($failureCounts[$key] + 1) }
                            $delaySec = [Math]::Min(300, [Math]::Pow(2, $failCnt) * 30)
                            $next = if ($mountResult.State -eq 'AuthRequired') { $null } else { $now.AddSeconds($delaySec) }
                            [pscustomobject]@{
                                WorkerKey    = $key
                                State        = $mountResult.State
                                FailureCount = $failCnt
                                NextAllowed  = $next
                                Error        = $mountResult.Error
                                DriveLetter  = $account.DriveLetter
                            }
                            continue
                        }
                        [pscustomobject]@{
                            WorkerKey    = $key
                            State        = 'Mounted'
                            FailureCount = 0
                            NextAllowed  = $null
                            Error        = $null
                            DriveLetter  = $account.DriveLetter
                        }
                        continue
                    } elseif ($account.ProviderId -eq 'terabox' -and (Get-VerifiedRclonePath)) {
                        if ($mountProgress.AccountId -eq $key) { $mountProgress.Stage = 'Validating TeraBox session' }
                        $tbAccId = if ($key -like '__*') { '' } else { [string]$account.Id }
                        if ($key -like '__*') {
                            $check = Test-TeraBoxBackendSession -AccountId $tbAccId
                            if (-not $check.IsValid) {
                                [pscustomobject]@{ WorkerKey = $key; State = 'Disconnected'; FailureCount = 0; NextAllowed = $null; Error = $null }
                                continue
                            }
                        } else {
                            $check = Test-TeraBoxBackendSession -AccountId $tbAccId -Force
                            if (-not $check.IsValid) {
                                [pscustomobject]@{ WorkerKey = $key; State = 'AuthRequired'; FailureCount = 0; NextAllowed = $null; Error = (Format-SanitizedDiagnosticMessage ([string]$check.Error)); DriveLetter = $account.DriveLetter }
                                continue
                            }
                        }
                        $environment = Get-TeraBoxRcloneEnvironment -AccountId $tbAccId
                        if ($mountProgress.AccountId -eq $key) { $mountProgress.Stage = "Starting and verifying $($account.DriveLetter): mount" }
                        Start-VirtualDriveMount -RemoteName 'terabox' -ProviderId 'terabox' -AccountId $tbAccId `
                            -DriveLetter $account.DriveLetter -VolumeLabel $account.DisplayName `
                            -CacheDirectory $accountCacheDirectory -CacheMaxGigabytes $accountCacheMaxGigabytes -EnvironmentVariables $environment `
                            -ReadOnly:$([bool]$account.ReadOnly) | Out-Null
                    } elseif ((Get-VerifiedRclonePath)) {
                        if ($mountProgress.AccountId -eq $key) { $mountProgress.Stage = "Validating $($account.ProviderId) session" }
                        $check = Test-CloudProviderBackendSession -ProviderId $account.ProviderId -AccountId $account.Id -Force
                        if (-not $check.IsValid) {
                            [pscustomobject]@{ WorkerKey = $key; State = 'AuthRequired'; FailureCount = 0; NextAllowed = $null; Error = (Format-SanitizedDiagnosticMessage ([string]$check.Error)); DriveLetter = $account.DriveLetter }
                            continue
                        }
                        $environment = Get-CloudProviderRcloneEnvironment -ProviderId $account.ProviderId -AccountId $account.Id -RemoteName $account.ProviderId
                        $isMountReadOnly = [bool]$account.ReadOnly
                        if ($mountProgress.AccountId -eq $key) { $mountProgress.Stage = "Starting and verifying $($account.DriveLetter): mount" }
                        Start-VirtualDriveMount -RemoteName $account.ProviderId -ProviderId $account.ProviderId -AccountId $account.Id `
                            -DriveLetter $account.DriveLetter -VolumeLabel $account.DisplayName `
                            -CacheDirectory $accountCacheDirectory -CacheMaxGigabytes $accountCacheMaxGigabytes -EnvironmentVariables $environment `
                            -ReadOnly:$isMountReadOnly | Out-Null
                    } else {
                        continue
                    }

                    [pscustomobject]@{ WorkerKey = $key; State = 'Mounted'; FailureCount = 0; NextAllowed = $null; Error = $null; DriveLetter = $account.DriveLetter }
                } catch {
                    $failures = if ($failureCounts.ContainsKey($key)) { [int]$failureCounts[$key] } else { 0 }
                    $delaySeconds = [Math]::Min(300, [Math]::Pow(2, $failures) * 30)
                    $next = $now.AddSeconds($delaySeconds)
                    if ($mountProgress.AccountId -eq $key) { $mountProgress.Stage = 'Mount failed'; $mountProgress.Error = Format-SanitizedDiagnosticMessage $_.Exception.Message }
                    [pscustomobject]@{
                        WorkerKey = $key
                        State = 'Error'
                        FailureCount = $failures + 1
                        NextAllowed = $next
                        Error = Format-SanitizedDiagnosticMessage $_.Exception.Message
                        DriveLetter = $account.DriveLetter
                    }
                }
            }
        }
    } catch {
        if (-not [string]::IsNullOrWhiteSpace($AccountId)) {
            $safeMessage = Format-SanitizedDiagnosticMessage ([string]$_.Exception.Message)
            $script:AccountMountStates[$AccountId] = [ordered]@{ State = 'Error'; Stage = 'Could not start mount worker'; Error = $safeMessage; DriveLetter = ''; StartedAt = $null; UpdatedAt = [DateTime]::UtcNow }
        }
    }
}

function Start-StartupAutoMountTimer {
    if (-not $script:Settings.AutoMountDrives -or $script:StartupAutoMountWorker -or $script:StartupAutoMountTimer) { return }

    $script:StartupAutoMountProgress.Stage = 'Waiting for startup dispatcher'
    $script:StartupAutoMountProgress.ProviderId = ''
    $script:StartupAutoMountProgress.DriveLetter = ''
    $script:StartupAutoMountProgress.AccountId = ''
    $script:StartupAutoMountProgress.AccountStages = [hashtable]::Synchronized(@{})
    $script:StartupAutoMountProgress.StartedAt = [DateTime]::UtcNow
    $script:StartupAutoMountProgress.StageStartedAt = $script:StartupAutoMountProgress.StartedAt
    $script:StartupAutoMountPending = $true
    $script:StartupAutoMountTimer = [System.Windows.Threading.DispatcherTimer]::new([System.Windows.Threading.DispatcherPriority]::Normal)
    $script:StartupAutoMountTimer.Interval = [TimeSpan]::FromMilliseconds(500)
    $script:StartupAutoMountTimer.Add_Tick({
        $timer = $script:StartupAutoMountTimer
        if ($timer) { $timer.Stop() }
        $script:StartupAutoMountTimer = $null
        $script:StartupAutoMountPending = $false
        try {
            $script:StartupAutoMountError = $null
            Invoke-StartupAutoMount
        } catch {
            $script:StartupAutoMountError = Format-SanitizedDiagnosticMessage $_.Exception.Message
            $script:LastProviderStatusCheck = [DateTime]::MinValue
        } finally {
            Update-AllUIState
        }
    })
    $script:StartupAutoMountTimer.Start()
}

function Invoke-StartupAutoMount {
    if (-not $script:Settings.AutoMountDrives) { return }
    if ($script:StartupAutoMountWorker) { return }

    $cacheDirectory = $script:CacheDirectory
    $script:StartupAutoMountProgress.Stage = 'Loading saved account settings'
    $script:StartupAutoMountProgress.ProviderId = ''
    $script:StartupAutoMountProgress.DriveLetter = ''
    $script:StartupAutoMountProgress.AccountId = ''
    $script:StartupAutoMountProgress.StageStartedAt = [DateTime]::UtcNow
    $script:StartupAutoMountWorker = Start-NSBackgroundOperation -ArgumentList @($PSScriptRoot, $cacheDirectory, $script:StartupAutoMountProgress) -ScriptBlock {
        param([string]$sourceRoot, [string]$cacheDirectory, [hashtable]$progress)
        $ErrorActionPreference = 'Stop'
        function Set-StartupRestoreProgress {
            param([hashtable]$Progress, [string]$Stage, [string]$ProviderId = '', [string]$DriveLetter = '', [string]$AccountId = '')
            $Progress.Stage = $Stage
            $Progress.ProviderId = $ProviderId
            $Progress.DriveLetter = $DriveLetter
            $Progress.AccountId = $AccountId
            $Progress.StageStartedAt = [DateTime]::UtcNow
        }
        . (Join-Path $sourceRoot 'models\ConnectionState.ps1')
        . (Join-Path $sourceRoot 'providers\GoogleDriveProvider.ps1')
        . (Join-Path $sourceRoot 'providers\TeraBoxProvider.ps1')
        . (Join-Path $sourceRoot 'services\VirtualDriveManager.ps1')

        # This background block dot-sources service/provider modules only; the
        # finder below is therefore NOT the UI script's Get-VerifiedRclonePath
        # (which lives in NSCloudDrive.ps1 and is absent in this runspace).
        # Without a local definition the legacy TeraBox restore threw
        # CommandNotFoundException and no TeraBox mount could ever start.
        function Get-VerifiedRclonePath {
            $r = Find-RcloneBinary
            if ($r -and (Test-Path -LiteralPath $r -PathType Leaf)) {
                return $r
            }
            return $null
        }

        $settings = Get-NSCloudDriveSettings
        if (-not $settings.AutoMountDrives) { return }
        $results = [System.Collections.Generic.List[object]]::new()
        Set-StartupRestoreProgress -Progress $progress -Stage 'Loading saved accounts'
        $accounts = @(Get-CloudAccounts)
        Set-StartupRestoreProgress -Progress $progress -Stage 'Checking saved mount state'

        if ($accounts.Count -gt 0) {
            foreach ($initAcc in $accounts) {
                if ($initAcc.AutoMount -and $initAcc.MountRequested) {
                    $progress.AccountStages[[string]$initAcc.Id] = [hashtable]::Synchronized(@{
                        State = 'Queued'
                        Stage = 'Queued'
                        StartedAt = [DateTime]::UtcNow
                        StageStartedAt = [DateTime]::UtcNow
                        Error = $null
                    })
                }
            }
            foreach ($account in $accounts) {
                if (-not ($account.AutoMount -and $account.MountRequested)) { continue }
                try {
                    $accountCacheDirectory = if ($account.CacheDirectory) { [string]$account.CacheDirectory } else { $cacheDirectory }
                    $accountCacheMaxGigabytes = if ([int]$account.CacheMaxGigabytes -gt 0) { [int]$account.CacheMaxGigabytes } else { [int]$settings.CacheMaxGigabytes }
                    $progress.AccountStages[[string]$account.Id] = [hashtable]::Synchronized(@{
                        State = 'Checking'
                        Stage = 'Checking existing mount'
                        StartedAt = [DateTime]::UtcNow
                        StageStartedAt = [DateTime]::UtcNow
                        Error = $null
                    })
                    Set-StartupRestoreProgress -Progress $progress -Stage "Checking existing $($account.DriveLetter): mount" -ProviderId ([string]$account.ProviderId) -DriveLetter ([string]$account.DriveLetter) -AccountId ([string]$account.Id)
                    $status = Get-VirtualDriveStatus -AccountId $account.Id -ProviderId $account.ProviderId
                    if ($status.ProcessRunning) {
                        if (-not $status.IsMounted) { throw 'A mount process exists, but its assigned drive is not present.' }
                        $health = Test-VirtualDriveFilesystem -DriveRoot $status.DriveRoot -TimeoutSeconds 10
                        if (-not $health.Success) {
                            if ($health.State -eq 'Timeout') {
                                $results.Add([pscustomobject]@{
                                    AccountId = $account.Id
                                    State = 'FilesystemUnverified'
                                    Error = "The existing mount process and drive were retained; the root check timed out: $($health.Error)"
                                    DriveLetter = [string]$account.DriveLetter
                                })
                                $progress.AccountStages[[string]$account.Id] = [hashtable]::Synchronized(@{
                                    State = 'Mounted'
                                    Stage = 'Connected'
                                    StartedAt = [DateTime]::UtcNow
                                    StageStartedAt = [DateTime]::UtcNow
                                    Error = $null
                                })
                                continue
                            }
                            throw "Existing mount is not responsive: $($health.Error)"
                        }
                        $progress.AccountStages[[string]$account.Id] = [hashtable]::Synchronized(@{
                            State = 'Mounted'
                            Stage = 'Connected'
                            StartedAt = [DateTime]::UtcNow
                            StageStartedAt = [DateTime]::UtcNow
                            Error = $null
                        })
                        $results.Add([pscustomobject]@{ AccountId = $account.Id; State = 'ExistingProcess'; Error = $null; DriveLetter = [string]$account.DriveLetter })
                        continue
                    }

                    if ($account.ProviderId -eq 'gdrive') {
                        $accProg = [hashtable]::Synchronized(@{
                            State = 'Mounting'
                            Stage = "Initializing $($account.DriveLetter): mount"
                            StartedAt = [DateTime]::UtcNow
                            StageStartedAt = [DateTime]::UtcNow
                            Error = $null
                        })
                        $progress.AccountStages[[string]$account.Id] = $accProg
                        Set-StartupRestoreProgress -Progress $progress -Stage "Initializing $($account.DriveLetter): Google Drive mount" -ProviderId 'gdrive' -DriveLetter ([string]$account.DriveLetter) -AccountId ([string]$account.Id)

                        $mountResult = Invoke-GoogleDriveMountWithRetry -RemoteName 'gdrive' -AccountId $account.Id `
                            -DriveLetter $account.DriveLetter -VolumeLabel $account.DisplayName `
                            -CacheDirectory $accountCacheDirectory -CacheMaxGigabytes $accountCacheMaxGigabytes `
                            -ReadOnly:$([bool]$account.ReadOnly) -Progress $accProg

                        if ($mountResult.Success) {
                            $accProg.State = 'Mounted'
                            $accProg.Stage = 'Connected'
                            $results.Add([pscustomobject]@{ AccountId = $account.Id; State = 'Mounted'; Error = $null; DriveLetter = [string]$account.DriveLetter })
                        } else {
                            $accProg.State = $mountResult.State
                            $accProg.Stage = if ($mountResult.State -eq 'AuthRequired') { 'Sign-in required' } else { 'Connection failed' }
                            $accProg.Error = $mountResult.Error
                            $results.Add([pscustomobject]@{ AccountId = $account.Id; State = $mountResult.State; Error = $mountResult.Error; DriveLetter = [string]$account.DriveLetter })
                        }
                        continue
                    } elseif ($account.ProviderId -eq 'terabox' -and (Get-VerifiedRclonePath)) {
                        $progress.AccountStages[[string]$account.Id] = [hashtable]::Synchronized(@{
                            State = 'Mounting'
                            Stage = 'Connecting or starting mount'
                            StartedAt = [DateTime]::UtcNow
                            StageStartedAt = [DateTime]::UtcNow
                            Error = $null
                        })
                        Set-StartupRestoreProgress -Progress $progress -Stage 'Validating TeraBox session' -ProviderId 'terabox' -DriveLetter ([string]$account.DriveLetter) -AccountId ([string]$account.Id)
                        $environment = Get-TeraBoxRcloneEnvironment -AccountId $account.Id
                        $progress.AccountStages[[string]$account.Id] = [hashtable]::Synchronized(@{
                            State = 'Mounting'
                            Stage = 'Verifying mount'
                            StartedAt = [DateTime]::UtcNow
                            StageStartedAt = [DateTime]::UtcNow
                            Error = $null
                        })
                        Set-StartupRestoreProgress -Progress $progress -Stage "Starting $($account.DriveLetter): TeraBox mount (up to 90s)" -ProviderId 'terabox' -DriveLetter ([string]$account.DriveLetter) -AccountId ([string]$account.Id)
                        Start-VirtualDriveMount -RemoteName 'terabox' -ProviderId 'terabox' -AccountId $account.Id `
                            -DriveLetter $account.DriveLetter -VolumeLabel $account.DisplayName `
                            -CacheDirectory $accountCacheDirectory -CacheMaxGigabytes $accountCacheMaxGigabytes -EnvironmentVariables $environment `
                            -ReadOnly:$([bool]$account.ReadOnly) | Out-Null
                        $progress.AccountStages[[string]$account.Id] = [hashtable]::Synchronized(@{
                            State = 'Mounted'
                            Stage = 'Connected'
                            StartedAt = [DateTime]::UtcNow
                            StageStartedAt = [DateTime]::UtcNow
                            Error = $null
                        })
                        $results.Add([pscustomobject]@{ AccountId = $account.Id; State = 'Mounted'; Error = $null; DriveLetter = [string]$account.DriveLetter })
                    } elseif ($account.ProviderId -in @('vps', 'proton', 'mega', 's3')) {
                        Set-StartupRestoreProgress -Progress $progress -Stage 'Connecting saved account' -ProviderId ([string]$account.ProviderId) -DriveLetter ([string]$account.DriveLetter) -AccountId ([string]$account.Id)
                        $check = Test-CloudProviderBackendSession -ProviderId $account.ProviderId -AccountId $account.Id -Force
                        if (-not $check.IsValid) {
                            $message = Format-SanitizedDiagnosticMessage ([string]$check.Error)
                            $progress.AccountStages[[string]$account.Id].State = 'AuthRequired'
                            $progress.AccountStages[[string]$account.Id].Stage = 'Connection check failed'
                            $progress.AccountStages[[string]$account.Id].Error = $message
                            $results.Add([pscustomobject]@{ AccountId = $account.Id; State = 'AuthRequired'; Error = $message; DriveLetter = [string]$account.DriveLetter })
                            continue
                        }
                        $environment = Get-CloudProviderRcloneEnvironment -ProviderId $account.ProviderId -AccountId $account.Id -RemoteName $account.ProviderId
                        $mount = Start-VirtualDriveMount -RemoteName $account.ProviderId -ProviderId $account.ProviderId -AccountId $account.Id `
                            -DriveLetter $account.DriveLetter -VolumeLabel $account.DisplayName -CacheDirectory $accountCacheDirectory `
                            -CacheMaxGigabytes $accountCacheMaxGigabytes -EnvironmentVariables $environment -ReadOnly:$([bool]$account.ReadOnly)
                        $mountState = if ($mount.FilesystemVerified) { 'Mounted' } else { 'FilesystemUnverified' }
                        $progress.AccountStages[[string]$account.Id].State = $mountState
                        $progress.AccountStages[[string]$account.Id].Stage = if ($mount.FilesystemVerified) { 'Connected' } else { 'Filesystem check incomplete' }
                        $results.Add([pscustomobject]@{ AccountId = $account.Id; State = $mountState; Error = $null; DriveLetter = [string]$account.DriveLetter })
                    }
                } catch {
                    $restoreError = Format-SanitizedDiagnosticMessage ([string]$_.Exception.Message)
                    # A mount failure caused by missing per-account credentials is
                    # an authentication-stage failure, not a generic error: the
                    # Google rclone environment builder throws when the account
                    # has no tokens, and the TeraBox bridge fails when the
                    # account has no session. Mapping these to AuthRequired makes
                    # the card show 'Sign-in required' (with a bounded retry when
                    # the user signs in), and guarantees no false 'Mounted'
                    # result can ever be recorded from a failed launch.
                    $restoreState = if ($restoreError -match 'No Google Drive tokens|No valid TeraBox session|No local TeraBox session') { 'AuthRequired' } else { 'Error' }
                    $progress.AccountStages[[string]$account.Id] = [hashtable]::Synchronized(@{
                        State = $restoreState
                        Stage = 'Failed'
                        StartedAt = [DateTime]::UtcNow
                        StageStartedAt = [DateTime]::UtcNow
                        Error = $restoreError
                    })
                    $results.Add([pscustomobject]@{
                        AccountId = $account.Id
                        State = $restoreState
                        Error = $restoreError
                        DriveLetter = [string]$account.DriveLetter
                    })
                }
            }
        } else {
            # Fallback for legacy single-provider settings. Semantics mirror the
            # per-account branch exactly: an already-running mount process must
            # hold its assigned letter and pass a filesystem health probe before
            # success is recorded ('ExistingProcess'), a fresh start is the only
            # path that records 'Mounted', and an invalid session records its
            # true state (including 'AuthRequired') instead of a false success.
            try {
                $googleDriveLetter = [string](Get-PreferredDriveLetter 'gdrive')
                Set-StartupRestoreProgress -Progress $progress -Stage 'Validating Google Drive session' -ProviderId 'gdrive' -DriveLetter $googleDriveLetter
                $googleCheck = Test-GoogleDriveBackendSession
                $googleStatus = Get-VirtualDriveStatus -ProviderId 'gdrive'
                if ($googleCheck.IsValid) {
                    if ($googleStatus.ProcessRunning) {
                        if (-not $googleStatus.IsMounted) { throw 'A mount process exists, but its assigned drive is not present.' }
                        $health = Test-VirtualDriveFilesystem -DriveRoot $googleStatus.DriveRoot -TimeoutSeconds 10
                        if (-not $health.Success) { throw "Existing mount is not responsive: $($health.Error)" }
                        $results.Add([pscustomobject]@{ AccountId = 'gdrive'; State = 'ExistingProcess'; Error = $null; DriveLetter = [string]$googleStatus.DriveLetter })
                    } else {
                        Set-StartupRestoreProgress -Progress $progress -Stage "Starting $googleDriveLetter`: Google Drive mount (up to 90s)" -ProviderId 'gdrive' -DriveLetter $googleDriveLetter
                        $legacyProg = [hashtable]::Synchronized(@{ Stage = "Starting $googleDriveLetter`: Google Drive mount"; State = 'Connecting' })
                        $mountResult = Invoke-GoogleDriveMountWithRetry -RemoteName 'gdrive' `
                            -DriveLetter (Get-PreferredDriveLetter 'gdrive') -VolumeLabel 'Google Drive' `
                            -CacheDirectory $cacheDirectory -CacheMaxGigabytes ([int]$settings.CacheMaxGigabytes) `
                            -Progress $legacyProg
                        if ($mountResult.Success) {
                            $results.Add([pscustomobject]@{ AccountId = 'gdrive'; State = 'Mounted'; Error = $null; DriveLetter = [string](Get-PreferredDriveLetter 'gdrive') })
                        } else {
                            $results.Add([pscustomobject]@{ AccountId = 'gdrive'; State = $mountResult.State; Error = $mountResult.Error; DriveLetter = [string](Get-PreferredDriveLetter 'gdrive') })
                        }
                    }
                } else {
                    $results.Add([pscustomobject]@{ AccountId = 'gdrive'; State = [string](Get-SafeProperty $googleCheck 'State' 'Error'); Error = (Get-SafeProperty $googleCheck 'Error' 'Provider returned an incomplete status response.'); DriveLetter = [string](Get-PreferredDriveLetter 'gdrive') })
                }
            } catch {
                $results.Add([pscustomobject]@{ AccountId = 'gdrive'; State = 'Error'; Error = (Format-SanitizedDiagnosticMessage $_.Exception.Message); DriveLetter = [string](Get-PreferredDriveLetter 'gdrive') })
            }

            try {
                $teraBoxDriveLetter = [string](Get-PreferredDriveLetter 'terabox')
                Set-StartupRestoreProgress -Progress $progress -Stage 'Validating TeraBox session' -ProviderId 'terabox' -DriveLetter $teraBoxDriveLetter
                $teraBoxStatus = Get-VirtualDriveStatus -ProviderId 'terabox'
                if ($teraBoxStatus.ProcessRunning) {
                    # Same parity rules as gdrive: an existing process must hold
                    # its letter and answer a filesystem probe; success here is
                    # 'ExistingProcess', never 'Mounted'.
                    if (-not $teraBoxStatus.IsMounted) { throw 'A mount process exists, but its assigned drive is not present.' }
                    $health = Test-VirtualDriveFilesystem -DriveRoot $teraBoxStatus.DriveRoot -TimeoutSeconds 10
                    if (-not $health.Success) { throw "Existing mount is not responsive: $($health.Error)" }
                    $results.Add([pscustomobject]@{ AccountId = 'terabox'; State = 'ExistingProcess'; Error = $null; DriveLetter = [string]$teraBoxStatus.DriveLetter })
                } elseif ((Get-VerifiedRclonePath)) {
                    $legacyTbAccountId = ''
                    $teraBoxCheck = Test-TeraBoxBackendSession -AccountId $legacyTbAccountId
                    if (-not $teraBoxCheck.IsValid) {
                        $results.Add([pscustomobject]@{ AccountId = 'terabox'; State = [string](Get-SafeProperty $teraBoxCheck 'State' 'Error'); Error = (Get-SafeProperty $teraBoxCheck 'Error' 'Provider returned an incomplete status response.'); DriveLetter = [string](Get-PreferredDriveLetter 'terabox') })
                    } else {
                        $environment = Get-TeraBoxRcloneEnvironment -AccountId $legacyTbAccountId
                        Set-StartupRestoreProgress -Progress $progress -Stage "Starting $teraBoxDriveLetter`: TeraBox mount (up to 90s)" -ProviderId 'terabox' -DriveLetter $teraBoxDriveLetter
                        Start-VirtualDriveMount -RemoteName 'terabox' -ProviderId 'terabox' -AccountId $legacyTbAccountId `
                            -DriveLetter (Get-PreferredDriveLetter 'terabox') -VolumeLabel 'TeraBox' `
                            -CacheDirectory $cacheDirectory -CacheMaxGigabytes ([int]$settings.CacheMaxGigabytes) -EnvironmentVariables $environment | Out-Null
                        $results.Add([pscustomobject]@{ AccountId = 'terabox'; State = 'Mounted'; Error = $null; DriveLetter = [string](Get-PreferredDriveLetter 'terabox') })
                    }
                } else {
                    # No verified rclone binary: nothing can be mounted, so this
                    # is an error rather than a silent success.
                    $results.Add([pscustomobject]@{ AccountId = 'terabox'; State = 'Error'; Error = 'No verified rclone binary was found for the TeraBox mount.'; DriveLetter = [string](Get-PreferredDriveLetter 'terabox') })
                }
            } catch {
                $results.Add([pscustomobject]@{ AccountId = 'terabox'; State = 'Error'; Error = (Format-SanitizedDiagnosticMessage $_.Exception.Message); DriveLetter = [string](Get-PreferredDriveLetter 'terabox') })
            }
        }

        Set-StartupRestoreProgress -Progress $progress -Stage 'Recovery checks complete'
        return $results.ToArray()
    }
}

$script:StartupSequenceStarted = $false
function Start-ApplicationStartupSequence {
    if ($script:StartupSequenceStarted) { return }
    $script:StartupSequenceStarted = $true

    Invoke-MemoryTrim
    # Purge any stale loopback network redirector keys (##server#*) from Explorer MountPoints2
    # to guarantee all virtual cloud drives display under 'Devices and drives' with full storage capacity bars.
    try {
        $regBase = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Software\Microsoft\Windows\CurrentVersion\Explorer\MountPoints2', $true)
        if ($regBase) {
            $purged = $false
            foreach ($subKey in $regBase.GetSubKeyNames()) {
                if ($subKey -like '##server#*') {
                    try {
                        $regBase.DeleteSubKeyTree($subKey)
                        $purged = $true
                    } catch { }
                }
            }
            $regBase.Close()
            if ($purged) {
                try {
                    if ('NSCloudDrive.ExplorerNative' -as [type]) {
                        [NSCloudDrive.ExplorerNative]::SHChangeNotify(0x08000000, 0x0000, $null, [IntPtr]::Zero)
                    }
                } catch { }
            }
        }
    } catch { }
    if ($script:Settings.AutoMountDrives) {
        $script:StartupAutoMountPending = $true
    } else {
        try { Start-ProviderStatusRefreshWorker } catch { }
    }
    try { Start-StartupCacheRecoveryWorker } catch { }
    try {
        $recoverySummary = Invoke-StartupTransferQueueRecovery
        $script:TransferQueueStateUnavailable = $false

        # Automatically resume background transfer processing after restart silently without balloon popups
        if ($recoverySummary -and ([int]$recoverySummary.ResetCount -gt 0 -or [int]$recoverySummary.RecoveredCount -gt 0)) {
            try {
                if (Get-Command Request-CloudTransferQueueProcessing -ErrorAction SilentlyContinue) {
                    [void](Request-CloudTransferQueueProcessing)
                }
            } catch { }
        }
    } catch {
        $script:TransferQueueStateUnavailable = $true
        try {
            Write-NSCloudLog -Severity 'Error' -Operation 'transfer-state-recovery' `
                -Message 'Durable transfer state could not be loaded; automatic scheduling is paused and the count is unknown.'
        } catch { }
    }
    # VFS orphan copies are reconciled by Start-VirtualDriveMount only after rclone
    # reports the running mount's actual disk cache root. Until then the scanner
    # keeps every historical staged file visible without guessing a hash-root target.
    try { Load-TransferNotificationHistory } catch { }
    try {
        if (-not $script:DaemonControlledMode -and (Get-Command 'Start-AgentWebhookServer' -ErrorAction SilentlyContinue)) {
            Start-AgentWebhookServer -Port 5998 | Out-Null
        }
    } catch { }
    Update-AllUIState

    if ($script:Settings.AutoMountDrives) {
        Start-StartupAutoMountTimer
    }

    # Instant cached update banner restore + non-blocking background check
    try {
        $cachedUpd = Get-CachedUpdateStatus
        if ($cachedUpd -and $cachedUpd.UpdateAvailable) {
            Set-UpdateBannerState -Info $cachedUpd
        }
        if (Test-UpdateCheckEnabled -Settings $script:Settings) {
            Start-BackgroundUpdateCheck
        }
    } catch { }
}

$window.Add_Loaded({
    if (-not $Minimized) {
        $window.Activate() | Out-Null
        try {
            $wshell = New-Object -ComObject WScript.Shell
            $wshell.AppActivate('NS Cloud Drive') | Out-Null
        } catch { }
    }
    Start-ApplicationStartupSequence
    if (-not $Minimized -and (Get-Command Maybe-ShowWeeklyGreetingCard -ErrorAction SilentlyContinue)) {
        Maybe-ShowWeeklyGreetingCard
    }
})

# ==============================================================================
# ==============================================================================
# LIVE BACKGROUND TRANSFER ACTIVITY ENGINE
# ==============================================================================
$script:LastNotifiedTransferFile = ''
$script:LastActiveTransferInfo = $null
$script:LastCompletedTransferTime = [DateTime]::MinValue
$script:LastTransferCheck = [DateTime]::MinValue
$script:HasPendingTransferSync = $false
$script:QueueStallPollCycles = 0
$script:LastQueueStallRecovery = [DateTime]::MinValue
$script:LastStagedQueueAdoptionUtc = [DateTime]::MinValue
$script:LastPendingVfsScanUtc = [DateTime]::MinValue
$script:CachedPendingVfsFiles = @()
$script:PendingVfsRecoveryScanWorker = $null
$script:PendingVfsRecoveryScanFailed = $false
$script:PendingVfsScanHasSnapshot = $false
$script:PendingVfsRecoveryCandidates = @()
$script:PendingVfsRecoveryBatchName = ''
$script:TransferRemoteCheckWorker = $null
$script:TransferPreflightInventoryCache = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
$script:TransferRemoteVerificationResults = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
$script:TransferRemoteCheckSnapshotReady = $false
$script:TransferRemoteCheckFailed = $false
$script:TransferRemoteCheckRetryAfterUtc = [DateTime]::MinValue

function Resolve-PendingTransferAccount {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $false)]
        $PendingFile,
        [Parameter(Mandatory = $false)]
        $PendingQueueItem,
        [Parameter(Mandatory = $false)]
        [array]$Accounts = @()
    )

    if (-not $Accounts -or $Accounts.Count -eq 0) {
        return $null
    }

    $pAccId = if ($PendingFile) { [string](Get-SafeProperty $PendingFile 'AccountId' '') } else { '' }
    $pProvId = if ($PendingFile) { [string](Get-SafeProperty $PendingFile 'ProviderId' '') } else { '' }
    $pPath = if ($PendingFile) { [string](Get-SafeProperty $PendingFile 'Path' '') } else { '' }

    if (-not $pProvId -and $PendingQueueItem -and ($PendingQueueItem -is [System.Collections.IDictionary])) {
        if ($PendingQueueItem.ContainsKey('ProviderId') -and $PendingQueueItem['ProviderId']) {
            $pProvId = [string]$PendingQueueItem['ProviderId']
        }
    }

    # 1. Exact AccountId match
    if ($pAccId) {
        $m = $Accounts | Where-Object { [string](Get-SafeProperty $_ 'Id' '') -eq $pAccId } | Select-Object -First 1
        if ($m) { return $m }
    }

    # 2. Compound AccountId match (e.g. gdrive_<Id> or <Id> contained in pAccId)
    if ($pAccId) {
        $m = $Accounts | Where-Object {
            $accId = [string](Get-SafeProperty $_ 'Id' '')
            $accProv = [string](Get-SafeProperty $_ 'ProviderId' '')
            ($accId -and ($pAccId -eq "${accProv}_${accId}" -or $pAccId.EndsWith($accId) -or $pAccId.Contains($accId)))
        } | Select-Object -First 1
        if ($m) { return $m }
    }

    # 3. ProviderId match
    if ($pProvId) {
        $m = $Accounts | Where-Object { [string](Get-SafeProperty $_ 'ProviderId' '') -eq $pProvId } | Select-Object -First 1
        if ($m) { return $m }
    }

    # 4. Inferred provider from AccountId prefix or file path
    $inferred = ''
    if ($pAccId -match '^(gdrive|terabox)') {
        $inferred = $Matches[1].ToLowerInvariant()
    } elseif ($pPath -match '(?i)[\\/](gdrive|terabox)[\\/_{]') {
        $inferred = $Matches[1].ToLowerInvariant()
    }

    if ($inferred) {
        $m = $Accounts | Where-Object { [string](Get-SafeProperty $_ 'ProviderId' '') -eq $inferred } | Select-Object -First 1
        if ($m) { return $m }
    }

    return $null
}

function Format-LocalByteSize([int64]$Bytes) {
    if ($Bytes -ge 1TB) { return "$([Math]::Round($Bytes / 1TB, 2)) TB" }
    if ($Bytes -ge 1GB) { return "$([Math]::Round($Bytes / 1GB, 2)) GB" }
    if ($Bytes -ge 1MB) { return "$([Math]::Round($Bytes / 1MB, 1)) MB" }
    if ($Bytes -ge 1KB) { return "$([Math]::Round($Bytes / 1KB, 1)) KB" }
    return "$Bytes B"
}

function Format-CacheCleanupSummary {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][object]$Result)

    $cleanedBytes = [int64](Get-SafeProperty $Result 'CleanedBytes' 0L)
    $cleanedFiles = [int](Get-SafeProperty $Result 'CleanedFiles' 0)
    $skippedInUse = [int](Get-SafeProperty $Result 'SkippedInUseCount' 0)
    $skippedInUseBytes = [int64](Get-SafeProperty $Result 'SkippedInUseBytes' 0L)
    $skippedStaged = [int](Get-SafeProperty $Result 'SkippedStagedCount' 0)
    $skippedStagedBytes = [int64](Get-SafeProperty $Result 'SkippedStagedBytes' 0L)
    $skippedDetachedDirty = [int](Get-SafeProperty $Result 'SkippedDetachedDirtyCount' 0)
    $skippedDetachedDirtyBytes = [int64](Get-SafeProperty $Result 'SkippedDetachedDirtyBytes' 0L)
    $skippedMountOwned = [int](Get-SafeProperty $Result 'SkippedMountOwnedCount' 0)
    $skippedMountOwnedBytes = [int64](Get-SafeProperty $Result 'SkippedMountOwnedBytes' 0L)
    $otherProtected = [Math]::Max(0, ($skippedStaged - ($skippedDetachedDirty + $skippedMountOwned)))
    $otherProtectedBytes = [Math]::Max(0L, ($skippedStagedBytes - ($skippedDetachedDirtyBytes + $skippedMountOwnedBytes)))

    $preservedParts = [System.Collections.Generic.List[string]]::new()
    if ($skippedInUse -gt 0) {
        $preservedParts.Add("$skippedInUse in-use ($(Format-LocalByteSize $skippedInUseBytes))")
    }
    if ($skippedDetachedDirty -gt 0) {
        $preservedParts.Add("$skippedDetachedDirty detached VFS dirty/unknown ($(Format-LocalByteSize $skippedDetachedDirtyBytes))")
    }
    if ($skippedMountOwned -gt 0) {
        $preservedParts.Add("$skippedMountOwned mount-owned or ownership-unverified VFS ($(Format-LocalByteSize $skippedMountOwnedBytes))")
    }
    if ($otherProtected -gt 0) {
        $preservedParts.Add("$otherProtected other protected ($(Format-LocalByteSize $otherProtectedBytes))")
    }

    $summary = "Cleaned $(Format-LocalByteSize $cleanedBytes) ($cleanedFiles file(s))."
    if ($preservedParts.Count -gt 0) {
        $summary += " Preserved: $($preservedParts -join '; ')."
    } else {
        $summary += ' Preserved: 0 files.'
    }
    if ($skippedDetachedDirty -gt 0) {
        $summary += ' An empty current transfer queue does not prove detached uploads finished.'
    }
    return $summary
}

function Update-LiveTransferActivity {
    if ($script:ActiveModalOpen) { return }
    $now = [DateTime]::UtcNow
    $interval = if ($script:LastActiveTransferInfo -or $script:HasPendingTransferSync) { 4.0 } else { 15.0 }
    if (($now - $script:LastTransferCheck).TotalSeconds -lt $interval) { return }
    $script:LastTransferCheck = $now

    $activeTransfer = $null
    $activeAccount = $null
    $activeDrive = $null
    $allActiveTransfers = [System.Collections.Generic.List[PSObject]]::new()
    $mountedCachePaths = [System.Collections.Generic.List[string]]::new()
    $mountCacheOwnershipKnown = $true
    $accounts = @()

    try {
        $accounts = @(Get-CloudAccounts)
        foreach ($acc in $accounts) {
            $letter = [string]$acc.DriveLetter
            $vfs = Get-VirtualDriveVfsStats -DriveLetter $letter -AccountId ([string]$acc.Id) -ProviderId ([string]$acc.ProviderId)
            # The live cache root is defined per mount, not per active upload. It must be
            # known even while idle so staged files in superseded roots are identified.
            if ($vfs.IsActive -and $vfs.DiskCachePath) {
                $mountedCachePaths.Add([string]$vfs.DiskCachePath)
            } elseif ($vfs.IsActive) {
                $mountCacheOwnershipKnown = $false
            } elseif ([string]$vfs.State -eq 'Remote state unknown') {
                $mountStatus = Get-VirtualDriveStatus -DriveLetter $letter -AccountId ([string]$acc.Id) -ProviderId ([string]$acc.ProviderId)
                if ($mountStatus.IsMounted -or $mountStatus.ProcessRunning) { $mountCacheOwnershipKnown = $false }
            }
            if ($vfs.IsActive -and ($vfs.UploadsInProgress -gt 0 -or $vfs.UploadsQueued -gt 0 -or ($vfs.Transferring -and $vfs.Transferring.Count -gt 0))) {
                $allActiveTransfers.Add([PSCustomObject]@{
                    Vfs = $vfs
                    Account = $acc
                    Drive = $letter.ToUpperInvariant().TrimEnd(':')
                })
            }
        }
    } catch { $mountCacheOwnershipKnown = $false }

    # Legacy single-provider mounts are not represented in Get-CloudAccounts.
    # Include their live roots too, and fail closed if an active root is unknown.
    $accountProviders = @($accounts | ForEach-Object { ([string]$_.ProviderId).ToLowerInvariant() })
    foreach ($legacyProvider in @('gdrive', 'terabox')) {
        if ($accountProviders -contains $legacyProvider) { continue }
        try {
            $legacyVfs = Get-VirtualDriveVfsStats -ProviderId $legacyProvider
            if ($legacyVfs.IsActive -and $legacyVfs.DiskCachePath) {
                if (-not $mountedCachePaths.Contains([string]$legacyVfs.DiskCachePath)) { $mountedCachePaths.Add([string]$legacyVfs.DiskCachePath) }
            } elseif ($legacyVfs.IsActive) {
                $mountCacheOwnershipKnown = $false
            } elseif ([string]$legacyVfs.State -eq 'Remote state unknown') {
                $legacyStatus = Get-VirtualDriveStatus -ProviderId $legacyProvider
                if ($legacyStatus.IsMounted -or $legacyStatus.ProcessRunning) { $mountCacheOwnershipKnown = $false }
            }
        } catch { $mountCacheOwnershipKnown = $false }
    }

    $pendingVfsFiles = @()
    $pendingQueueItems = @()
    $pendingCount = 0
    $queueScanUnavailable = $false
    $vfsScanUnavailable = $false

    $rawQueue = @()
    try {
        if (Get-Command Get-CloudTransferQueue -ErrorAction SilentlyContinue) {
            $qRes = Get-CloudTransferQueue
            $rawQueue = if ($qRes -is [array] -and $qRes.Count -gt 0 -and $qRes[0] -is [array]) {
                @($qRes[0])
            } elseif ($null -ne $qRes) {
                @($qRes)
            } else {
                @()
            }
        }
    } catch { $queueScanUnavailable = $true }

    $pendingQueueItems = @($rawQueue | Where-Object {
        $null -ne $_ -and ($_ -is [System.Collections.IDictionary]) -and $_.ContainsKey('Status') -and
        $_['Status'] -in @('Queued', 'Uploading', 'Staging', 'Waiting for network/provider', 'Upload pending remote confirmation', 'Awaiting remote confirmation', 'Verifying remote file')
    })

    # Complete background scans and apply queue mutations in this queue-owning
    # runspace. Recursive disk I/O stays off the UI thread; remote inventory is
    # deferred to the transfer scheduler, which batches by destination folder.
    $scanCompleted = Complete-PendingVfsRecoveryScanWorker
    if ($scanCompleted) {
        try {
            $refreshedQueue = Get-CloudTransferQueue
            $rawQueue = if ($refreshedQueue -is [array] -and $refreshedQueue.Count -gt 0 -and $refreshedQueue[0] -is [array]) {
                @($refreshedQueue[0])
            } elseif ($null -ne $refreshedQueue) {
                @($refreshedQueue)
            } else {
                @()
            }
            $pendingQueueItems = @($rawQueue | Where-Object {
                $null -ne $_ -and ($_ -is [System.Collections.IDictionary]) -and $_.ContainsKey('Status') -and
                $_['Status'] -in @('Queued', 'Uploading', 'Staging', 'Waiting for network/provider', 'Upload pending remote confirmation', 'Awaiting remote confirmation', 'Verifying remote file')
            })
        } catch { $queueScanUnavailable = $true }
    }
    $linkedCacheJobs = Complete-SelectedStagedCacheLinkWorker
    if ($linkedCacheJobs -gt 0) {
        try {
            $linkedQueue = Get-CloudTransferQueue
            $rawQueue = if ($linkedQueue -is [array] -and $linkedQueue.Count -gt 0 -and $linkedQueue[0] -is [array]) { @($linkedQueue[0]) } elseif ($null -ne $linkedQueue) { @($linkedQueue) } else { @() }
            $pendingQueueItems = @($rawQueue | Where-Object {
                $null -ne $_ -and ($_ -is [System.Collections.IDictionary]) -and $_.ContainsKey('Status') -and
                $_['Status'] -in @('Queued', 'Uploading', 'Staging', 'Waiting for network/provider', 'Upload pending remote confirmation', 'Awaiting remote confirmation', 'Verifying remote file')
            })
        } catch { $queueScanUnavailable = $true }
    }
    [void](Start-SelectedStagedCacheLinkWorker -Candidates $script:CachedPendingVfsFiles)
    $untrackedStagedFiles = @($script:CachedPendingVfsFiles | Where-Object { [bool](Get-SafeProperty $_ 'IsOutsideActiveCache' $false) })

    # Orphaned dirty cache files are not an upload manifest. The scanner is
    # informational only; the user must re-drop original files to create durable
    # jobs. Those jobs can resume after restart and perform exact remote checks.
    $script:PendingVfsRecoveryCandidates = @()

    # Scan after startup mount ownership is resolved. Active-root entries remain
    # owned by rclone; orphan entries are review-only and never auto-adopted.
    if (-not $script:PendingVfsRecoveryScanWorker -and $script:PendingVfsRecoveryCandidates.Count -eq 0 -and
        ([DateTime]::UtcNow - $script:LastPendingVfsScanUtc).TotalSeconds -ge 30.0) {
        $activeCachePaths = @($mountedCachePaths | Where-Object { $_ })
        [void](Start-PendingVfsRecoveryScanWorker -ActiveCachePaths $activeCachePaths -ActiveCacheOwnershipKnown:$mountCacheOwnershipKnown)
    }
    # Keep empty and single-item snapshots as arrays. Under strict mode an empty
    # conditional result becomes $null, while a one-item result becomes scalar;
    # both break the collection count/index operations below during dispatcher ticks.
    $pendingVfsFiles = @($script:CachedPendingVfsFiles)
    $vfsScanUnavailable = [bool]$script:PendingVfsRecoveryScanFailed

    # Active dirty files belong to rclone. Orphaned entries are review-only because
    # the cache does not retain the user's original file selection.
    $pendingSummary = if (Get-Command Get-CloudTransferPendingSummary -ErrorAction SilentlyContinue) {
        Get-CloudTransferPendingSummary -QueueItems $rawQueue -StagedFiles $pendingVfsFiles -RequireSelectionForOrphanedStaging
    } else {
        [ordered]@{ PendingCount = $pendingQueueItems.Count + $pendingVfsFiles.Count; FailedCount = 0; ConflictCount = 0; NeedsReviewCount = 0; UntrackedStagedCount = 0 }
    }
    $untrackedStagedCount = [int](Get-SafeProperty $pendingSummary 'UntrackedStagedCount' 0)
    if ($scanCompleted -and $untrackedStagedCount -gt 0) {
        $pendingFingerprint = ($untrackedStagedFiles | ForEach-Object { "$($_.Path):$($_.Length):$($_.LastWriteTimeUtc)" } | Sort-Object) -join ';'
        if ($pendingFingerprint -and $pendingFingerprint -ne $script:LastNotifiedPendingFingerprint) {
            $script:LastNotifiedPendingFingerprint = $pendingFingerprint
            $notifySync = if ($script:Settings.Contains('NotifyOnBackgroundSync')) { [bool]$script:Settings.NotifyOnBackgroundSync } else { $true }
            if ($script:Settings.EnableNotifications -and $notifySync -and
                -not (Test-NotificationsSnoozed $script:Settings) -and $notifyIcon) {
                $msg = "Found $untrackedStagedCount untracked staged cache file(s) from an older session. Re-drop the original files to resume; these entries were kept for review."
                $notifyIcon.ShowBalloonTip(6000, 'NS Cloud Drive - Files Need Review', $msg, [System.Windows.Forms.ToolTipIcon]::Warning)
            }
            try {
                Write-NSCloudLog -Severity 'Warning' -Operation 'staged-vfs-recovery' `
                    -Message "Found $untrackedStagedCount orphaned staged cache file(s); automatic upload was withheld because the original selection is unknown. Re-drop the source files to create durable jobs."
            } catch { }
        }
    }
    $stateUnavailable = ([bool]$script:TransferQueueStateUnavailable -or $queueScanUnavailable -or $vfsScanUnavailable)
    $pendingCount = if ($stateUnavailable) { -1 } else { [int]$pendingSummary.PendingCount }
    $script:HasPendingTransferSync = ($stateUnavailable -or $pendingCount -gt 0 -or [int]$pendingSummary.FailedCount -gt 0 -or [int]$pendingSummary.NeedsReviewCount -gt 0)

    if ($allActiveTransfers.Count -gt 0) {
        $chosen = $allActiveTransfers | Sort-Object -Property @{ Expression = { if ($_.Vfs.Transferring -and $_.Vfs.Transferring.Count -gt 0) { 0 } elseif ($_.Vfs.UploadsInProgress -gt 0) { 1 } else { 2 } } } | Select-Object -First 1
        $activeTransfer = $chosen.Vfs
        $activeAccount = $chosen.Account
        $activeDrive = $chosen.Drive
    } else {
        if ($pendingVfsFiles.Count -gt 0 -or $pendingQueueItems.Count -gt 0) {
            $firstPf = if ($pendingVfsFiles.Count -gt 0) { $pendingVfsFiles[0] } else { $null }
            $firstPq = if ($pendingQueueItems.Count -gt 0) { $pendingQueueItems[0] } else { $null }
            $matchingAcc = Resolve-PendingTransferAccount -PendingFile $firstPf -PendingQueueItem $firstPq -Accounts $accounts
            if ($matchingAcc) {
                $activeAccount = $matchingAcc
                $activeDrive = [string]$matchingAcc.DriveLetter
                $script:CurrentActiveTransferDrive = $activeDrive
            }
        }
    }

    # rclone can only act on staged files that sit inside a live cache root. Files left in
    # a superseded root are review-only until an explicit selection matches them; never
    # refresh the mount as though rclone could upload an unlinked orphan.
    $rcloneActionableStaged = @($pendingVfsFiles | Where-Object { -not [bool](Get-SafeProperty $_ 'IsOutsideActiveCache' $false) })

    # Queue stall detection & recovery: if pending staged files exist, but rclone is idle across multiple cycles
    if ($rcloneActionableStaged.Count -gt 0 -and $allActiveTransfers.Count -eq 0) {
        $script:QueueStallPollCycles++
        if ($script:QueueStallPollCycles -ge 2) {
            $stallNow = [DateTime]::UtcNow
            if (($stallNow - $script:LastQueueStallRecovery).TotalSeconds -ge 60.0) {
                $script:LastQueueStallRecovery = $stallNow

                $stallDrive = if ($activeDrive) {
                    $activeDrive
                } elseif ($script:CurrentActiveTransferDrive) {
                    [string]$script:CurrentActiveTransferDrive
                } else {
                    ''
                }

                if ($stallDrive) {
                    $cleanLetter = $stallDrive.ToUpperInvariant().TrimEnd(':').TrimEnd('\')
                    $mountRoot = "${cleanLetter}:\"
                    $rcPort = 5580 + ([int]$cleanLetter[0] - [int][char]'A')

                    [NSCloudDrive.VfsLivenessHelper]::TouchDirectoryAsync($mountRoot)
                    [NSCloudDrive.VfsLivenessHelper]::RefreshVfsAsync($rcPort)

                    if (Get-Command Write-NSCloudLog -ErrorAction SilentlyContinue) {
                        try {
                            $accLogId = if ($activeAccount) { [string]$activeAccount.Id } else { 'virtual-drive' }
                            Write-NSCloudLog -Severity 'Info' -AccountId $accLogId -Operation 'queue-watchdog' `
                                -Message "No active upload was visible while $($rcloneActionableStaged.Count) staged file(s) remained. Requested one non-blocking root refresh on ${mountRoot} (port $rcPort)."
                        } catch { }
                    }
                }
            }
        }
    } else {
        $script:QueueStallPollCycles = 0
    }

    $notificationsAllowed = ($script:Settings.EnableNotifications -and -not (Test-NotificationsSnoozed $script:Settings))
    $minBytes = if ($script:Settings.MinNotificationFileSizeBytes) { [int64]$script:Settings.MinNotificationFileSizeBytes } else { 5242880L }

    # Group queue items by BatchId
    $batchMap = @{}
    foreach ($qItem in $rawQueue) {
        if ($null -eq $qItem -or -not ($qItem -is [System.Collections.IDictionary])) { continue }
        $bId = if ($qItem.ContainsKey('BatchId') -and $qItem['BatchId']) { [string]$qItem['BatchId'] } else { '' }
        if ($bId) {
            if (-not $batchMap.ContainsKey($bId)) {
                $batchMap[$bId] = [System.Collections.Generic.List[hashtable]]::new()
            }
            $batchMap[$bId].Add($qItem)
        }
    }

    # Consolidated batch notifications
    foreach ($bId in @($batchMap.Keys)) {
        $bItems = $batchMap[$bId]
        if ($bItems.Count -gt 1) {
            $bName = if ($bItems[0].ContainsKey('BatchName') -and $bItems[0]['BatchName']) { [string]$bItems[0]['BatchName'] } else { "Batch-$bId" }
            $bProv = if ($bItems[0].ContainsKey('ProviderId') -and $bItems[0]['ProviderId']) { [string]$bItems[0]['ProviderId'] } else { 'Cloud Storage' }
            $bDrive = if ($activeDrive) { $activeDrive } else { 'G' }
            $totalFiles = $bItems.Count
            $totalSizeBytes = 0L
            foreach ($bi in $bItems) {
                if ($bi.ContainsKey('FileSizeBytes') -and $bi['FileSizeBytes']) {
                    $totalSizeBytes += [int64]$bi['FileSizeBytes']
                }
            }
            $totalSizeStr = Format-LocalByteSize $totalSizeBytes

            $hasActive = ($bItems | Where-Object { $_['Status'] -in @('Uploading', 'Staging', 'Queued', 'Awaiting remote confirmation', 'Verifying remote file') })
            if ($hasActive) {
                if (-not $bId.StartsWith('recovery_') -and (Test-AndSetNotifiedEventKey "batch_start:${bId}")) {
                    if ($notificationsAllowed -and $script:Settings.NotifyOnUploadStart) {
                        try {
                            $notifyIcon.ShowBalloonTip(4000, "NS Cloud Drive - Batch Upload Started", "Batch '$bName' ($totalFiles files, $totalSizeStr) staged on drive ${bDrive}:. Uploading to $bProv in background.", [System.Windows.Forms.ToolTipIcon]::None)
                        } catch { }
                    }
                }
            }

            $allConfirmed = $true
            foreach ($it in $bItems) {
                if ($it['Status'] -ne 'Completed and remotely confirmed') {
                    $allConfirmed = $false
                    break
                }
            }
            if ($allConfirmed -and $totalFiles -gt 0) {
                if (-not $bId.StartsWith('recovery_') -and (Test-AndSetNotifiedEventKey "batch_complete:${bId}")) {
                    if ($notificationsAllowed -and $script:Settings.NotifyOnUploadComplete) {
                        try {
                            $rc = Format-ReliefNotification -Kind 'batch_complete' -Name $bName -Provider $bProv -FileCount $totalFiles -Bytes $totalSizeBytes
                            $notifyIcon.ShowBalloonTip(4500, [string]$rc.Title, [string]$rc.Body, [System.Windows.Forms.ToolTipIcon]::None)
                            if ((Get-Command Get-ProtectedSavedSummary -ErrorAction SilentlyContinue) -and (Get-Command Claim-NewMilestones -ErrorAction SilentlyContinue)) {
                                $msSum = Get-ProtectedSavedSummary -Settings $script:Settings
                                $newMs = @(Claim-NewMilestones -Summary $msSum)
                                if ($newMs.Count -gt 0) {
                                    $notifyIcon.ShowBalloonTip(5000, ("Loop Milestone: " + [string]$newMs[0].Title), [string]$newMs[0].Body, [System.Windows.Forms.ToolTipIcon]::Info)
                                }
                            }
                        } catch { }
                    }
                    Add-TransferNotificationEvent -JobId '' -BatchId $bId -BatchName $bName -FileName "Batch: $bName ($totalFiles files)" -DriveLetter $bDrive -ProviderName $bProv -FileSizeBytes $totalSizeBytes -BytesTransferred $totalSizeBytes -Status 'Completed and remotely confirmed' -Error '' -VerificationType 'Remote confirmation verified'
                }
            }
        }
    }

    # Granular queue lifecycle events and actionable alerts
    foreach ($qItem in $rawQueue) {
        if ($null -eq $qItem -or -not ($qItem -is [System.Collections.IDictionary])) { continue }
        $qStatus = if ($qItem.ContainsKey('Status')) { [string]$qItem['Status'] } else { 'Queued' }
        $qFileName = if ($qItem.ContainsKey('FileName')) { [string]$qItem['FileName'] } else { 'Transfer file' }
        $qJobId = if ($qItem.ContainsKey('JobId') -and $qItem['JobId']) { [string]$qItem['JobId'] } elseif ($qItem.ContainsKey('QueueId')) { [string]$qItem['QueueId'] } else { $qFileName }
        $qErr = if ($qItem.ContainsKey('LastError')) { [string]$qItem['LastError'] } else { '' }
        $qRetry = if ($qItem.ContainsKey('RetryCount')) { [int]$qItem['RetryCount'] } else { 0 }
        $qMaxRetry = if ($qItem.ContainsKey('MaxRetries')) { [int]$qItem['MaxRetries'] } else { 3 }
        $qSize = if ($qItem.ContainsKey('FileSizeBytes')) { [int64]$qItem['FileSizeBytes'] } else { 0L }
        $qBytes = if ($qItem.ContainsKey('BytesTransferred')) { [int64]$qItem['BytesTransferred'] } else { 0L }
        $qBatchId = if ($qItem.ContainsKey('BatchId')) { [string]$qItem['BatchId'] } else { '' }
        $qBatchName = if ($qItem.ContainsKey('BatchName')) { [string]$qItem['BatchName'] } else { '' }
        $isMultiFileBatch = ($qBatchId -and $batchMap.ContainsKey($qBatchId) -and $batchMap[$qBatchId].Count -gt 1)
        $qProv = if ($qItem.ContainsKey('ProviderId')) { [string]$qItem['ProviderId'] } else { 'Cloud Storage' }
        $qDrive = if ($activeDrive) { $activeDrive } else { 'G' }

        if ($qStatus -eq 'Failed' -or ($qRetry -ge $qMaxRetry -and $qStatus -ne 'Completed and remotely confirmed')) {
            if (Test-AndSetNotifiedEventKey "${qJobId}:Failed") {
                if ($notificationsAllowed) {
                    try {
                        $rf = Format-ReliefNotification -Kind 'transfer_failed' -Name $qFileName -Provider $qProv -ErrorText $qErr
                        $notifyIcon.ShowBalloonTip(5000, [string]$rf.Title, [string]$rf.Body, [System.Windows.Forms.ToolTipIcon]::Warning)
                    } catch { }
                }
                Add-TransferNotificationEvent -JobId $qJobId -BatchId $qBatchId -BatchName $qBatchName -FileName $qFileName -DriveLetter $qDrive -ProviderName $qProv -FileSizeBytes $qSize -BytesTransferred $qBytes -Status 'Failed' -Error $qErr
            }
        } elseif ($qStatus -eq 'Waiting for network/provider' -or ($qRetry -gt 0 -and $qStatus -notin @('Completed and remotely confirmed', 'Failed', 'Cancelled'))) {
            if (Test-AndSetNotifiedEventKey "${qJobId}:Retrying_${qRetry}") {
                Add-TransferNotificationEvent -JobId $qJobId -BatchId $qBatchId -BatchName $qBatchName -FileName $qFileName -DriveLetter $qDrive -ProviderName $qProv -FileSizeBytes $qSize -BytesTransferred $qBytes -Status 'Waiting for network/provider' -Error $qErr
            }
        } elseif ($qStatus -eq 'Completed and remotely confirmed') {
            if (Test-AndSetNotifiedEventKey "${qJobId}:Completed") {
                $vType = if ($qItem.ContainsKey('VerificationType')) { [string]$qItem['VerificationType'] } else { 'MD5 Checksum' }
                $rHash = if ($qItem.ContainsKey('RemoteHash')) { [string]$qItem['RemoteHash'] } else { '' }
                Add-TransferNotificationEvent -JobId $qJobId -BatchId $qBatchId -BatchName $qBatchName -FileName $qFileName -DriveLetter $qDrive -ProviderName $qProv -FileSizeBytes $qSize -BytesTransferred $qSize -Status 'Completed and remotely confirmed' -Error '' -VerificationType $vType -RemoteHash $rHash

                if (-not $isMultiFileBatch -and $notificationsAllowed -and $script:Settings.NotifyOnUploadComplete -and $qSize -ge $minBytes) {
                    try {
                        $rc = Format-ReliefNotification -Kind 'file_complete' -Name $qFileName -Provider $qProv -Bytes $qSize
                        $notifyIcon.ShowBalloonTip(4500, [string]$rc.Title, [string]$rc.Body, [System.Windows.Forms.ToolTipIcon]::None)
                    } catch { }
                }
            }
        }
    }

    if ($activeTransfer) {
        $script:CurrentActiveTransferDrive = $activeDrive
        $transferList = @($activeTransfer.Transferring)
        $t = if ($transferList.Count -gt 0) {
            $upItem = $transferList | Where-Object { $null -ne $_ -and (Get-SafeProperty $_ 'Direction' '') -eq 'Upload' } | Select-Object -First 1
            if ($upItem) { $upItem } else { $transferList[0] }
        } else {
            $null
        }

        # Direction comes from the specific rclone transfer item. It is never inferred
        # from mount-wide upload counters, so a read-through cache hydration cannot be
        # presented as an upload.
        $direction = if ($t) { [string](Get-SafeProperty $t 'Direction' 'Unknown') } else { 'Unknown' }
        $isUpload = ($direction -eq 'Upload')
        $isHydration = ($direction -eq 'VfsCacheHydration')
        $isKnownDirection = ($direction -in @('Upload', 'VfsCacheHydration', 'CloudToCloud'))
        $script:CurrentTransferDirection = $direction

        $fileName = if ($t -and (Get-SafeProperty $t 'Name' '')) {
            [System.IO.Path]::GetFileName([string]$t.Name)
        } else {
            'Synchronizing staged files...'
        }

        $fileSize = if ($t -and (Get-SafeProperty $t 'Size' 0L)) { [int64]$t.Size } else { [int64]$activeTransfer.CacheBytesUsed }
        $bytesTransferred = if ($t -and (Get-SafeProperty $t 'Bytes' 0L)) { [int64]$t.Bytes } else { [int64]$activeTransfer.BytesTransferred }
        $speed = if ($t -and (Get-SafeProperty $t 'Speed' 0.0) -gt 0) { [double]$t.Speed } else { [double]$activeTransfer.TransferSpeed }
        $pct = if ($t -and (Get-SafeProperty $t 'Percentage' 0.0) -gt 0) {
            [double]$t.Percentage
        } elseif ($fileSize -gt 0 -and $bytesTransferred -gt 0) {
            [Math]::Min(100.0, [Math]::Round(($bytesTransferred / [double]$fileSize) * 100.0, 1))
        } else {
            0.0
        }
        $etaSec = if ($t -and $null -ne (Get-SafeProperty $t 'Eta' $null)) { $t.Eta } elseif ($activeTransfer.OverallEta) { $activeTransfer.OverallEta } else { $null }

        $providerName = if ($activeAccount) { [string]$activeAccount.DisplayName } else { "Drive ${activeDrive}:" }
        $speedFormatted = if ($isUpload) {
            if ($activeTransfer.UploadsInProgress -gt 0 -or ($t -and $speed -gt 0)) {
                Format-TransferThroughput -BytesPerSec $speed
            } else {
                "Local SSD staging complete " + [char]0x2022 + " Cloud upload pending"
            }
        } else {
            Format-TransferThroughput -BytesPerSec $speed
        }
        $etaFormatted = Format-EtaTimeSpan $etaSec
        $sizeFormatted = if ($fileSize -gt 0) { Format-LocalByteSize $fileSize } else { '' }
        $bytesFormatted = if ($bytesTransferred -gt 0) { Format-LocalByteSize $bytesTransferred } else { '0 B' }
        $bytesRemaining = [Math]::Max(0L, $fileSize - $bytesTransferred)
        $remainingFormatted = if ($bytesRemaining -gt 0) { Format-LocalByteSize $bytesRemaining } else { '0 B' }

        $planWarning = ""
        if ($activeAccount -and $fileSize -gt 0L) {
            $provId = [string](Get-SafeProperty $activeAccount 'ProviderId' '')
            if ($provId -eq 'terabox' -and $fileSize -gt 4000000000L) {
                $planWarning = " " + [char]0x2022 + " [Warning: File exceeds TeraBox 4.0 GB free plan limit]"
            }
        }

        $tSrc = if ($t) { [string](Get-SafeProperty $t 'SrcFs' '') } else { '' }
        $tDst = if ($t) { [string](Get-SafeProperty $t 'DstFs' '') } else { '' }
        $sourceDesc = if ($tSrc) { "Local path ($tSrc)" } else { 'Local source' }
        $destDesc = if ($tDst) { "Cloud ($tDst)" } else { "$providerName (${activeDrive}:)" }
        if ($isUpload -and -not $tDst) { $destDesc = "$providerName (${activeDrive}:)" }

        $routeText = switch ($direction) {
            'Upload' { "From: Local SSD Cache $([char]0x2192) To: $destDesc" }
            'VfsCacheHydration' { "From: $destDesc $([char]0x2192) To: Local VFS read cache (background)" }
            'CloudToCloud' { "From: Cloud $([char]0x2192) To: Cloud" }
            default { 'Direction unresolved (read-only VFS activity)' }
        }

        $statusPrefix = if ($isHydration) {
            'Hydrating VFS read cache (background)'
        } elseif (-not $isKnownDirection) {
            'VFS activity (direction unknown)'
        } elseif ($script:CurrentTransferPaused) {
            if ($isUpload) { 'Upload Paused' } else { 'Transfer Paused' }
        } elseif ($isUpload) {
            if ($activeTransfer.UploadsInProgress -gt 0 -or ($t -and $speed -gt 0)) {
                'Uploading to Cloud'
            } else {
                'Staged on SSD cache ' + [char]0x2022 + ' Queued for upload'
            }
        } else {
            'Streaming from Cloud'
        }

        # A VFS hydration is a background read, not a user-initiated transfer. There is
        # no per-file rclone cancel or pause API, and the only available control throttles
        # the entire mount, so never offer one for it. Log one sanitized observation per
        # file per 5 minutes so the external reader can be identified from evidence.
        if ($isHydration) {
            $hydrationKey = "${activeDrive}:" + [string](Get-SafeProperty $t 'RelativePath' $fileName)
            if (([DateTime]::UtcNow - $script:LastVfsHydrationLogUtc).TotalSeconds -ge 300.0 -or $script:LastVfsHydrationLogKey -ne $hydrationKey) {
                $script:LastVfsHydrationLogUtc = [DateTime]::UtcNow
                $script:LastVfsHydrationLogKey = $hydrationKey
                if (Get-Command Write-NSCloudLog -ErrorAction SilentlyContinue) {
                    try {
                        Write-NSCloudLog -Severity 'Info' -AccountId ([string](Get-SafeProperty $activeAccount 'Id' 'virtual-drive')) -Operation 'vfs-cache-hydration' `
                            -Message ("Observed a read-through VFS cache hydration (not a download job): " + (Format-SanitizedDiagnosticMessage $fileName) + " from " + (Format-SanitizedDiagnosticMessage $tSrc) + " to " + (Format-SanitizedDiagnosticMessage $tDst) + ". No transfer job was created.")
                    } catch { }
                }
            }
        }

        if (-not ($script:AppRunningLive -and $window -and -not $window.IsVisible)) {
            # Update Disks dashboard card
            $liveTransferFileName.Text = $fileName
        $liveTransferDriveBadgeText.Text = "${activeDrive}: " + [char]0x2022 + " $providerName"
        $liveTransferRoute.Text = $routeText
        $liveTransferProgressBar.Value = [Math]::Max(0.0, [Math]::Min(100.0, $pct))
        $liveTransferProgressBar.IsIndeterminate = ($pct -le 0.0 -and $isUpload -and $activeTransfer.UploadsQueued -gt 0)

        # Cloud verification applies to uploads only. A hydration that reaches 100% is
        # simply a completed cache read, not an upload awaiting remote confirmation.
        $isPendingConfirmation = ($isUpload -and ($pct -ge 100.0 -or ($fileSize -gt 0 -and $bytesRemaining -eq 0L)))
        if ($isPendingConfirmation) {
            $liveTransferDetails.Text = "${statusPrefix}: $bytesFormatted of $sizeFormatted (100% complete) " + [char]0x2022 + " All bytes transmitted " + [char]0x2022 + " Awaiting cloud verification"
            $liveTransferEta.Text = if ($script:CurrentTransferPaused) { "Paused" } else { "Awaiting remote confirmation..." }
        } else {
            $liveTransferDetails.Text = "${statusPrefix}: $bytesFormatted of $sizeFormatted ($([Math]::Round($pct, 1))% " + [char]0x2022 + " $remainingFormatted left) " + [char]0x2022 + " $speedFormatted$planWarning"
            $liveTransferEta.Text = if ($isHydration) {
                "Background cache read..."
            } elseif (-not $isKnownDirection) {
                "Direction unresolved"
            } elseif ($script:CurrentTransferPaused) {
                "Paused"
            } elseif ($etaSec -gt 0) {
                "~$etaFormatted remaining"
            } elseif ($isUpload -and $activeTransfer.UploadsQueued -gt 0) {
                "Starting upload..."
            } else {
                "Streaming..."
            }
        }
        $ltPauseBtn.Content = if ($isHydration -or -not $isKnownDirection) { "No per-file pause" } elseif ($script:CurrentTransferPaused) { [string][char]0x25B6 + " Resume" } else { [string][char]0x23F8 + " Pause" }
        $ltPauseBtn.IsEnabled = $isKnownDirection
        $ltCancelBtn.IsEnabled = $isUpload

        if ($isUpload -and -not $script:CurrentTransferPaused -and -not $isPendingConfirmation) {
            $liveTransferNote.Text = "Local write complete " + [char]0x2022 + " Streaming to cloud"
            $liveTransferNote.Visibility = [System.Windows.Visibility]::Visible
        } else {
            $liveTransferNote.Text = ""
            $liveTransferNote.Visibility = [System.Windows.Visibility]::Collapsed
        }

        if ($liveTransferCard.Visibility -ne [System.Windows.Visibility]::Visible) {
            $liveTransferCard.Visibility = [System.Windows.Visibility]::Visible
        }

        # Populate multi-transfer queue in Disks page live transfer card
        if ($null -ne $liveTransferQueuePanel) {
            $liveTransferQueuePanel.Children.Clear()
            if ($transferList.Count -gt 1) {
                $maxSub = [Math]::Min(4, $transferList.Count - 1)
                for ($idx = 1; $idx -le $maxSub; $idx++) {
                    $subT = $transferList[$idx]
                    $subName = [System.IO.Path]::GetFileName([string](Get-SafeProperty $subT 'Name' ''))
                    $subSize = Format-LocalByteSize ([int64](Get-SafeProperty $subT 'Size' 0L))
                    $subPct = [Math]::Round([double](Get-SafeProperty $subT 'Percentage' 0.0), 0)
                    $subLabelText = if ($subPct -ge 100) {
                        "  " + [char]0x2022 + " $subName ($subSize) " + [char]0x2014 + " 100% (Awaiting confirmation)"
                    } elseif ($subPct -gt 0) {
                        "  " + [char]0x2022 + " $subName ($subSize) " + [char]0x2014 + " $subPct% transferred"
                    } else {
                        "  " + [char]0x2022 + " $subName ($subSize) " + [char]0x2014 + " Queued for upload"
                    }
                    $subRow = New-Label $subLabelText 11 $script:Palette.TextSecondary $false
                    $subRow.Margin = [System.Windows.Thickness]::new(0, 1, 0, 1)
                    $liveTransferQueuePanel.Children.Add($subRow) | Out-Null
                }
            }
        }

        # Update Analytics page monitor
        if ($null -ne $analyticsTransferCard) {
            $analyticsTransferRoute.Text = switch ($direction) {
                'Upload' { "Source: Local SSD Cache " + [char]0x2192 + " Destination: $destDesc" }
                'VfsCacheHydration' { "Source: $destDesc " + [char]0x2192 + " Destination: Local VFS read cache (background)" }
                'CloudToCloud' { "Source: Cloud " + [char]0x2192 + " Destination: Cloud" }
                default { 'Direction unresolved (read-only VFS activity)' }
            }
            $analyticsTransferFileName.Text = $fileName
            if ($isPendingConfirmation) {
                $analyticsTransferEta.Text = if ($script:CurrentTransferPaused) { "Status: Upload Paused" } else { "Status: Awaiting remote confirmation..." }
                $analyticsTransferDetails.Text = "${statusPrefix}: $bytesFormatted of $sizeFormatted (100% complete) " + [char]0x2022 + " All bytes transmitted " + [char]0x2022 + " Awaiting cloud verification"
            } else {
                $analyticsTransferEta.Text = if ($isHydration) {
                    "Status: Background cache read (not a download job)"
                } elseif (-not $isKnownDirection) {
                    "Status: Direction unresolved"
                } elseif ($script:CurrentTransferPaused) {
                    if ($isUpload) { "Status: Upload Paused" } else { "Status: Transfer Paused" }
                } elseif ($etaSec -gt 0) {
                    "Live Countdown: ~$etaFormatted remaining"
                } elseif ($isUpload -and $activeTransfer.UploadsQueued -gt 0) {
                    "Live Countdown: Starting upload..."
                } else {
                    "Live Countdown: Streaming..."
                }
                $analyticsTransferDetails.Text = "${statusPrefix}: $bytesFormatted of $sizeFormatted ($([Math]::Round($pct, 1))% complete " + [char]0x2022 + " $remainingFormatted left) " + [char]0x2022 + " $speedFormatted$planWarning"
            }
            $pauseVerb = if ($isUpload) { "Upload" } else { "Transfer" }
            $analyticsTransferPauseBtn.Content = if ($isHydration -or -not $isKnownDirection) { "No per-file pause" } elseif ($script:CurrentTransferPaused) { [string][char]0x25B6 + " Resume $pauseVerb" } else { [string][char]0x23F8 + " Pause $pauseVerb" }
            $analyticsTransferPauseBtn.IsEnabled = $isKnownDirection
            $analyticsTransferCancelBtn.IsEnabled = $isUpload

            $analyticsTransferQueueStack.Children.Clear()
            if ($transferList.Count -gt 1) {
                $qHeader = New-Label ("Active Transfers in Queue ($($transferList.Count) items):") 11 $script:Palette.TextPrimary $true
                $qHeader.Margin = [System.Windows.Thickness]::new(0, 4, 0, 4)
                $analyticsTransferQueueStack.Children.Add($qHeader) | Out-Null
                $maxSub = [Math]::Min(6, $transferList.Count - 1)
                for ($idx = 1; $idx -le $maxSub; $idx++) {
                    $subT = $transferList[$idx]
                    $subName = [System.IO.Path]::GetFileName([string](Get-SafeProperty $subT 'Name' ''))
                    $subSize = Format-LocalByteSize ([int64](Get-SafeProperty $subT 'Size' 0L))
                    $subPct = [Math]::Round([double](Get-SafeProperty $subT 'Percentage' 0.0), 0)
                    $subLabelText = if ($subPct -ge 100) {
                        "  " + [char]0x2022 + " $subName ($subSize) " + [char]0x2014 + " 100% (Awaiting confirmation)"
                    } elseif ($subPct -gt 0) {
                        "  " + [char]0x2022 + " $subName ($subSize) " + [char]0x2014 + " $subPct% transferred"
                    } else {
                        "  " + [char]0x2022 + " $subName ($subSize) " + [char]0x2014 + " Queued for upload"
                    }
                    $subRow = New-Label $subLabelText 11 $script:Palette.TextSecondary $false
                    $subRow.Margin = [System.Windows.Thickness]::new(0, 1, 0, 1)
                    $analyticsTransferQueueStack.Children.Add($subRow) | Out-Null
                }
            }
        }
        }

        $notificationsAllowed = ($script:Settings.EnableNotifications -and -not (Test-NotificationsSnoozed $script:Settings))
        $minBytes = if ($script:Settings.MinNotificationFileSizeBytes) { [int64]$script:Settings.MinNotificationFileSizeBytes } else { 5242880L }

        # Smart folder detection & grouping
        $rawName = if ($t -and (Get-SafeProperty $t 'Name' '')) { [string]$t.Name } else { '' }
        $dirPart = if ($rawName) { [System.IO.Path]::GetDirectoryName($rawName) } else { '' }
        $normDir = if ($dirPart) { $dirPart.Replace('/', '\').Trim('\') } else { '' }
        $isFolderItem = (-not [string]::IsNullOrEmpty($normDir) -and $normDir -ne '.' -and $normDir -ne '\')

        $matchingFolderFiles = @()
        if ($isFolderItem) {
            $matchingFolderFiles = @($transferList | Where-Object { $_ -and (Get-SafeProperty $_ 'Name' '') -and (($_.Name.StartsWith("$normDir/")) -or ($_.Name.StartsWith("$normDir\"))) })
        }
        $onlyFull = if ($script:Settings.Contains('NotifyOnlyFullFolder')) { [bool]$script:Settings.NotifyOnlyFullFolder } else { $true }
        $canGroupFolder = $isFolderItem -and $script:Settings.GroupFolderUploads
        if ($canGroupFolder -and $onlyFull) {
            # Only announce as full folder when multiple items are present and all items are in transfer
            if ($matchingFolderFiles.Count -le 1) {
                $canGroupFolder = $false
            }
        }

        if ($canGroupFolder) {
            $folderKey = "${activeDrive}:\$normDir"
            $folderDisplayName = [System.IO.Path]::GetFileName($normDir)
            if (-not $folderDisplayName) { $folderDisplayName = $normDir }

            if (-not $script:ActiveFolderTransfers.ContainsKey($folderKey)) {
                $totalFolderFiles = 0
                $totalFolderBytes = 0L
                try {
                    if (Test-Path -LiteralPath $folderKey) {
                        $fItems = @(Get-ChildItem -LiteralPath $folderKey -Recurse -File -ErrorAction SilentlyContinue)
                        $totalFolderFiles = $fItems.Count
                        $totalFolderBytes = ($fItems | Measure-Object -Property Length -Sum).Sum
                    }
                } catch { }

                if ($totalFolderFiles -le 0 -and $transferList.Count -gt 0) {
                    $totalFolderFiles = [Math]::Max(1, $matchingFolderFiles.Count)
                    $totalFolderBytes = ($matchingFolderFiles | Measure-Object -Property Size -Sum).Sum
                }

                $script:ActiveFolderTransfers[$folderKey] = @{
                    FolderKey = $folderKey
                    FolderName = $folderDisplayName
                    RelativeDir = $normDir
                    Drive = $activeDrive
                    ProviderName = $providerName
                    TotalItems = $totalFolderFiles
                    TotalBytes = $totalFolderBytes
                    NotifiedStart = $false
                    IsUpload = $isUpload
                }
            }

            $folderInfo = $script:ActiveFolderTransfers[$folderKey]
            $script:LastNotifiedPath = $folderKey

            if (-not $folderInfo.NotifiedStart) {
                $folderInfo.NotifiedStart = $true
                if ($isUpload -and $notificationsAllowed -and $script:Settings.NotifyOnUploadStart) {
                    if ($folderInfo.TotalBytes -ge $minBytes -or $folderInfo.TotalItems -gt 1) {
                        $sizeStr = if ($folderInfo.TotalBytes -gt 0) { Format-LocalByteSize $folderInfo.TotalBytes } else { "" }
                        $itemsStr = if ($folderInfo.TotalItems -gt 0) { " (" + [string][char]0x2022 + " $($folderInfo.TotalItems) items)" } else { "" }
                        try {
                            $notifyIcon.ShowBalloonTip(4000, "NS Cloud Drive - Uploading Folder", "Folder `"$folderDisplayName`" ($sizeStr$itemsStr) staged on drive ${activeDrive}:. Uploading to $providerName in background.", [System.Windows.Forms.ToolTipIcon]::None)
                        } catch { }
                    }
                }
            }
        } else {
            $script:LastNotifiedPath = "${activeDrive}:\$rawName"
            if ($fileName -and $fileName -ne $script:LastNotifiedTransferFile) {
                $script:LastNotifiedTransferFile = $fileName
                if ($isUpload -and $notificationsAllowed -and $script:Settings.NotifyOnUploadStart) {
                    if ($fileSize -ge $minBytes -and $fileName -ne 'Synchronizing staged files...' -and $fileName -notmatch '(?i)\.(tmp|lock|part|rclone)$' -and -not $fileName.StartsWith('.')) {
                        try {
                            $notifyIcon.ShowBalloonTip(4000, "NS Cloud Drive - Uploading in Background", "File `"$fileName`" ($sizeFormatted) staged on drive ${activeDrive}:. Now uploading to $providerName in background.", [System.Windows.Forms.ToolTipIcon]::None)
                        } catch { }
                    }
                }
            }
        }

        # Only an upload may claim a completed, remotely verified transfer. A read-through
        # VFS hydration is a cache read with no durable job, so it must never surface a
        # completion notification or a "verified on cloud" card.
        if ($isUpload) {
            $script:LastActiveTransferInfo = [pscustomobject]@{
                FileName = $fileName
                FileSize = $fileSize
                ProviderName = $providerName
                Drive = $activeDrive
                IsFolderItem = ($isFolderItem -and $script:Settings.GroupFolderUploads)
                IsUpload = $true
                Direction = $direction
                CompletedAt = [DateTime]::UtcNow
            }
        }
    } else {
        $notificationsAllowed = ($script:Settings.EnableNotifications -and -not (Test-NotificationsSnoozed $script:Settings))
        $minBytes = if ($script:Settings.MinNotificationFileSizeBytes) { [int64]$script:Settings.MinNotificationFileSizeBytes } else { 5242880L }

        # Notify folder-level completion if any folder transfers concluded
        if ($script:ActiveFolderTransfers.Count -gt 0) {
            foreach ($fk in @($script:ActiveFolderTransfers.Keys)) {
                $fInfo = $script:ActiveFolderTransfers[$fk]
                $folderWasUpload = if ($fInfo.ContainsKey('IsUpload')) { [bool]$fInfo.IsUpload } else { $true }
                if ($folderWasUpload -and $notificationsAllowed -and $script:Settings.NotifyOnUploadComplete) {
                    if ($fInfo.TotalBytes -ge $minBytes -or $fInfo.TotalItems -gt 1) {
                        try {
                            $rc = Format-ReliefNotification -Kind 'folder_complete' -Name ([string]$fInfo.FolderName) -Provider ([string]$fInfo.ProviderName) -FileCount ([int]$fInfo.TotalItems) -Bytes ([int64]$fInfo.TotalBytes)
                            $notifyIcon.ShowBalloonTip(4500, [string]$rc.Title, [string]$rc.Body, [System.Windows.Forms.ToolTipIcon]::None)
                        } catch { }
                    }
                }
            }
            $script:ActiveFolderTransfers.Clear()
        }

        # If a single file just finished, send balloon notification if eligible
        if ($script:LastActiveTransferInfo) {
            $prev = $script:LastActiveTransferInfo
            $script:LastActiveTransferInfo = $null

            $wasUpload = [bool](Get-SafeProperty $prev 'IsUpload' $false)
            if ($wasUpload -and $notificationsAllowed -and $script:Settings.NotifyOnUploadComplete -and -not $prev.IsFolderItem) {
                if ($prev.FileSize -ge $minBytes -and $prev.FileName -ne 'Synchronizing staged files...' -and $prev.FileName -notmatch '(?i)\.(tmp|lock|part|rclone)$' -and -not $prev.FileName.StartsWith('.')) {
                    $dedupKey = "$($prev.Drive):$($prev.FileName):$($prev.FileSize)"
                    if (Test-AndSetNotifiedEventKey "$dedupKey:Completed") {
                        Add-TransferNotificationEvent -JobId '' -BatchId '' -BatchName '' -FileName $prev.FileName -DriveLetter $prev.Drive -ProviderName $prev.ProviderName -FileSizeBytes $prev.FileSize -BytesTransferred $prev.FileSize -Status 'Completed and remotely confirmed' -Error '' -VerificationType 'Remote confirmation verified'
                        try {
                            $rc = Format-ReliefNotification -Kind 'file_complete' -Name ([string]$prev.FileName) -Provider ([string]$prev.ProviderName) -Bytes ([int64]$prev.FileSize)
                            $notifyIcon.ShowBalloonTip(4500, [string]$rc.Title, [string]$rc.Body, [System.Windows.Forms.ToolTipIcon]::None)
                        } catch { }
                    }
                }
            }

            if (-not $stateUnavailable -and $pendingCount -eq 0 -and [int]$pendingSummary.FailedCount -eq 0 -and [int]$pendingSummary.NeedsReviewCount -eq 0) {
                $script:LastCompletedTransferTime = [DateTime]::UtcNow
                if (-not ($script:AppRunningLive -and $window -and -not $window.IsVisible)) {
                    $liveTransferFileName.Text = [string][char]0x2713 + " Completed: $($prev.FileName)"
                    $liveTransferDriveBadgeText.Text = "$($prev.Drive): " + [char]0x2022 + " $($prev.ProviderName)"
                    $liveTransferProgressBar.Value = 100.0
                    $liveTransferProgressBar.IsIndeterminate = $false
                    $liveTransferDetails.Text = if ($wasUpload) {
                        "Verified & safely stored on $($prev.ProviderName). All bytes confirmed remotely."
                    } else {
                        "Streaming cached locally from $($prev.ProviderName). File ready for immediate playback."
                    }
                    $liveTransferEta.Text = "Finished"
                    $liveTransferNote.Text = ""
                    $liveTransferNote.Visibility = [System.Windows.Visibility]::Collapsed
                }
            } else {
                $script:LastCompletedTransferTime = [DateTime]::MinValue
            }
        }

        if ($script:AppRunningLive -and $window -and -not $window.IsVisible) {
            return
        }

        if ($stateUnavailable -or $pendingCount -gt 0 -or [int]$pendingSummary.FailedCount -gt 0 -or [int]$pendingSummary.NeedsReviewCount -gt 0) {
            $statusPending = if ($stateUnavailable) {
                if ($script:TransferQueueStateUnavailable -or $queueScanUnavailable) {
                    'Durable transfer state is unreadable; pending count is unknown and queue scheduling is paused.'
                } else {
                    'Staged-file state could not be scanned; total pending count is unknown while recoverable data is checked.'
                }
            } elseif ($pendingCount -eq 0 -and $untrackedStagedCount -gt 0) {
                "Found $untrackedStagedCount untracked cache file(s). Re-drop the original selection to resume; no upload was started."
            } elseif ($pendingCount -eq 0) {
                'Transfers need attention before completion can be confirmed.'
            } else {
                "$pendingCount files remain in transfer processing"
            }
            if ([int]$pendingSummary.FailedCount -gt 0) {
                $statusPending += " ($($pendingSummary.FailedCount) need attention)"
            }
            if ($untrackedStagedCount -gt 0 -and $pendingCount -gt 0) {
                $statusPending += " ($untrackedStagedCount untracked cache item(s) held for review)"
            }
            $otherReviewCount = [Math]::Max(0, [int]$pendingSummary.NeedsReviewCount - $untrackedStagedCount)
            if ($otherReviewCount -gt 0) {
                $statusPending += " ($otherReviewCount staged item(s) need review)"
            }

            $providerName = 'Cloud Storage'
            $firstPf = if ($pendingVfsFiles.Count -gt 0) { $pendingVfsFiles[0] } else { $null }
            $firstPq = if ($pendingQueueItems.Count -gt 0) { $pendingQueueItems[0] } else { $null }
            $matchedPendingAcc = Resolve-PendingTransferAccount -PendingFile $firstPf -PendingQueueItem $firstPq -Accounts $accounts
            if ($matchedPendingAcc) {
                $activeAccount = $matchedPendingAcc
                $activeDrive = [string]$matchedPendingAcc.DriveLetter
                $providerName = [string]$matchedPendingAcc.DisplayName
                $script:CurrentActiveTransferDrive = $activeDrive
            } elseif ($activeAccount) {
                $activeDrive = [string]$activeAccount.DriveLetter
                $providerName = [string]$activeAccount.DisplayName
            }

            $badgeDrive = if ($activeDrive) {
                $activeDrive
            } elseif ($script:CurrentActiveTransferDrive) {
                [string]$script:CurrentActiveTransferDrive
            } else {
                ''
            }

            if ($providerName -eq 'Cloud Storage' -and $badgeDrive) {
                $accByDrive = $accounts | Where-Object { [string](Get-SafeProperty $_ 'DriveLetter' '') -eq $badgeDrive } | Select-Object -First 1
                if ($accByDrive) {
                    $providerName = [string]$accByDrive.DisplayName
                    $activeAccount = $accByDrive
                }
            }

            $cachePath = if ($script:CacheDirectory) { $script:CacheDirectory } else { 'D:\CloudCache' }
            $sourceDesc = "Local SSD Cache ($cachePath)"
            $destDesc = if ($badgeDrive -and $providerName -ne 'Cloud Storage') {
                "$providerName (${badgeDrive}:)"
            } elseif ($badgeDrive) {
                "Cloud Storage (${badgeDrive}:)"
            } else {
                $providerName
            }

            $routeText = "From: $sourceDesc " + [char]0x2192 + " To: $destDesc"
            $analyticsRouteText = "Source: $sourceDesc " + [char]0x2192 + " Destination: $destDesc"

            if ($null -ne $analyticsTransferCard) {
                $analyticsTransferRoute.Text = $analyticsRouteText
                $analyticsTransferFileName.Text = $statusPending
                $analyticsTransferProgressBar.Value = 0.0
                $analyticsTransferProgressBar.IsIndeterminate = ($pendingCount -gt 0 -or $stateUnavailable)
                $analyticsTransferDetails.Text = $statusPending
                $analyticsTransferEta.Text = if ($pendingCount -gt 0 -or $stateUnavailable) { 'Syncing...' } else { 'No transfer started; re-drop the selected source files to create durable jobs.' }
                $analyticsTransferPauseBtn.IsEnabled = $false
                $analyticsTransferCancelBtn.IsEnabled = $false
                $analyticsTransferQueueStack.Children.Clear()
            }

            $liveTransferFileName.Text = $statusPending
            $liveTransferRoute.Text = $routeText
            $liveTransferProgressBar.Value = 0.0
            $liveTransferProgressBar.IsIndeterminate = ($pendingCount -gt 0 -or $stateUnavailable)
            $liveTransferDetails.Text = $statusPending
            $liveTransferEta.Text = if ($pendingCount -gt 0 -or $stateUnavailable) { 'Syncing...' } else { 'No transfer started; re-drop the selected source files to create durable jobs.' }
            $liveTransferNote.Text = ""
            $liveTransferNote.Visibility = [System.Windows.Visibility]::Collapsed
            # Coordinate the pause/resume button with actual state in the pending-but-idle
            # branch. Without this, the button retains a stale "Resume" label from a prior
            # active-transfer cycle while the card says "Syncing...", which misleads the user
            # into clicking Resume on work that is queued but not actually paused.
            $ltPauseBtn.Content = if ($script:CurrentTransferDirection -in @('VfsCacheHydration', 'Unknown')) {
                "No per-file pause"
            } elseif ($script:CurrentTransferPaused) {
                [string][char]0x25B6 + " Resume"
            } else {
                [string][char]0x23F8 + " Pause"
            }
            $ltPauseBtn.IsEnabled = -not ($script:CurrentTransferDirection -in @('VfsCacheHydration', 'Unknown'))
            $ltCancelBtn.IsEnabled = $false
            $script:LastCompletedTransferTime = [DateTime]::MinValue

            if ($badgeDrive -and $providerName -ne 'Cloud Storage') {
                $liveTransferDriveBadgeText.Text = "${badgeDrive}: " + [char]0x2022 + " $providerName"
            } elseif ($badgeDrive) {
                $liveTransferDriveBadgeText.Text = "${badgeDrive}: " + [char]0x2022 + " Cloud Storage"
            } else {
                $liveTransferDriveBadgeText.Text = "Cloud Drive"
            }

            if ($liveTransferCard.Visibility -ne [System.Windows.Visibility]::Visible) {
                $liveTransferCard.Visibility = [System.Windows.Visibility]::Visible
            }

            if ($null -ne $liveTransferQueuePanel) {
                $liveTransferQueuePanel.Children.Clear()
                $allPendingRows = [System.Collections.Generic.List[PSObject]]::new()
                foreach ($pf in $pendingVfsFiles) {
                    if ($pf.PSObject.Properties['Name'] -and $pf.Name) {
                        $pfState = if ($pf.PSObject.Properties['State'] -and $pf.State -like 'Needs review*') { [string]$pf.State } else { 'Staged on SSD cache' }
                        $allPendingRows.Add([pscustomobject]@{ Name = [string]$pf.Name; State = $pfState })
                    }
                }
                foreach ($pq in $pendingQueueItems) {
                    if ($pq.ContainsKey('FileName') -and $pq['FileName']) {
                        $pqState = if ($pq.ContainsKey('Status')) { [string]$pq['Status'] } else { 'Queued' }
                        $allPendingRows.Add([pscustomobject]@{ Name = [string]$pq['FileName']; State = $pqState })
                    }
                }
                $maxSub = [Math]::Min(3, $allPendingRows.Count)
                for ($idx = 0; $idx -lt $maxSub; $idx++) {
                    $subName = $allPendingRows[$idx].Name
                    $subState = $allPendingRows[$idx].State
                    $subRow = New-Label ("  " + [char]0x2022 + " $subName " + [char]0x2014 + " $subState") 11 $script:Palette.TextSecondary $false
                    $subRow.Margin = [System.Windows.Thickness]::new(0, 1, 0, 1)
                    $liveTransferQueuePanel.Children.Add($subRow) | Out-Null
                }
            }
            Invoke-MemoryTrim
        } else {
            if ($null -ne $analyticsTransferCard) {
                $analyticsTransferRoute.Text = "Source: Local SSD Cache " + [char]0x2192 + " Destination: Cloud Storage"
                $analyticsTransferFileName.Text = "All files synchronized and confirmed on cloud storage."
                $analyticsTransferProgressBar.Value = 100.0
                $analyticsTransferProgressBar.IsIndeterminate = $false
                $analyticsTransferDetails.Text = "SSD Cache and Cloud remotes are 100% in sync " + [char]0x2022 + " Network idle (0 B/s)."
                $analyticsTransferEta.Text = "Status: Idle"
                $analyticsTransferPauseBtn.IsEnabled = $false
                $analyticsTransferCancelBtn.IsEnabled = $false
                $analyticsTransferQueueStack.Children.Clear()
            }

            if ($null -ne $liveTransferQueuePanel) {
                $liveTransferQueuePanel.Children.Clear()
            }

            if ($script:LastCompletedTransferTime -ne [DateTime]::MinValue) {
                if (([DateTime]::UtcNow - $script:LastCompletedTransferTime).TotalSeconds -ge 6.0) {
                    $script:LastCompletedTransferTime = [DateTime]::MinValue
                    $liveTransferCard.Visibility = [System.Windows.Visibility]::Collapsed
                }
            } else {
                if ($liveTransferCard.Visibility -ne [System.Windows.Visibility]::Collapsed) {
                    $liveTransferCard.Visibility = [System.Windows.Visibility]::Collapsed
                }
            }
        }
    }
}

# BACKGROUND REFRESH AND MEMORY TRIM TIMER
# ==============================================================================
$script:BackgroundTickCount = 0
$script:LastTransferQueueProcess = [DateTime]::MinValue
$timer = [System.Windows.Threading.DispatcherTimer]::new()
$timer.Interval = [TimeSpan]::FromSeconds(1)
$script:LastCompanionCardDiskCheck = [DateTime]::MinValue
$script:LastCompanionControlPoll = [DateTime]::MinValue

function Invoke-CompanionControlQueue {
    try {
        $allowCtrl = if ($script:Settings.Contains('CompanionAllowDriveControl')) { [bool]$script:Settings.CompanionAllowDriveControl } else { $true }
        if (-not $allowCtrl) { return }
        if (-not (Get-CompanionServerInfo).Running) { return }
        $res = Invoke-CompanionAdminRequest -Method 'GET' -Path '/api/v1/admin/control-queue'
        $cmds = @(if ($res -and $res.PSObject.Properties['commands'] -and $null -ne $res.commands) { $res.commands })
        if ($cmds.Count -eq 0) { return }
        foreach ($cmd in $cmds) {
            $driveId = [string](Get-SafeProperty $cmd 'driveId' '')
            $action = ([string](Get-SafeProperty $cmd 'action' '')).ToLowerInvariant()
            if ([string]::IsNullOrWhiteSpace($driveId)) { continue }
            $acct = @(Get-CloudAccounts | Where-Object { [string](Get-SafeProperty $_ 'Id' '') -eq $driveId }) | Select-Object -First 1
            if (-not $acct) { continue }
            $dl = ([string](Get-SafeProperty $acct 'DriveLetter' '')).Trim().TrimEnd('\').TrimEnd(':')
            switch ($action) {
                'disconnect' {
                    if ($dl.Length -eq 1 -and (Get-Command Disconnect-VirtualDrive -ErrorAction SilentlyContinue)) {
                        try { $null = Disconnect-VirtualDrive -DriveLetter $dl } catch { }
                    }
                }
                'connect' {
                    if (Get-Command Invoke-AutoReconnectWatchdog -ErrorAction SilentlyContinue) {
                        try { Invoke-AutoReconnectWatchdog -AccountId $driveId } catch { }
                    }
                }
                'pause' {
                    if ($dl.Length -eq 1 -and (Get-Command Set-VirtualDriveBandwidthLimit -ErrorAction SilentlyContinue)) {
                        try { $null = Set-VirtualDriveBandwidthLimit -DriveLetter $dl -Rate '1B' } catch { }
                    }
                }
                'resume' {
                    if ($dl.Length -eq 1 -and (Get-Command Set-VirtualDriveBandwidthLimit -ErrorAction SilentlyContinue)) {
                        try { $null = Set-VirtualDriveBandwidthLimit -DriveLetter $dl -Rate 'off' } catch { }
                    }
                }
            }
        }
        $null = Export-CompanionAccountsMetadata
        Update-AllUIState
    } catch { }
}

$timer.Add_Tick({
    if ($script:RestoreEvent) {
        try {
            if ($script:RestoreEvent.WaitOne(0)) {
                Show-AndRestoreMainWindow
            }
        } catch { }
    }

    Complete-AvailableStartupWorkers
    Write-StartupAutoMountProgressLog
    [void](Complete-CacheStatisticsWorker)
    [void](Complete-AnalyticsPendingUploadWorker)
    if ($script:OptionsCacheCleanupWorker -and
        (Test-NSBackgroundOperationCompleted $script:OptionsCacheCleanupWorker)) {
        $cleanupWorker = $script:OptionsCacheCleanupWorker
        $script:OptionsCacheCleanupWorker = $null
        if ($script:OptionsCacheCleanupButton) { $script:OptionsCacheCleanupButton.IsEnabled = $true }
        $script:OptionsCacheCleanupButton = $null
        try {
            $cleanupResult = Complete-CacheUiOperation -Worker $cleanupWorker
            if ([bool](Get-SafeProperty $cleanupResult 'Success' $false)) {
                $cleanupSummary = Format-CacheCleanupSummary -Result $cleanupResult
                $script:OptionsCacheCleanupSummary = $cleanupSummary
                Update-CacheUsageDisplay -Refresh
                $cacheUsageLabel.Text = $cleanupSummary
            } else {
                $script:OptionsCacheCleanupSummary = ''
                $cacheUsageLabel.Text = 'Cache cleanup could not finish safely; refresh cache status to retry.'
            }
        } catch {
            $cacheUsageLabel.Text = 'Cache cleanup could not finish safely; refresh cache status to retry.'
        }
    }

    $hasPendingJobs = $false
    try {
        if ($script:CloudTransferQueue -and $script:CloudTransferQueue.Count -gt 0) {
            $hasPendingJobs = $true
        }
    } catch { }

    $isVisible = ($window.IsVisible -and $window.WindowState -ne [System.Windows.WindowState]::Minimized)
    $transfersActive = ($hasPendingJobs -or $null -ne $script:LastActiveTransferInfo -or $script:HasPendingTransferSync)

    if (-not $isVisible) {
        if ($script:StartupAutoMountPending -or $null -ne $script:StartupAutoMountWorker) {
            $timer.Interval = [TimeSpan]::FromSeconds(1)
        } elseif ($transfersActive) {
            $timer.Interval = [TimeSpan]::FromMilliseconds(1500)
        } else {
            $timer.Interval = [TimeSpan]::FromSeconds(30)
        }

        if (Get-Command Invoke-AdaptiveBandwidthCheck -ErrorAction SilentlyContinue) {
            try { Invoke-AdaptiveBandwidthCheck | Out-Null } catch { }
        }
    } else {
        $timer.Interval = [TimeSpan]::FromSeconds(1)
    }

    if ($hasPendingJobs -and (Get-Command Request-CloudTransferQueueProcessing -ErrorAction SilentlyContinue)) {
        if (([DateTime]::UtcNow - $script:LastTransferQueueProcess).TotalSeconds -ge 3.0) {
            $script:LastTransferQueueProcess = [DateTime]::UtcNow
            try { Request-CloudTransferQueueProcessing | Out-Null } catch { }
        }
    }

    Update-LiveTransferActivity

    if ($script:StartupAutoMountPending -and
        -not $script:StartupAutoMountWorker -and
        $script:StartupAutoMountTimer -and
        $script:StartupAutoMountProgress.Stage -eq 'Waiting for startup dispatcher' -and
        $script:StartupAutoMountProgress.StartedAt -and
        ([DateTime]::UtcNow - [DateTime]$script:StartupAutoMountProgress.StartedAt).TotalSeconds -ge 15) {
        $script:StartupAutoMountTimer.Stop()
        $script:StartupAutoMountTimer = $null
        $script:StartupAutoMountPending = $false
        try {
            $script:StartupAutoMountError = $null
            Invoke-StartupAutoMount
        } catch {
            $script:StartupAutoMountError = Format-SanitizedDiagnosticMessage $_.Exception.Message
            $script:LastProviderStatusCheck = [DateTime]::MinValue
        } finally {
            if ($window.IsVisible) { Update-AllUIState }
        }
    }

    if ($script:DaemonControlledMode -and $script:AppRunningLive -and -not $window.IsVisible) {
        $batchBusy = Test-HasActiveTransferBatchJobs
        if ($script:PendingAutoExitAfterBatch -and -not $batchBusy) {
            Invoke-DaemonControlledUiExit
            return
        }
        if ($Minimized -and $script:StartupSequenceStarted -and -not $script:StartupAutoMountPending -and $null -eq $script:StartupAutoMountWorker -and -not $batchBusy) {
            Invoke-DaemonControlledUiExit
            return
        }
    }

    if ($window.IsVisible -and -not $script:ActiveModalOpen) {
        $refreshInterval = if ($script:StartupAutoMountPending -or $script:StartupAutoMountWorker) { 1 } else { 4 }
        if (([DateTime]::UtcNow - $script:LastFullUpdate).TotalSeconds -ge $refreshInterval) {
            Update-AllUIState
            $script:LastFullUpdate = [DateTime]::UtcNow
        }
        # Low-RAM/SSD guard: check paired-devices.json on disk at most every 30s when idle
        if (([DateTime]::UtcNow - $script:LastCompanionCardDiskCheck).TotalSeconds -ge 30) {
            $script:LastCompanionCardDiskCheck = [DateTime]::UtcNow
            if (Get-Command Update-MobileCompanionCard -ErrorAction SilentlyContinue) { Update-MobileCompanionCard }
        }
    } elseif (-not $window.IsVisible) {
        $hiddenInterval = if ($script:StartupAutoMountPending -or $script:StartupAutoMountWorker) { 1 } else { 30 }
        if (([DateTime]::UtcNow - $script:LastFullUpdate).TotalSeconds -ge $hiddenInterval) {
            $script:LastFullUpdate = [DateTime]::UtcNow
            if (-not $transfersActive) {
                Invoke-MemoryTrim
            }
        }
    }

    # Poll mobile drive-control queue (Connect/Disconnect/Pause/Resume) every 4s only when Companion is running
    if (([DateTime]::UtcNow - $script:LastCompanionControlPoll).TotalSeconds -ge 4) {
        $script:LastCompanionControlPoll = [DateTime]::UtcNow
        Invoke-CompanionControlQueue
    }

    # Auto-reconnect watchdog - runs only when not connecting and AutoMountDrives is enabled.
    # Runs at most every 30 seconds to avoid hammering the system with drive-stat calls.
    # Reconnect attempts use per-account exponential backoff (see Invoke-AutoReconnectWatchdog).
    if (-not $script:IsConnecting -and $script:Settings.AutoMountDrives) {
        if (([DateTime]::UtcNow - $script:LastWatchdogRun).TotalSeconds -ge 30) {
            $script:LastWatchdogRun = [DateTime]::UtcNow
            Invoke-AutoReconnectWatchdog
        }
    }

    # Periodic safe cache inactivity eviction. The recursive cache scan and mount
    # ownership checks can touch thousands of entries, so keep them off the UI thread.
    if (([DateTime]::UtcNow - $script:LastInactivityCacheCheck).TotalSeconds -ge 60) {
        $script:LastInactivityCacheCheck = [DateTime]::UtcNow
        [void](Start-InactivityCacheEvictionWorker)
    }
})
$timer.Start()

# Auto-start Companion Server in background when user opted in & has paired mobile device(s)
try {
    $keepCompanion = $script:Settings.Contains('CompanionEnabled') -and [bool]$script:Settings.CompanionEnabled
    $existingPaired = @(Get-CompanionPairedDevices)
    if ($keepCompanion -and $existingPaired.Count -gt 0 -and -not (Get-CompanionServerInfo).Running) {
        $autoAccJson = Export-CompanionAccountsMetadata
        $autoPort = if ($script:Settings.Contains('CompanionPort') -and [int]$script:Settings.CompanionPort -gt 0) { [int]$script:Settings.CompanionPort } else { 0 }
        $autoName = if ($script:Settings.Contains('CompanionPcName') -and -not [string]::IsNullOrWhiteSpace([string]$script:Settings.CompanionPcName)) { [string]$script:Settings.CompanionPcName } else { [string]$env:COMPUTERNAME }
        $autoFull = $script:Settings.Contains('CompanionFullAccess') -and [bool]$script:Settings.CompanionFullAccess
        $autoAllowCtrl = if ($script:Settings.Contains('CompanionAllowDriveControl')) { [bool]$script:Settings.CompanionAllowDriveControl } else { $true }
        $autoSrv = $null
        try {
            $autoSrv = Start-CompanionServer -Port $autoPort -PcName $autoName -AllowedFolders @($script:Settings.CompanionAllowedFolders) -TunnelUrl ([string]$script:Settings.CompanionTunnelUrl) -FullAccess:$autoFull -AllowDriveControl:$autoAllowCtrl -AccountsJsonPath $autoAccJson
        } catch {
            if ($autoPort -gt 0) {
                $autoSrv = Start-CompanionServer -Port 0 -PcName $autoName -AllowedFolders @($script:Settings.CompanionAllowedFolders) -TunnelUrl ([string]$script:Settings.CompanionTunnelUrl) -FullAccess:$autoFull -AllowDriveControl:$autoAllowCtrl -AccountsJsonPath $autoAccJson
            } else {
                throw
            }
        }
        if ($autoSrv -and [int]$autoSrv.Port -gt 0 -and [int]$autoSrv.Port -ne $autoPort) {
            $script:Settings['CompanionPort'] = [int]$autoSrv.Port
            try { Set-NSCloudDriveUiSettings $script:Settings $script:UiSettingsPreviousValues } catch { }
        }
        Update-MobileCompanionCard
    }
} catch {
    try {
        $autoErr = if ($_.Exception) { Format-SanitizedDiagnosticMessage $_.Exception.Message } else { 'Unknown companion auto-start error' }
        $autoLogDir = Join-Path $env:LOCALAPPDATA 'NSCloudDrive\logs'
        if (Test-Path -LiteralPath $autoLogDir) {
            $autoLine = ([ordered]@{
                timestampUtc = [DateTime]::UtcNow.ToString('o')
                event = 'companion_autostart_error'
                message = $autoErr
            } | ConvertTo-Json -Compress)
            Add-Content -LiteralPath (Join-Path $autoLogDir 'startup-restore.jsonl') -Value $autoLine -Encoding UTF8 -ErrorAction SilentlyContinue
        }
    } catch { }
}

if ($MyInvocation.InvocationName -ne '.') {
    Invoke-MemoryTrim
}

if ($Minimized) {
    $window.Visibility = [System.Windows.Visibility]::Hidden
}

if ($MyInvocation.InvocationName -ne '.') {
    $app = [System.Windows.Application]::new()
    $app.Add_DispatcherUnhandledException({
        param($sender, $e)
        $msg = if ($e.Exception) { Format-SanitizedDiagnosticMessage $e.Exception.Message } else { 'Unknown dispatcher error' }
        try {
            Add-Content -LiteralPath (Join-Path $env:LOCALAPPDATA 'NSCloudDrive\logs\startup-restore.jsonl') -Value ("{\""timestampUtc\"":\""" + [DateTime]::UtcNow.ToString('o') + "\"",\""event\"":\""debug_dispatcher_exception\"",\""message\"":\""" + ($msg -replace '\""', "'") + "\""}") -Encoding UTF8 -ErrorAction SilentlyContinue
        } catch { }
        [System.Diagnostics.Debug]::WriteLine("NSCloudDrive Dispatcher Exception: $msg")
        $e.Handled = $true
    })
    $app.MainWindow = $window
    $app.ShutdownMode = [System.Windows.ShutdownMode]::OnExplicitShutdown
    if ($script:RestoreEvent -and ([System.Management.Automation.PSTypeName]'NSCloudDrive.WindowRestoreHelper').Type) {
        $restoreAction = [Action]{
            try {
                Show-AndRestoreMainWindow
            } catch { }
        }
        $syncContext = if ([System.Threading.SynchronizationContext]::Current) {
            [System.Threading.SynchronizationContext]::Current
        } else {
            $sc = [System.Windows.Threading.DispatcherSynchronizationContext]::new([System.Windows.Threading.Dispatcher]::CurrentDispatcher)
            [System.Threading.SynchronizationContext]::SetSynchronizationContext($sc)
            $sc
        }
        [NSCloudDrive.WindowRestoreHelper]::StartListening($script:RestoreEvent, $syncContext, $restoreAction)
    }
    if ($Minimized) {
        $window.Hide()
        Start-ApplicationStartupSequence
        if (-not $script:DaemonControlledMode) {
            try {
                $notifyIcon.ShowBalloonTip(3000, 'NS Cloud Drive', 'NS Cloud Drive started in the background. Cloud drives are connecting.', [System.Windows.Forms.ToolTipIcon]::Info)
            } catch { }
        }
        $app.Run()
    } else {
        $window.Show()
        try {
            Add-Content -LiteralPath (Join-Path $env:LOCALAPPDATA 'NSCloudDrive\logs\startup-restore.jsonl') -Value ("{\""timestampUtc\"":\""" + [DateTime]::UtcNow.ToString('o') + "\"",\""event\"":\""debug_window_shown\""}") -Encoding UTF8 -ErrorAction SilentlyContinue
        } catch { }
        $window.WindowState = [System.Windows.WindowState]::Normal
        $window.Topmost = $true
        $window.Topmost = $false
        $window.Activate() | Out-Null
        $window.Focus() | Out-Null
        try {
            $wshell = New-Object -ComObject WScript.Shell
            $wshell.AppActivate('NS Cloud Drive') | Out-Null
        } catch { }
        [void]$app.Run($window)
    }
}
