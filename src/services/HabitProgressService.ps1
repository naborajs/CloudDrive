Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Pure local habit-progress & savings helpers (Zeigarnik 3-step checklist + Piggy Bank).
# Reads ONLY real persisted local files -- never fabricates metrics or phones home.

function Format-HabitBytes {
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

function Get-SafeDictOrProp {
    param(
        [object]$Obj,
        [string]$Name,
        [object]$Default = $null
    )
    if ($null -eq $Obj -or [string]::IsNullOrWhiteSpace($Name)) { return $Default }
    if ($Obj -is [System.Collections.IDictionary]) {
        if ($Obj.Contains($Name) -and $null -ne $Obj[$Name]) { return $Obj[$Name] }
        return $Default
    }
    if ($Obj.PSObject -and $Obj.PSObject.Properties) {
        $p = $Obj.PSObject.Properties[$Name]
        if ($null -ne $p -and $null -ne $p.Value) { return $p.Value }
    }
    return $Default
}

function Get-DefaultHabitStateRoot {
    $localApp = if ($env:LOCALAPPDATA) {
        $env:LOCALAPPDATA
    } else {
        [System.Environment]::GetFolderPath([System.Environment+SpecialFolder]::LocalApplicationData)
    }
    return (Join-Path (Join-Path $localApp 'NSCloudDrive') 'state')
}

function Get-ProtectedSavedSummary {
    [CmdletBinding()]
    param(
        [string]$StateDirectoryOverride = '',
        [string]$CacheDirectoryOverride = '',
        [object]$Settings = $null
    )

    $stateDir = if (-not [string]::IsNullOrWhiteSpace($StateDirectoryOverride)) {
        $StateDirectoryOverride
    } else {
        Get-DefaultHabitStateRoot
    }

    $cacheDir = $CacheDirectoryOverride
    if ([string]::IsNullOrWhiteSpace($cacheDir) -and $null -ne $Settings) {
        $cacheDir = [string](Get-SafeDictOrProp -Obj $Settings -Name 'CacheDirectory' -Default '')
    }

    $totalBackedUpBytes = [int64]0
    $verifiedFilesCount = 0
    $duplicatesSkippedCount = 0
    $duplicatesSavedBytes = [int64]0
    $cacheReclaimedBytes = [int64]0
    $protectedDaysSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)

    # 1. Inspect durable transfer-jobs.json (real completed/skipped jobs only)
    $jobsPath = Join-Path $stateDir 'transfer-jobs.json'
    if (Test-Path -LiteralPath $jobsPath -PathType Leaf) {
        try {
            $rawJobs = Get-Content -LiteralPath $jobsPath -Raw -Encoding UTF8 -ErrorAction Stop
            if (-not [string]::IsNullOrWhiteSpace($rawJobs)) {
                $parsed = $rawJobs | ConvertFrom-Json
                $jobsProp = Get-SafeDictOrProp -Obj $parsed -Name 'Jobs' -Default $null
                $jobsList = @()
                if ($null -ne $jobsProp) {
                    $directStatus = Get-SafeDictOrProp -Obj $jobsProp -Name 'Status' -Default $null
                    if ($null -ne $directStatus) {
                        $jobsList = @($jobsProp)
                    } elseif ($jobsProp -is [System.Array]) {
                        $jobsList = @($jobsProp)
                    } elseif ($jobsProp -is [System.Collections.IDictionary]) {
                        $jobsList = @($jobsProp.Values)
                    } elseif ($jobsProp.PSObject -and $jobsProp.PSObject.Properties) {
                        foreach ($p in $jobsProp.PSObject.Properties) {
                            if ($null -ne $p.Value) { $jobsList += $p.Value }
                        }
                    }
                }
                foreach ($j in $jobsList) {
                    if ($null -eq $j) { continue }
                    $status = [string](Get-SafeDictOrProp -Obj $j -Name 'Status' -Default '')
                    $dedup = [string](Get-SafeDictOrProp -Obj $j -Name 'DeduplicationStatus' -Default '')
                    $szRaw = Get-SafeDictOrProp -Obj $j -Name 'TotalBytes' -Default $null
                    if ($null -eq $szRaw) { $szRaw = Get-SafeDictOrProp -Obj $j -Name 'FileSize' -Default $null }
                    if ($null -eq $szRaw) { $szRaw = Get-SafeDictOrProp -Obj $j -Name 'SizeBytes' -Default 0 }
                    $sz = [int64]0
                    if ($null -ne $szRaw) { [void][int64]::TryParse([string]$szRaw, [ref]$sz) }
                    if ($sz -lt 0) { $sz = 0 }

                    $reclRaw = Get-SafeDictOrProp -Obj $j -Name 'CacheReclaimedBytes' -Default 0
                    $recl = [int64]0
                    if ($null -ne $reclRaw) { [void][int64]::TryParse([string]$reclRaw, [ref]$recl) }
                    if ($recl -gt 0) { $cacheReclaimedBytes += $recl }

                    $isDup = ($dedup -eq 'AlreadyInCloud') -or ($status -match 'Skipped|Duplicate')
                    $isDone = ($status -match 'Completed|Verified|Succeeded')
                    if ($isDup) {
                        $duplicatesSkippedCount++
                        $duplicatesSavedBytes += $sz
                    } elseif ($isDone) {
                        $verifiedFilesCount++
                        $totalBackedUpBytes += $sz
                    }

                    if ($isDone -or $isDup) {
                        foreach ($tk in @('CompletedUtc', 'CompletedAtUtc', 'UpdatedUtc', 'CreatedUtc')) {
                            $ts = [string](Get-SafeDictOrProp -Obj $j -Name $tk -Default '')
                            if ($ts.Length -ge 10 -and $ts -match '^([0-9]{4}-[0-9]{2}-[0-9]{2})') {
                                [void]$protectedDaysSet.Add($Matches[1])
                                break
                            }
                        }
                    }
                }

                # Check settled staged cleanup revisions if recorded (handles 1-element unwrapped object, array, or map)
                $settled = Get-SafeDictOrProp -Obj $parsed -Name 'SettledStagedRevisions' -Default $null
                if ($null -ne $settled) {
                    $sItems = @()
                    $directRecl = Get-SafeDictOrProp -Obj $settled -Name 'ReclaimedBytes' -Default $null
                    if ($null -ne $directRecl) {
                        $sItems = @($settled)
                    } elseif ($settled -is [System.Array]) {
                        $sItems = @($settled)
                    } elseif ($settled -is [System.Collections.IDictionary]) {
                        $sItems = @($settled.Values)
                    } elseif ($settled.PSObject -and $settled.PSObject.Properties) {
                        foreach ($sp in $settled.PSObject.Properties) { if ($null -ne $sp.Value) { $sItems += $sp.Value } }
                    }
                    foreach ($si in $sItems) {
                        $bRaw = Get-SafeDictOrProp -Obj $si -Name 'ReclaimedBytes' -Default 0
                        $bVal = [int64]0
                        if ($null -ne $bRaw -and [int64]::TryParse([string]$bRaw, [ref]$bVal) -and $bVal -gt 0) {
                            $cacheReclaimedBytes += $bVal
                        }
                    }
                }
            }
        } catch { }
    }

    # 2. Inspect cloud-dedup-ledger.json if present (fallback/supplement for verified files)
    if (-not [string]::IsNullOrWhiteSpace($cacheDir)) {
        $ledgerPath = Join-Path $cacheDir 'cloud-dedup-ledger.json'
        if (Test-Path -LiteralPath $ledgerPath -PathType Leaf) {
            try {
                $rawLedger = Get-Content -LiteralPath $ledgerPath -Raw -Encoding UTF8 -ErrorAction Stop
                if (-not [string]::IsNullOrWhiteSpace($rawLedger)) {
                    $lObj = $rawLedger | ConvertFrom-Json
                    $entriesProp = Get-SafeDictOrProp -Obj $lObj -Name 'Entries' -Default $lObj
                    $ledgerCount = 0
                    $ledgerBytes = [int64]0
                    if ($null -ne $entriesProp -and $entriesProp.PSObject -and $entriesProp.PSObject.Properties) {
                        foreach ($ep in $entriesProp.PSObject.Properties) {
                            $val = $ep.Value
                            if ($null -eq $val) { continue }
                            $ledgerCount++
                            $lszRaw = Get-SafeDictOrProp -Obj $val -Name 'SizeBytes' -Default 0
                            $lsz = [int64]0
                            if ($null -ne $lszRaw -and [int64]::TryParse([string]$lszRaw, [ref]$lsz) -and $lsz -gt 0) {
                                $ledgerBytes += $lsz
                            }
                            $lts = [string](Get-SafeDictOrProp -Obj $val -Name 'VerifiedUtc' -Default '')
                            if ($lts -match '^([0-9]{4}-[0-9]{2}-[0-9]{2})') {
                                [void]$protectedDaysSet.Add($Matches[1])
                            }
                        }
                    }
                    if ($ledgerCount -gt $verifiedFilesCount) { $verifiedFilesCount = $ledgerCount }
                    if ($ledgerBytes -gt $totalBackedUpBytes) { $totalBackedUpBytes = $ledgerBytes }
                }
            } catch { }
        }
    }

    # 3. Count paired devices and real pairing/activity days
    $pairedCount = 0
    $pairedPath = Join-Path $stateDir 'paired-devices.json'
    if (Test-Path -LiteralPath $pairedPath -PathType Leaf) {
        try {
            $rawPaired = Get-Content -LiteralPath $pairedPath -Raw -Encoding UTF8 -ErrorAction Stop
            if (-not [string]::IsNullOrWhiteSpace($rawPaired)) {
                $pObj = $rawPaired | ConvertFrom-Json
                if ($pObj -is [System.Array]) {
                    $pairedCount = @($pObj).Count
                } elseif ($pObj.PSObject -and $pObj.PSObject.Properties) {
                    foreach ($pp in $pObj.PSObject.Properties) {
                        if ($null -ne $pp.Value) {
                            $pairedCount++
                            foreach ($dk in @('lastSeenAt', 'pairedAt')) {
                                $dts = [string](Get-SafeDictOrProp -Obj $pp.Value -Name $dk -Default '')
                                if ($dts -match '^([0-9]{4}-[0-9]{2}-[0-9]{2})') {
                                    [void]$protectedDaysSet.Add($Matches[1])
                                }
                            }
                        }
                    }
                }
            }
        } catch { }
    }

    return [ordered]@{
        TotalBackedUpBytes     = $totalBackedUpBytes
        VerifiedFilesCount     = $verifiedFilesCount
        DuplicatesSkippedCount = $duplicatesSkippedCount
        DuplicatesSavedBytes   = $duplicatesSavedBytes
        CacheReclaimedBytes    = $cacheReclaimedBytes
        PairedDevicesCount     = $pairedCount
        ProtectedDays          = $protectedDaysSet.Count
    }
}

