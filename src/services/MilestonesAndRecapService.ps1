Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Pure local relief-driven notification copy, once-only milestones, and Monthly/Yearly Loop recaps.
# Uses strictly real persisted local metrics -- zero cloud tracking, zero spam, 100% 7-bit ASCII.

function Format-RecapBytes {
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

function Format-ReliefNotification {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [ValidateSet('batch_complete', 'folder_complete', 'file_complete', 'transfer_failed')]
        [string]$Kind,
        [string]$Name = '',
        [string]$Provider = 'your cloud',
        [int]$FileCount = 1,
        [int64]$Bytes = 0,
        [int64]$SavedDupBytes = 0,
        [string]$ErrorText = ''
    )

    $provLabel = if ([string]::IsNullOrWhiteSpace($Provider)) { 'your cloud' } else { $Provider }
    $szText = if ($Bytes -gt 0) { Format-RecapBytes -Bytes $Bytes } else { '' }
    $dupTail = if ($SavedDupBytes -gt 0) { " Dedup skipped $(Format-RecapBytes -Bytes $SavedDupBytes)!" } else { '' }

    switch ($Kind) {
        'batch_complete' {
            $countWord = if ($FileCount -eq 1) { 'file' } else { 'files' }
            $szPart = if ($szText) { " ($szText)" } else { '' }
            $body = "$FileCount $countWord$szPart safely backed up to $provLabel.$dupTail Local space is ready to clear or click to inspect."
            return [ordered]@{ Title = "Loop: All safe on $provLabel"; Body = $body; Pose = 'thank-you' }
        }
        'folder_complete' {
            $countWord = if ($FileCount -eq 1) { 'item' } else { 'items' }
            $szPart = if ($szText) { " ($szText)" } else { '' }
            $body = "Folder `"$Name`"$szPart ($FileCount $countWord) is safely verified on $provLabel.$dupTail Open Explorer or review cache."
            return [ordered]@{ Title = "Loop: Folder safe on $provLabel"; Body = $body; Pose = 'thank-you' }
        }
        'file_complete' {
            $szPart = if ($szText) { " ($szText)" } else { '' }
            $body = "`"$Name`"$szPart is safely verified on $provLabel.$dupTail Open folder or share via P2P anytime."
            return [ordered]@{ Title = "Loop: Safely backed up"; Body = $body; Pose = 'thank-you' }
        }
        'transfer_failed' {
            $errClean = if ([string]::IsNullOrWhiteSpace($ErrorText)) { 'connection interrupted' } else { $ErrorText }
            $body = "Oops -- `"$Name`" paused ($errClean). Open Transfer Center to retry in one click."
            return [ordered]@{ Title = 'Loop: Transfer needs a retry'; Body = $body; Pose = 'oops' }
        }
    }
}

function Get-MilestoneDefinitions {
    return @(
        [ordered]@{ Id = 'first_verified_backup'; Title = 'First verified backup!'; Body = 'Loop confirmed your first SHA-256 cloud backup.'; Pose = 'thank-you' },
        [ordered]@{ Id = 'first_duplicate_skip'; Title = 'First duplicate skipped!'; Body = 'SHA-256 dedup just saved you from uploading the same file twice.'; Pose = 'backup' },
        [ordered]@{ Id = 'protected_100mb'; Title = '100 MB safely protected'; Body = 'Your local history crossed 100 MB verified across your clouds.'; Pose = 'thank-you' },
        [ordered]@{ Id = 'protected_1gb'; Title = '1 GB milestone unlocked'; Body = 'Over 1 GB safely verified by Loop -- great peace of mind!'; Pose = 'monthly-recap' },
        [ordered]@{ Id = 'protected_10gb'; Title = '10 GB safely protected'; Body = '10 GB verified in your clouds with zero extra clutter.'; Pose = 'yearly-recap' },
        [ordered]@{ Id = 'cache_freed_1gb'; Title = '1 GB local disk space freed'; Body = 'Verified cleanup kept your drive light and fast.'; Pose = 'nap' }
    )
}

function Get-ReachedMilestoneIds {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][object]$Summary)

    $reached = [System.Collections.Generic.List[string]]::new()
    $files = [int]$Summary.VerifiedFilesCount
    $bytes = [int64]$Summary.TotalBackedUpBytes
    $dups = [int]$Summary.DuplicatesSkippedCount
    $freed = [int64]$Summary.CacheReclaimedBytes

    if ($files -ge 1 -or $bytes -ge 1) { [void]$reached.Add('first_verified_backup') }
    if ($dups -ge 1) { [void]$reached.Add('first_duplicate_skip') }
    if ($bytes -ge 104857600L) { [void]$reached.Add('protected_100mb') }
    if ($bytes -ge 1073741824L) { [void]$reached.Add('protected_1gb') }
    if ($bytes -ge 10737418240L) { [void]$reached.Add('protected_10gb') }
    if ($freed -ge 1073741824L) { [void]$reached.Add('cache_freed_1gb') }

    return @($reached.ToArray())
}

function Get-DefaultMilestoneStatePath {
    param([string]$StateDirectoryOverride = '')
    if (-not [string]::IsNullOrWhiteSpace($StateDirectoryOverride)) {
        return (Join-Path $StateDirectoryOverride 'milestones.json')
    }
    $localApp = if ($env:LOCALAPPDATA) { $env:LOCALAPPDATA } else { [System.Environment]::GetFolderPath([System.Environment+SpecialFolder]::LocalApplicationData) }
    return (Join-Path (Join-Path (Join-Path $localApp 'NSCloudDrive') 'state') 'milestones.json')
}

function Claim-NewMilestones {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][object]$Summary,
        [string]$StateDirectoryOverride = ''
    )

    $mPath = Get-DefaultMilestoneStatePath -StateDirectoryOverride $StateDirectoryOverride
    $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    if (Test-Path -LiteralPath $mPath -PathType Leaf) {
        try {
            $raw = Get-Content -LiteralPath $mPath -Raw -Encoding UTF8 -ErrorAction Stop
            if (-not [string]::IsNullOrWhiteSpace($raw)) {
                $obj = $raw | ConvertFrom-Json
                if ($obj -and $obj.PSObject.Properties['Seen'] -and $obj.Seen) {
                    foreach ($id in @($obj.Seen)) {
                        if ($id) { [void]$seen.Add([string]$id) }
                    }
                }
            }
        } catch { }
    }

    $reachedIds = @(Get-ReachedMilestoneIds -Summary $Summary)
    $defs = Get-MilestoneDefinitions
    $newlyUnlocked = [System.Collections.Generic.List[object]]::new()
    foreach ($def in $defs) {
        if ($reachedIds -contains $def.Id -and -not $seen.Contains($def.Id)) {
            [void]$newlyUnlocked.Add($def)
            [void]$seen.Add($def.Id)
        }
    }

    if ($newlyUnlocked.Count -gt 0) {
        try {
            $dir = Split-Path -Parent $mPath
            if ($dir -and -not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Path $dir -Force) }
            $payload = [ordered]@{
                Seen = @($seen)
                UpdatedUtc = [DateTime]::UtcNow.ToString('o')
            }
            [System.IO.File]::WriteAllText($mPath, ($payload | ConvertTo-Json -Compress), [System.Text.UTF8Encoding]::new($false))
        } catch { }
    }

    return @($newlyUnlocked.ToArray())
}

function Get-LocalRecapSummary {
    [CmdletBinding()]
    param(
        [ValidateSet('month', 'year')]
        [string]$Period = 'month',
        [string]$StateDirectoryOverride = '',
        [string]$ReferenceDateIso = ''
    )

    $nowUtc = [DateTime]::UtcNow
    if (-not [string]::IsNullOrWhiteSpace($ReferenceDateIso)) {
        [void][DateTime]::TryParse($ReferenceDateIso, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::AdjustToUniversal -bor [System.Globalization.DateTimeStyles]::AssumeUniversal, [ref]$nowUtc)
    }
    $prefix = if ($Period -eq 'month') { $nowUtc.ToString('yyyy-MM') } else { $nowUtc.ToString('yyyy') }
    $label = if ($Period -eq 'month') { $nowUtc.ToString('MMMM yyyy', [System.Globalization.CultureInfo]::InvariantCulture) } else { $nowUtc.ToString('yyyy') }
    $pose = if ($Period -eq 'month') { 'monthly-recap' } else { 'yearly-recap' }

    $stateDir = if (-not [string]::IsNullOrWhiteSpace($StateDirectoryOverride)) {
        $StateDirectoryOverride
    } else {
        $localApp = if ($env:LOCALAPPDATA) { $env:LOCALAPPDATA } else { [System.Environment]::GetFolderPath([System.Environment+SpecialFolder]::LocalApplicationData) }
        Join-Path (Join-Path $localApp 'NSCloudDrive') 'state'
    }

    $files = 0
    $bytes = [int64]0
    $dups = 0
    $dupSavedBytes = [int64]0
    $freed = [int64]0
    $providerCounts = @{}
    $activeDays = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)

    $jobsPath = Join-Path $stateDir 'transfer-jobs.json'
    if (Test-Path -LiteralPath $jobsPath -PathType Leaf) {
        try {
            $raw = Get-Content -LiteralPath $jobsPath -Raw -Encoding UTF8 -ErrorAction Stop
            if (-not [string]::IsNullOrWhiteSpace($raw)) {
                $parsed = $raw | ConvertFrom-Json
                $jobsProp = if ($parsed -and $parsed.PSObject.Properties['Jobs']) { $parsed.PSObject.Properties['Jobs'].Value } else { $null }
                $jobsList = @()
                if ($null -ne $jobsProp) {
                    if ($jobsProp.PSObject.Properties['Status']) { $jobsList = @($jobsProp) }
                    elseif ($jobsProp -is [System.Array]) { $jobsList = @($jobsProp) }
                    elseif ($jobsProp.PSObject.Properties) {
                        foreach ($p in $jobsProp.PSObject.Properties) { if ($null -ne $p.Value) { $jobsList += $p.Value } }
                    }
                }
                foreach ($j in $jobsList) {
                    if ($null -eq $j) { continue }
                    $ts = ''
                    foreach ($tk in @('CompletedUtc', 'CompletedAtUtc', 'UpdatedUtc', 'CreatedUtc')) {
                        if ($j.PSObject.Properties[$tk] -and $j.PSObject.Properties[$tk].Value) {
                            $ts = [string]$j.PSObject.Properties[$tk].Value
                            break
                        }
                    }
                    if (-not $ts.StartsWith($prefix)) { continue }
                    $status = if ($j.PSObject.Properties['Status']) { [string]$j.Status } else { '' }
                    $dedup = if ($j.PSObject.Properties['DeduplicationStatus']) { [string]$j.DeduplicationStatus } else { '' }
                    $sz = [int64]0
                    foreach ($sk in @('TotalBytes', 'FileSize', 'SizeBytes')) {
                        if ($j.PSObject.Properties[$sk] -and $null -ne $j.PSObject.Properties[$sk].Value) {
                            [void][int64]::TryParse([string]$j.PSObject.Properties[$sk].Value, [ref]$sz)
                            if ($sz -gt 0) { break }
                        }
                    }
                    if ($j.PSObject.Properties['CacheReclaimedBytes'] -and $null -ne $j.CacheReclaimedBytes) {
                        $rb = [int64]0
                        if ([int64]::TryParse([string]$j.CacheReclaimedBytes, [ref]$rb) -and $rb -gt 0) { $freed += $rb }
                    }
                    $isDup = ($dedup -eq 'AlreadyInCloud') -or ($status -match 'Skipped|Duplicate')
                    $isDone = ($status -match 'Completed|Verified|Succeeded')
                    if ($isDup) {
                        $dups++
                        $dupSavedBytes += $sz
                    } elseif ($isDone) {
                        $files++
                        $bytes += $sz
                    }
                    if ($isDone -or $isDup) {
                        if ($ts -match '^([0-9]{4}-[0-9]{2}-[0-9]{2})') { [void]$activeDays.Add($Matches[1]) }
                        $prov = if ($j.PSObject.Properties['ProviderId'] -and $j.ProviderId) { [string]$j.ProviderId } else { '' }
                        if ($prov) {
                            $cur = if ($providerCounts.ContainsKey($prov)) { [int]$providerCounts[$prov] } else { 0 }
                            $providerCounts[$prov] = $cur + 1
                        }
                    }
                }
            }
        } catch { }
    }

    $topProvider = 'None yet'
    $topCount = 0
    foreach ($k in $providerCounts.Keys) {
        if ([int]$providerCounts[$k] -gt $topCount) {
            $topCount = [int]$providerCounts[$k]
            $topProvider = $k
        }
    }

    return [ordered]@{
        Period            = $Period
        Label             = $label
        Pose              = $pose
        FilesProtected    = $files
        BytesProtected    = $bytes
        DuplicatesSkipped = $dups
        DuplicatesSaved   = $dupSavedBytes
        CacheFreedBytes   = $freed
        TopProvider       = $topProvider
        ActiveDays        = $activeDays.Count
    }
}
