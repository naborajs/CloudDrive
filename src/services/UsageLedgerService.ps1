Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Low-write local usage ledger for Weekly Greeting Cards, Analytics bandwidth history,
# and local-only Leaderboard preview. Zero SSD thrashing, zero filenames/paths/emails,
# zero server calls. 100% 7-bit ASCII.

$script:UsageLedgerFlushIntervalSec = 300
$script:UsageLedgerMaxDailyBuckets = 90
$script:UsageLedgerState = $null
$script:UsageLedgerDirty = $false
$script:UsageLedgerLastFlushUtc = [DateTime]::MinValue
$script:UsageLedgerLoadedPath = ''

function Format-UsageBytes {
    param([int64]$Bytes)
    if ($Bytes -le 0) { return '0 B' }
    $units = @('B', 'KB', 'MB', 'GB', 'TB')
    $val = [double]$Bytes
    $idx = 0
    while ($val -ge 1024 -and $idx -lt ($units.Count - 1)) {
        $val = $val / 1024.0
        $idx++
    }
    if ($idx -eq 0) { return ("{0} B" -f [int64]$val) }
    return ("{0:N1} {1}" -f $val, $units[$idx])
}

function Get-UsageLedgerPath {
    [CmdletBinding()]
    param([string]$StateDirectoryOverride = '')

    if (-not [string]::IsNullOrWhiteSpace($StateDirectoryOverride)) {
        return (Join-Path $StateDirectoryOverride 'usage-ledger.json')
    }

    $linuxVar = Get-Variable -Name 'IsLinux' -ValueOnly -ErrorAction SilentlyContinue
    $onLinux = if ($null -ne $linuxVar) { [bool]$linuxVar } elseif ([System.Environment]::OSVersion.Platform -eq [System.PlatformID]::Unix) { $true } else { $false }

    if ($onLinux) {
        $homeDir = if ($env:HOME) { $env:HOME } else { [System.Environment]::GetFolderPath([System.Environment+SpecialFolder]::UserProfile) }
        $dataHome = if ($env:XDG_DATA_HOME) { $env:XDG_DATA_HOME } else { Join-Path $homeDir '.local/share' }
        return (Join-Path (Join-Path $dataHome 'nsclouddrive') 'usage-ledger.json')
    }

    $localApp = if ($env:LOCALAPPDATA) { $env:LOCALAPPDATA } else { [System.Environment]::GetFolderPath([System.Environment+SpecialFolder]::LocalApplicationData) }
    return (Join-Path (Join-Path (Join-Path $localApp 'NSCloudDrive') 'state') 'usage-ledger.json')
}

function Get-SafeLeaderboardAlias {
    [CmdletBinding()]
    param(
        [string]$RequestedName = '',
        [string]$FallbackSeed = ''
    )

    if (-not [string]::IsNullOrWhiteSpace($RequestedName)) {
        $cleaned = ($RequestedName -replace '[\x00-\x1F\x7F<>\"''`]', '').Trim()
        # Block email-like strings so users never accidentally publish personal emails.
        if (-not [string]::IsNullOrWhiteSpace($cleaned) -and $cleaned -notmatch '@' -and $cleaned -notmatch '(?i)^[a-z0-9._%+-]+\.(com|net|org|io|me|dev)$') {
            if ($cleaned.Length -gt 24) { $cleaned = $cleaned.Substring(0, 24).Trim() }
            if ($cleaned.Length -ge 2) { return $cleaned }
        }
    }

    $adjectives = @('Swift', 'Calm', 'Bright', 'Clever', 'Quiet', 'Steady', 'Crisp', 'Brave')
    $nouns = @('Otter', 'Cloud', 'Harbor', 'Stream', 'Drift', 'Relay', 'Signal', 'Spark')
    $seedText = if ([string]::IsNullOrWhiteSpace($FallbackSeed)) { [System.Environment]::MachineName } else { $FallbackSeed }
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $hashBytes = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes([string]$seedText))
        $aIdx = [int]$hashBytes[0] % $adjectives.Count
        $nIdx = [int]$hashBytes[1] % $nouns.Count
        $num = (([int]$hashBytes[2] * 256) + [int]$hashBytes[3]) % 9000 + 1000
        return "$($adjectives[$aIdx]) $($nouns[$nIdx]) #$num"
    } finally {
        $sha.Dispose()
    }
}

