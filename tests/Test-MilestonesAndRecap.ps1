Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'src\services\MilestonesAndRecapService.ps1')

$script:Passed = 0
function Assert-True([bool]$Condition, [string]$Message) {
    if (-not $Condition) {
        Write-Output "  [FAIL] $Message"
        throw $Message
    }
    $script:Passed++
    Write-Output "  [PASS] $Message"
}

$tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ('nscd_ms_test_' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
[void](New-Item -ItemType Directory -Path $tmpDir -Force)

try {
    # 1. Relief notification copy
    $nb = Format-ReliefNotification -Kind 'batch_complete' -Name 'Trip' -Provider 'TeraBox' -FileCount 14 -Bytes 85983232 -SavedDupBytes 10485760
    Assert-True ($nb.Title -match 'TeraBox' -and $nb.Body -match '14 files' -and $nb.Body -match '82\.0 MB' -and $nb.Body -match 'Dedup skipped') 'Batch relief notification formats outcome and dedup savings'

    $nf = Format-ReliefNotification -Kind 'transfer_failed' -Name 'photo.jpg' -Provider 'Google Drive' -ErrorText 'timeout'
    Assert-True ($nf.Pose -eq 'oops' -and $nf.Body -match 'retry') 'Failure notification stays calm and actionable'

    # 2. Zero-data safety (no false milestones)
    $emptySum = [ordered]@{ VerifiedFilesCount = 0; TotalBackedUpBytes = 0L; DuplicatesSkippedCount = 0; CacheReclaimedBytes = 0L }
    $m0 = @(Claim-NewMilestones -Summary $emptySum -StateDirectoryOverride $tmpDir)
    Assert-True ($m0.Count -eq 0) 'Zero-data state unlocks zero milestones'

    # 3. Milestone threshold detection + once-only persistence
    $sum1 = [ordered]@{ VerifiedFilesCount = 1; TotalBackedUpBytes = 104857600L; DuplicatesSkippedCount = 1; CacheReclaimedBytes = 0L }
    $m1 = @(Claim-NewMilestones -Summary $sum1 -StateDirectoryOverride $tmpDir)
    Assert-True ($m1.Count -eq 3) 'Unlocks first_verified_backup, first_duplicate_skip, and protected_100mb'

    $m2 = @(Claim-NewMilestones -Summary $sum1 -StateDirectoryOverride $tmpDir)
    Assert-True ($m2.Count -eq 0) 'Second claim does not repeat already seen milestones'

    $sum2 = [ordered]@{ VerifiedFilesCount = 10; TotalBackedUpBytes = 1073741824L; DuplicatesSkippedCount = 2; CacheReclaimedBytes = 1073741824L }
    $m3 = @(Claim-NewMilestones -Summary $sum2 -StateDirectoryOverride $tmpDir)
    Assert-True ($m3.Count -eq 2) 'Unlocks only newly crossed protected_1gb and cache_freed_1gb milestones'

    # 4. Monthly & Yearly Loop Recap summary
    $jobs = @{
        Version = 1
        Jobs = @(
            @{ Status = 'Completed'; DeduplicationStatus = 'New'; TotalBytes = 1048576; ProviderId = 'terabox'; CompletedUtc = '2027-01-02T10:00:00Z' },
            @{ Status = 'Skipped'; DeduplicationStatus = 'AlreadyInCloud'; TotalBytes = 2097152; ProviderId = 'terabox'; CompletedUtc = '2027-01-02T11:00:00Z' },
            @{ Status = 'Completed'; DeduplicationStatus = 'New'; TotalBytes = 3145728; ProviderId = 'gdrive'; CompletedUtc = '2026-12-15T10:00:00Z' }
        )
    }
    [System.IO.File]::WriteAllText((Join-Path $tmpDir 'transfer-jobs.json'), ($jobs | ConvertTo-Json -Depth 5), [System.Text.Encoding]::UTF8)

    $rm = Get-LocalRecapSummary -Period 'month' -StateDirectoryOverride $tmpDir -ReferenceDateIso '2027-01-02T12:00:00Z'
    Assert-True ($rm.FilesProtected -eq 1 -and $rm.BytesProtected -eq 1048576 -and $rm.DuplicatesSkipped -eq 1 -and $rm.TopProvider -eq 'terabox' -and $rm.Pose -eq 'monthly-recap') 'Monthly recap filters to Jan 2027 accurately'

    $ry = Get-LocalRecapSummary -Period 'year' -StateDirectoryOverride $tmpDir -ReferenceDateIso '2026-12-20T12:00:00Z'
    Assert-True ($ry.FilesProtected -eq 1 -and $ry.BytesProtected -eq 3145728 -and $ry.TopProvider -eq 'gdrive' -and $ry.Pose -eq 'yearly-recap') 'Yearly recap filters to 2026 accurately'

    Write-Output "MilestonesAndRecap suite passed ($script:Passed assertions)."
} finally {
    if (Test-Path -LiteralPath $tmpDir) { Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue }
}
