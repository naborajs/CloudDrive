Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot '..\src\services\UsageLedgerService.ps1')

Write-Output 'Testing UsageLedgerService...'

$tmpDir = Join-Path $env:TEMP "usage_ledger_test_$([Guid]::NewGuid().ToString('N'))"
New-Item -ItemType Directory -Path $tmpDir | Out-Null
$passed = 0

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw "ASSERT FAILED: $Message" }
    $script:passed++
    Write-Output "  [PASS] $Message"
}

try {
    # 1. Clean empty state does not write to disk
    $null = Initialize-UsageLedger -StateDirectoryOverride $tmpDir -ForceReload
    $w0 = Save-UsageLedger -StateDirectoryOverride $tmpDir -Force
    Assert-True ($w0 -eq $false) 'Clean ledger performs zero disk writes'
    Assert-True (-not (Test-Path -LiteralPath (Get-UsageLedgerPath -StateDirectoryOverride $tmpDir))) 'No file created before data exists'

    # 2. Safe alias blocks emails and falls back to anonymous friendly handle
    $alias1 = Get-SafeLeaderboardAlias -RequestedName 'user@gmail.com' -FallbackSeed 'pc-1'
    Assert-True ($alias1 -notmatch '@' -and $alias1 -match '#\d{4}$') "Email blocked and replaced with anonymous alias ($alias1)"
    $alias2 = Get-SafeLeaderboardAlias -RequestedName '  CloudHero <script>  ' -FallbackSeed 'pc-1'
    Assert-True ($alias2 -eq 'CloudHero script') "Safe custom alias sanitized ($alias2)"
    $alias3 = Get-SafeLeaderboardAlias -RequestedName '' -FallbackSeed 'pc-1'
    Assert-True ($alias3 -eq $alias1) 'Anonymous fallback alias is deterministic per seed'

    # 3. Coalesced writes throttle to 5 minutes (SSD protection)
    $t0 = [DateTime]::SpecifyKind([DateTime]'2027-01-02T10:00:00', [DateTimeKind]::Utc)
    Add-UsageTransferBytes -UploadedBytes 10485760 -DownloadedBytes 2097152 -UtcNow $t0 -StateDirectoryOverride $tmpDir
    $w1 = Save-UsageLedger -StateDirectoryOverride $tmpDir -UtcNow $t0
    Assert-True ($w1 -eq $true) 'First dirty flush writes once'

    Add-UsageTransferBytes -UploadedBytes 5242880 -UtcNow ($t0.AddSeconds(30)) -StateDirectoryOverride $tmpDir
    $w2 = Save-UsageLedger -StateDirectoryOverride $tmpDir -UtcNow ($t0.AddSeconds(30))
    Assert-True ($w2 -eq $false) 'Second write within 5 minutes is coalesced in memory'

    $w3 = Save-UsageLedger -StateDirectoryOverride $tmpDir -UtcNow ($t0.AddSeconds(301))
    Assert-True ($w3 -eq $true) 'Write after 5-minute cooldown flushes cleanly'

    $w4 = Save-UsageLedger -StateDirectoryOverride $tmpDir -UtcNow ($t0.AddSeconds(600))
    Assert-True ($w4 -eq $false) 'No write when ledger is clean'

    # 4. Reload verifies exact numbers & zero leftover temp artifacts
    $null = Initialize-UsageLedger -StateDirectoryOverride $tmpDir -ForceReload
    $snap = Get-UsageWeeklySnapshot -UtcNow $t0 -StateDirectoryOverride $tmpDir
    Assert-True ($snap.WeekUploadedBytes -eq 15728640) 'Weekly uploaded bytes persisted accurately (15 MB)'
    Assert-True ($snap.WeekDownloadedBytes -eq 2097152) 'Weekly downloaded bytes persisted accurately (2 MB)'
    Assert-True ($snap.DailySeries.Count -eq 7) 'Weekly snapshot provides 7 daily buckets'
    $leftovers = @(Get-ChildItem -LiteralPath $tmpDir -File | Where-Object { $_.Name -like '*.tmp' -or $_.Name -like '*.bak' })
    Assert-True ($leftovers.Count -eq 0) 'Atomic save leaves zero temp/bak files'

    # 5. Once-per-week greeting key
    Assert-True (Test-ShouldShowWeeklyGreeting -Enabled $true -UtcNow $t0 -StateDirectoryOverride $tmpDir) 'Greeting shows on first open of ISO week'
    Mark-WeeklyGreetingShown -UtcNow $t0 -StateDirectoryOverride $tmpDir
    Assert-True (-not (Test-ShouldShowWeeklyGreeting -Enabled $true -UtcNow $t0 -StateDirectoryOverride $tmpDir)) 'Greeting suppressed on repeat opens in same ISO week'
    Assert-True (Test-ShouldShowWeeklyGreeting -Enabled $true -UtcNow ($t0.AddDays(7)) -StateDirectoryOverride $tmpDir) 'Greeting re-appears next ISO week'
    Assert-True (-not (Test-ShouldShowWeeklyGreeting -Enabled $false -UtcNow ($t0.AddDays(7)) -StateDirectoryOverride $tmpDir)) 'Greeting respects opt-out toggle'

    # 6. Rolling 90-day bucket pruning + zero PII check
    for ($d = 1; $d -le 105; $d++) {
        Add-UsageTransferBytes -UploadedBytes 1024 -UtcNow ($t0.AddDays(-$d)) -StateDirectoryOverride $tmpDir
    }
    Update-UsageStorageMetrics -VerifiedBackedUpBytes 536870912 -MountedCapacityBytes 1099511627776 -DuplicatesSavedBytes 104857600 -CacheReclaimedBytes 268435456 -StateDirectoryOverride $tmpDir
    $null = Save-UsageLedger -StateDirectoryOverride $tmpDir -Force -UtcNow $t0
    $rawJson = [System.IO.File]::ReadAllText((Get-UsageLedgerPath -StateDirectoryOverride $tmpDir))
    Assert-True ($rawJson -notmatch '@|C:\\|fileName|token|cookie') 'Ledger JSON stores numeric metrics only (zero PII/paths)'
    $null = Initialize-UsageLedger -StateDirectoryOverride $tmpDir -ForceReload
    Assert-True ($script:UsageLedgerState.DailyBuckets.Count -le 90) "Daily buckets pruned to <= 90 (got $($script:UsageLedgerState.DailyBuckets.Count))"

    # 7. Reset deletes ledger cleanly
    Reset-UsageLedger -StateDirectoryOverride $tmpDir
    Assert-True (-not (Test-Path -LiteralPath (Get-UsageLedgerPath -StateDirectoryOverride $tmpDir))) 'Reset deletes local ledger file cleanly'
    $resetSnap = Get-UsageWeeklySnapshot -UtcNow $t0 -StateDirectoryOverride $tmpDir
    Assert-True ($resetSnap.LifetimeTotalBytes -eq 0) 'Reset clears lifetime totals'

    Write-Output "  [PASS] UsageLedgerService suite passed ($passed assertions)."
} finally {
    if (Test-Path -LiteralPath $tmpDir) { Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue }
}