function Get-IsoWeekKey {
    [CmdletBinding()]
    param([DateTime]$UtcDate = [DateTime]::UtcNow)

    $cal = [System.Globalization.CultureInfo]::InvariantCulture.Calendar
    $day = $cal.GetDayOfWeek($UtcDate)
    if ($day -ge [System.DayOfWeek]::Monday -and $day -le [System.DayOfWeek]::Wednesday) {
        $UtcDate = $UtcDate.AddDays(3)
    }
    $week = $cal.GetWeekOfYear($UtcDate, [System.Globalization.CalendarWeekRule]::FirstFourDayWeek, [System.DayOfWeek]::Monday)
    return ('{0}-W{1:00}' -f $UtcDate.Year, $week)
}

function New-EmptyUsageLedger {
    return [ordered]@{
        SchemaVersion = 1
        UploadedBytes = [int64]0
        DownloadedBytes = [int64]0
        VerifiedBackedUpBytes = [int64]0
        MountedCapacityBytes = [int64]0
        DuplicatesSavedBytes = [int64]0
        CacheReclaimedBytes = [int64]0
        LastGreetingWeekKey = ''
        UpdatedUtc = ''
        DailyBuckets = [ordered]@{}
    }
}

function Initialize-UsageLedger {
    [CmdletBinding()]
    param(
        [string]$StateDirectoryOverride = '',
        [switch]$ForceReload
    )

    $path = Get-UsageLedgerPath -StateDirectoryOverride $StateDirectoryOverride
    if (-not $ForceReload -and $null -ne $script:UsageLedgerState -and $script:UsageLedgerLoadedPath -eq $path) {
        return $script:UsageLedgerState
    }

    $ledger = New-EmptyUsageLedger
    if (Test-Path -LiteralPath $path -PathType Leaf) {
        try {
            $raw = Get-Content -LiteralPath $path -Raw -Encoding UTF8 -ErrorAction Stop
            if (-not [string]::IsNullOrWhiteSpace($raw)) {
                $obj = $raw | ConvertFrom-Json
                foreach ($key in @('UploadedBytes', 'DownloadedBytes', 'VerifiedBackedUpBytes', 'MountedCapacityBytes', 'DuplicatesSavedBytes', 'CacheReclaimedBytes')) {
                    if ($obj.PSObject.Properties[$key] -and $null -ne $obj.PSObject.Properties[$key].Value) {
                        $val = [int64]$obj.PSObject.Properties[$key].Value
                        if ($val -gt 0) { $ledger[$key] = $val }
                    }
                }
                if ($obj.PSObject.Properties['LastGreetingWeekKey'] -and $obj.LastGreetingWeekKey) {
                    $ledger['LastGreetingWeekKey'] = [string]$obj.LastGreetingWeekKey
                }
                if ($obj.PSObject.Properties['UpdatedUtc'] -and $obj.UpdatedUtc) {
                    $ledger['UpdatedUtc'] = [string]$obj.UpdatedUtc
                }
                if ($obj.PSObject.Properties['DailyBuckets'] -and $obj.DailyBuckets) {
                    foreach ($prop in $obj.DailyBuckets.PSObject.Properties) {
                        $dayKey = [string]$prop.Name
                        if ($dayKey -notmatch '^\d{4}-\d{2}-\d{2}$') { continue }
                        $entry = $prop.Value
                        $up = [int64]0
                        $down = [int64]0
                        if ($entry -and $entry.PSObject.Properties['up'] -and $null -ne $entry.up) { $up = [Math]::Max([int64]0, [int64]$entry.up) }
                        if ($entry -and $entry.PSObject.Properties['down'] -and $null -ne $entry.down) { $down = [Math]::Max([int64]0, [int64]$entry.down) }
                        if ($up -gt 0 -or $down -gt 0) {
                            $ledger['DailyBuckets'][$dayKey] = [ordered]@{ up = $up; down = $down }
                        }
                    }
                }
            }
        } catch {
            # Keep empty in-memory ledger rather than crashing UI on corrupt stats file.
        }
    }

    $script:UsageLedgerState = $ledger
    $script:UsageLedgerLoadedPath = $path
    $script:UsageLedgerDirty = $false
    return $ledger
}

function Trim-UsageLedgerBuckets {
    param([Parameter(Mandatory = $true)][System.Collections.IDictionary]$Ledger)
    $buckets = $Ledger['DailyBuckets']
    if ($null -eq $buckets -or $buckets.Count -le $script:UsageLedgerMaxDailyBuckets) { return }
    $sortedKeys = @($buckets.Keys | Sort-Object)
    $removeCount = $sortedKeys.Count - $script:UsageLedgerMaxDailyBuckets
    for ($i = 0; $i -lt $removeCount; $i++) {
        $buckets.Remove($sortedKeys[$i])
    }
}