function Get-SetupChecklistSnapshot {
    [CmdletBinding()]
    param(
        [object]$Settings = $null,
        [int]$MountedOrSavedAccountsCount = 0,
        [string]$StateDirectoryOverride = '',
        [string]$CacheDirectoryOverride = ''
    )

    $summary = Get-ProtectedSavedSummary -StateDirectoryOverride $StateDirectoryOverride -CacheDirectoryOverride $CacheDirectoryOverride -Settings $Settings
    $dismissed = [bool](Get-SafeDictOrProp -Obj $Settings -Name 'DismissedSetupChecklist' -Default $false)
    $celebrated = [bool](Get-SafeDictOrProp -Obj $Settings -Name 'SetupChecklistCelebrated' -Default $false)

    $step1Done = ($MountedOrSavedAccountsCount -gt 0)
    $step2Done = ($summary.PairedDevicesCount -gt 0)
    $step3Done = ($summary.VerifiedFilesCount -gt 0 -or $summary.TotalBackedUpBytes -gt 0)

    $steps = @(
        [ordered]@{ Id = 'mount'; Title = 'Connect 1 cloud drive'; Done = $step1Done },
        [ordered]@{ Id = 'pair'; Title = 'Pair your phone'; Done = $step2Done },
        [ordered]@{ Id = 'backup'; Title = 'Verify 1 backup or upload'; Done = $step3Done }
    )

    $doneCount = @($steps | Where-Object { $_.Done }).Count
    $allComplete = ($doneCount -eq 3)
    $loopPose = if ($allComplete) { 'thank-you' } elseif ($doneCount -eq 0) { 'welcome' } else { 'docs' }

    $headline = if ($allComplete) {
        'Setup complete — Loop has everything protected!'
    } elseif ($doneCount -eq 0) {
        'Quick start with Loop (0/3)'
    } else {
        "Almost there! ($doneCount/3 complete)"
    }

    return [ordered]@{
        Steps       = $steps
        DoneCount   = $doneCount
        TotalSteps  = 3
        AllComplete = $allComplete
        Dismissed   = $dismissed
        Celebrated  = $celebrated
        LoopPose    = $loopPose
        Headline    = $headline
        Summary     = $summary
    }
}
