Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'src\services\SettingsManager.ps1')
. (Join-Path $repoRoot 'src\services\HabitProgressService.ps1')

$script:Passed = 0
function Assert-True([bool]$Condition, [string]$Message) {
    if (-not $Condition) {
        Write-Output "  [FAIL] $Message"
        throw $Message
    }
    $script:Passed++
    Write-Output "  [PASS] $Message"
}

$tmpRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('nscd_habit_test_' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
$stateDir = Join-Path $tmpRoot 'state'
$cacheDir = Join-Path $tmpRoot 'cache'
$cfgDir = Join-Path $tmpRoot 'config'
[void](New-Item -ItemType Directory -Path $stateDir, $cacheDir, $cfgDir -Force)

try {
    # 1. Backwards-compatible default settings
    $defaults = Get-DefaultSettings
    Assert-True ($defaults.Contains('DismissedSetupChecklist') -and $defaults.DismissedSetupChecklist -eq $false) 'DismissedSetupChecklist defaults to false'
    Assert-True ($defaults.Contains('SetupChecklistCelebrated') -and $defaults.SetupChecklistCelebrated -eq $false) 'SetupChecklistCelebrated defaults to false'

    # 2. Fresh zero-data state (0/3, zero fabricated metrics)
    $s0 = Get-SetupChecklistSnapshot -Settings $defaults -MountedOrSavedAccountsCount 0 -StateDirectoryOverride $stateDir -CacheDirectoryOverride $cacheDir
    Assert-True ($s0.DoneCount -eq 0 -and -not $s0.AllComplete -and $s0.LoopPose -eq 'welcome') 'Fresh zero-data state is 0/3 with welcome pose'
    Assert-True ($s0.Summary.TotalBackedUpBytes -eq 0 -and $s0.Summary.VerifiedFilesCount -eq 0 -and $s0.Summary.ProtectedDays -eq 0) 'Fresh state reports exact zero metrics'

    # 3. Partial state 1/3 (mounted account only)
    $s1 = Get-SetupChecklistSnapshot -Settings $defaults -MountedOrSavedAccountsCount 1 -StateDirectoryOverride $stateDir -CacheDirectoryOverride $cacheDir
    Assert-True ($s1.DoneCount -eq 1 -and -not $s1.AllComplete -and $s1.LoopPose -eq 'docs') '1/3 state reports docs pose'

    # 4. Partial state 2/3 (+ paired phone)
    $pairedJson = '{"dev1":{"id":"dev1","pairedAt":"2027-01-01T10:00:00Z","lastSeenAt":"2027-01-02T09:00:00Z"}}'
    [System.IO.File]::WriteAllText((Join-Path $stateDir 'paired-devices.json'), $pairedJson, [System.Text.Encoding]::UTF8)
    $s2 = Get-SetupChecklistSnapshot -Settings $defaults -MountedOrSavedAccountsCount 1 -StateDirectoryOverride $stateDir -CacheDirectoryOverride $cacheDir
    Assert-True ($s2.DoneCount -eq 2 -and -not $s2.AllComplete -and $s2.Summary.PairedDevicesCount -eq 1) '2/3 state detects paired phone'
    Assert-True ($s2.Summary.ProtectedDays -eq 2) 'Counts unique real activity days from paired-devices.json'

    # 5. Completed 3/3 (+ transfer-jobs.json with verified upload, duplicate skip, and reclaimed cache)
    $jobsObj = @{
        Version = 1
        Jobs = @(
            @{ Status = 'Completed'; DeduplicationStatus = 'New'; TotalBytes = 10485760; CacheReclaimedBytes = 2097152; CompletedUtc = '2027-01-02T12:00:00Z' },
            @{ Status = 'Skipped'; DeduplicationStatus = 'AlreadyInCloud'; TotalBytes = 5242880; CompletedUtc = '2027-01-02T12:05:00Z' }
        )
        SettledStagedRevisions = @(
            @{ ReclaimedBytes = 1048576 }
        )
    }
    [System.IO.File]::WriteAllText((Join-Path $stateDir 'transfer-jobs.json'), ($jobsObj | ConvertTo-Json -Depth 5), [System.Text.Encoding]::UTF8)
    $s3 = Get-SetupChecklistSnapshot -Settings $defaults -MountedOrSavedAccountsCount 2 -StateDirectoryOverride $stateDir -CacheDirectoryOverride $cacheDir
    Assert-True ($s3.DoneCount -eq 3 -and $s3.AllComplete -and $s3.LoopPose -eq 'thank-you') '3/3 state reports complete with thank-you pose'
    Assert-True ($s3.Summary.TotalBackedUpBytes -eq 10485760 -and $s3.Summary.VerifiedFilesCount -eq 1) 'Backed up bytes and verified file count match real jobs'
    Assert-True ($s3.Summary.DuplicatesSkippedCount -eq 1 -and $s3.Summary.DuplicatesSavedBytes -eq 5242880) 'Duplicate skip count and saved bytes match real jobs'
    Assert-True ($s3.Summary.CacheReclaimedBytes -eq 3145728) 'Cache reclaimed sums job and settled revision bytes'

    # 6. Dismissed flag & upgraded legacy settings (missing keys)
    $dismissedSettings = @{ DismissedSetupChecklist = $true }
    $sd = Get-SetupChecklistSnapshot -Settings $dismissedSettings -MountedOrSavedAccountsCount 0 -StateDirectoryOverride $stateDir -CacheDirectoryOverride $cacheDir
    Assert-True ($sd.Dismissed -eq $true) 'DismissedSetupChecklist preserved'
    Assert-True ((Format-HabitBytes -Bytes 0) -eq '0 B' -and (Format-HabitBytes -Bytes 1048576) -eq '1.0 MB') 'Format-HabitBytes formats cleanly'

    # 7. Upgraded legacy settings file without new keys loads safely
    Set-SettingsDirectoryOverride -Path $cfgDir
    [System.IO.File]::WriteAllText((Join-Path $cfgDir 'settings.json'), '{"AutoStartWithWindows":true}', [System.Text.Encoding]::UTF8)
    $loaded = Get-NSCloudDriveSettings
    Assert-True ($loaded.DismissedSetupChecklist -eq $false -and $loaded.SetupChecklistCelebrated -eq $false) 'Legacy settings without habit keys default cleanly'

    Write-Output "HabitProgress suite passed ($script:Passed assertions)."
} finally {
    if (Test-Path -LiteralPath $tmpRoot) {
        Remove-Item -LiteralPath $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}