function Add-UsageTransferBytes {
    [CmdletBinding()]
    param(
        [int64]$UploadedBytes = 0,
        [int64]$DownloadedBytes = 0,
        [DateTime]$UtcNow = [DateTime]::UtcNow,
        [string]$StateDirectoryOverride = ''
    )

    if ($UploadedBytes -le 0 -and $DownloadedBytes -le 0) { return }
    $ledger = Initialize-UsageLedger -StateDirectoryOverride $StateDirectoryOverride
    $dayKey = $UtcNow.ToString('yyyy-MM-dd')

    if (-not $ledger['DailyBuckets'].Contains($dayKey)) {
        $ledger['DailyBuckets'][$dayKey] = [ordered]@{ up = [int64]0; down = [int64]0 }
    }
    if ($UploadedBytes -gt 0) {
        $ledger['UploadedBytes'] = [int64]$ledger['UploadedBytes'] + $UploadedBytes
        $ledger['DailyBuckets'][$dayKey]['up'] = [int64]$ledger['DailyBuckets'][$dayKey]['up'] + $UploadedBytes
    }
    if ($DownloadedBytes -gt 0) {
        $ledger['DownloadedBytes'] = [int64]$ledger['DownloadedBytes'] + $DownloadedBytes
        $ledger['DailyBuckets'][$dayKey]['down'] = [int64]$ledger['DailyBuckets'][$dayKey]['down'] + $DownloadedBytes
    }

    Trim-UsageLedgerBuckets -Ledger $ledger
    $script:UsageLedgerDirty = $true
}

function Update-UsageStorageMetrics {
    [CmdletBinding()]
    param(
        [int64]$VerifiedBackedUpBytes = -1,
        [int64]$MountedCapacityBytes = -1,
        [int64]$DuplicatesSavedBytes = -1,
        [int64]$CacheReclaimedBytes = -1,
        [string]$StateDirectoryOverride = ''
    )

    $ledger = Initialize-UsageLedger -StateDirectoryOverride $StateDirectoryOverride
    $changed = $false
    if ($VerifiedBackedUpBytes -ge 0 -and $VerifiedBackedUpBytes -gt [int64]$ledger['VerifiedBackedUpBytes']) {
        $ledger['VerifiedBackedUpBytes'] = $VerifiedBackedUpBytes
        $changed = $true
    }
    if ($MountedCapacityBytes -ge 0 -and $MountedCapacityBytes -ne [int64]$ledger['MountedCapacityBytes']) {
        $ledger['MountedCapacityBytes'] = $MountedCapacityBytes
        $changed = $true
    }
    if ($DuplicatesSavedBytes -ge 0 -and $DuplicatesSavedBytes -gt [int64]$ledger['DuplicatesSavedBytes']) {
        $ledger['DuplicatesSavedBytes'] = $DuplicatesSavedBytes
        $changed = $true
    }
    if ($CacheReclaimedBytes -ge 0 -and $CacheReclaimedBytes -gt [int64]$ledger['CacheReclaimedBytes']) {
        $ledger['CacheReclaimedBytes'] = $CacheReclaimedBytes
        $changed = $true
    }
    if ($changed) { $script:UsageLedgerDirty = $true }
}

function Save-UsageLedger {
    [CmdletBinding()]
    param(
        [string]$StateDirectoryOverride = '',
        [switch]$Force,
        [DateTime]$UtcNow = [DateTime]::UtcNow
    )

    if ($null -eq $script:UsageLedgerState) { return $false }
    if (-not $script:UsageLedgerDirty -and -not $Force) { return $false }
    if (-not $script:UsageLedgerDirty) { return $false }

    if (-not $Force -and $script:UsageLedgerLastFlushUtc -ne [DateTime]::MinValue) {
        $elapsed = ($UtcNow - $script:UsageLedgerLastFlushUtc).TotalSeconds
        if ($elapsed -lt $script:UsageLedgerFlushIntervalSec) { return $false }
    }

    $path = Get-UsageLedgerPath -StateDirectoryOverride $StateDirectoryOverride
    $dir = Split-Path -Parent $path
    if (-not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }

    Trim-UsageLedgerBuckets -Ledger $script:UsageLedgerState
    $script:UsageLedgerState['UpdatedUtc'] = $UtcNow.ToString('o')
    $json = $script:UsageLedgerState | ConvertTo-Json -Depth 4 -Compress

    $tmpPath = "$path.$([Guid]::NewGuid().ToString('N')).tmp"
    $bakPath = "$path.$([Guid]::NewGuid().ToString('N')).bak"
    try {
        [System.IO.File]::WriteAllText($tmpPath, $json, [System.Text.UTF8Encoding]::new($false))
        if ([System.IO.File]::Exists($path)) {
            [System.IO.File]::Replace($tmpPath, $path, $bakPath)
        } else {
            [System.IO.File]::Move($tmpPath, $path)
        }
        $script:UsageLedgerDirty = $false
        $script:UsageLedgerLastFlushUtc = $UtcNow
        return $true
    } finally {
        if ([System.IO.File]::Exists($tmpPath)) { [System.IO.File]::Delete($tmpPath) }
        if ([System.IO.File]::Exists($bakPath)) { [System.IO.File]::Delete($bakPath) }
    }
}

function Reset-UsageLedger {
    [CmdletBinding()]
    param([string]$StateDirectoryOverride = '')

    $path = Get-UsageLedgerPath -StateDirectoryOverride $StateDirectoryOverride
    if (Test-Path -LiteralPath $path -PathType Leaf) {
        Remove-Item -LiteralPath $path -Force
    }
    $script:UsageLedgerState = New-EmptyUsageLedger
    $script:UsageLedgerLoadedPath = $path
    $script:UsageLedgerDirty = $false
    $script:UsageLedgerLastFlushUtc = [DateTime]::MinValue
}

function Test-ShouldShowWeeklyGreeting {
    [CmdletBinding()]
    param(
        [bool]$Enabled = $true,
        [DateTime]$UtcNow = [DateTime]::UtcNow,
        [string]$StateDirectoryOverride = ''
    )

    if (-not $Enabled) { return $false }
    $ledger = Initialize-UsageLedger -StateDirectoryOverride $StateDirectoryOverride
    $weekKey = Get-IsoWeekKey -UtcDate $UtcNow
    return ([string]$ledger['LastGreetingWeekKey'] -ne $weekKey)
}

function Mark-WeeklyGreetingShown {
    [CmdletBinding()]
    param(
        [DateTime]$UtcNow = [DateTime]::UtcNow,
        [string]$StateDirectoryOverride = ''
    )

    $ledger = Initialize-UsageLedger -StateDirectoryOverride $StateDirectoryOverride
    $weekKey = Get-IsoWeekKey -UtcDate $UtcNow
    if ([string]$ledger['LastGreetingWeekKey'] -ne $weekKey) {
        $ledger['LastGreetingWeekKey'] = $weekKey
        $script:UsageLedgerDirty = $true
    }
}

function Get-UsageWeeklySnapshot {
    [CmdletBinding()]
    param(
        [DateTime]$UtcNow = [DateTime]::UtcNow,
        [string]$StateDirectoryOverride = ''
    )

    $ledger = Initialize-UsageLedger -StateDirectoryOverride $StateDirectoryOverride
    $weekUp = [int64]0
    $weekDown = [int64]0
    $peakDay = ''
    $peakBytes = [int64]0
    $series = @()

    for ($i = 6; $i -ge 0; $i--) {
        $dt = $UtcNow.AddDays(-$i)
        $key = $dt.ToString('yyyy-MM-dd')
        $up = [int64]0
        $down = [int64]0
        if ($ledger['DailyBuckets'].Contains($key)) {
            $b = $ledger['DailyBuckets'][$key]
            $up = [int64]$b['up']
            $down = [int64]$b['down']
        }
        $total = $up + $down
        $weekUp += $up
        $weekDown += $down
        if ($total -gt $peakBytes) {
            $peakBytes = $total
            $peakDay = $dt.ToString('ddd')
        }
        $series += [ordered]@{
            Date = $key
            Label = $dt.ToString('ddd')
            UploadedBytes = $up
            DownloadedBytes = $down
            TotalBytes = $total
        }
    }

    $lifeUp = [int64]$ledger['UploadedBytes']
    $lifeDown = [int64]$ledger['DownloadedBytes']
    return [ordered]@{
        WeekKey = Get-IsoWeekKey -UtcDate $UtcNow
        WeekUploadedBytes = $weekUp
        WeekDownloadedBytes = $weekDown
        WeekTotalBytes = $weekUp + $weekDown
        LifetimeUploadedBytes = $lifeUp
        LifetimeDownloadedBytes = $lifeDown
        LifetimeTotalBytes = $lifeUp + $lifeDown
        VerifiedBackedUpBytes = [int64]$ledger['VerifiedBackedUpBytes']
        MountedCapacityBytes = [int64]$ledger['MountedCapacityBytes']
        DuplicatesSavedBytes = [int64]$ledger['DuplicatesSavedBytes']
        CacheReclaimedBytes = [int64]$ledger['CacheReclaimedBytes']
        PeakDay = $peakDay
        PeakDayBytes = $peakBytes
        DailySeries = $series
        IsDirty = [bool]$script:UsageLedgerDirty
    }
}
