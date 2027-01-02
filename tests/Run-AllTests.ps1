[CmdletBinding()]
param(
    [string[]]$Filter = @(),
    [switch]$InProcess
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Write-Output '============================================'
Write-Output 'NS Cloud Drive - Automated Test Suite'
Write-Output '============================================'

$repoRoot = Split-Path -Parent $PSScriptRoot

# Guarantee automated test runs never emit live anonymous telemetry pings.
$env:NSCD_NO_TELEMETRY = '1'
$env:DO_NOT_TRACK = '1'

$testScripts = @(
    (Join-Path $PSScriptRoot 'Test-ConnectionState.ps1'),
    (Join-Path $PSScriptRoot 'Test-BackgroundOperationManager.ps1'),
    (Join-Path $PSScriptRoot 'Test-StartupAutoMountTimer.ps1'),
    (Join-Path $PSScriptRoot 'Test-LiquidGlassTheme.ps1'),
    (Join-Path $PSScriptRoot 'Test-LogsPage.ps1'),
    (Join-Path $PSScriptRoot 'Test-ProviderContracts.ps1'),
    (Join-Path $PSScriptRoot 'Test-SecurityAudit.ps1'),
    (Join-Path $PSScriptRoot 'Test-GoogleAccountCreationRecovery.ps1'),
    (Join-Path $PSScriptRoot 'Test-AnalyticsPage.ps1'),
    (Join-Path $PSScriptRoot 'Test-TeraBoxProvider.ps1'),
    (Join-Path $PSScriptRoot 'Test-TeraBoxBridgeManager.ps1'),
    (Join-Path $PSScriptRoot 'Test-TeraBoxBridgeE2E.ps1'),
    (Join-Path $PSScriptRoot 'Test-GoogleDriveProvider.ps1'),
    (Join-Path $PSScriptRoot 'Test-VpsProvider.ps1'),
    (Join-Path $PSScriptRoot 'Test-ProtonDriveProvider.ps1'),
    (Join-Path $PSScriptRoot 'Test-MegaProvider.ps1'),
    (Join-Path $PSScriptRoot 'Test-S3Provider.ps1'),
    (Join-Path $PSScriptRoot 'Test-AgentWebhookServer.ps1'),
    (Join-Path $PSScriptRoot 'Test-AgentTransferBridge.ps1'),
    (Join-Path $PSScriptRoot 'Test-SyncPairManager.ps1'),
    (Join-Path $PSScriptRoot 'Test-CloudDeduplicationService.ps1'),
    (Join-Path $PSScriptRoot 'Test-PostRestartDropDeduplication.ps1'),
    (Join-Path $PSScriptRoot 'Test-InteractiveAppButtons.ps1'),
    (Join-Path $PSScriptRoot 'Test-VirtualDriveManager.ps1'),
    (Join-Path $PSScriptRoot 'Test-SettingsManager.ps1'),
    (Join-Path $PSScriptRoot 'Test-UsageTelemetry.ps1'),
    (Join-Path $PSScriptRoot 'Test-UpdateChecker.ps1'),
    (Join-Path $PSScriptRoot 'Test-ThemeRegistry.ps1'),
    (Join-Path $PSScriptRoot 'Test-CompanionPairing.ps1'),
    (Join-Path $PSScriptRoot 'Test-AccountCreationSaveFlow.ps1'),
    (Join-Path $PSScriptRoot 'Test-VirtualDriveFilesystemVerification.ps1'),
    (Join-Path $PSScriptRoot 'Test-DesktopUIRegression.ps1'),
    (Join-Path $PSScriptRoot 'Test-DesktopHelpProviders.ps1'),
    (Join-Path $PSScriptRoot 'Test-EmbeddedBrowserWindow.ps1'),
    (Join-Path $PSScriptRoot 'Test-MultiAccountIsolation.ps1'),
    (Join-Path $PSScriptRoot 'Test-TeraBoxAccountIsolation.ps1'),
    (Join-Path $PSScriptRoot 'Test-MultiAccountLifecycle.ps1'),
    (Join-Path $PSScriptRoot 'Test-ExplorerIntegration.ps1'),
    (Join-Path $PSScriptRoot 'Test-ThemesAndAccountCustomization.ps1'),
    (Join-Path $PSScriptRoot 'Test-OptionsPage.ps1'),
    (Join-Path $PSScriptRoot 'Test-CloudTransferManager.ps1'),
    (Join-Path $PSScriptRoot 'Test-TransferTelemetryAndVerification.ps1'),
    (Join-Path $PSScriptRoot 'Test-TransferBandwidthAndQueue.ps1'),
    (Join-Path $PSScriptRoot 'Test-TransferRecoveryAndProgression.ps1'),
    (Join-Path $PSScriptRoot 'Test-CacheManagement.ps1'),
    (Join-Path $PSScriptRoot 'Test-CacheUiOperationManager.ps1'),
    (Join-Path $PSScriptRoot 'Test-StagedCacheCleanupWorker.ps1'),
    (Join-Path $PSScriptRoot 'Test-MountIsolationAndAnalyticsDormancy.ps1'),
    (Join-Path $PSScriptRoot 'Test-StartupBehavior.ps1'),
    (Join-Path $PSScriptRoot 'Test-EndToEndAcceptance.ps1'),
    (Join-Path $PSScriptRoot 'Test-WriteAndUploadVerification.ps1'),
    (Join-Path $PSScriptRoot 'Test-TeraBoxStreamingAndMaintenance.ps1'),
    (Join-Path $PSScriptRoot 'Test-OrphanedVfsCacheReconciliation.ps1'),
    (Join-Path $PSScriptRoot 'Test-StagedVfsQueueAdoption.ps1'),
    (Join-Path $PSScriptRoot 'Test-TransferAdoptionToWorkerE2E.ps1'),
    (Join-Path $PSScriptRoot 'Test-TransferDirectionAndIdentity.ps1'),
    (Join-Path $PSScriptRoot 'Test-MountOwnershipSafety.ps1'),
    (Join-Path $PSScriptRoot 'Test-OrderedDictionaryAccountTransfer.ps1'),
    (Join-Path $PSScriptRoot 'Test-EmptyPendingUploadsSummary.ps1'),
    (Join-Path $PSScriptRoot 'Test-CliTransferDestPath.ps1'),
    (Join-Path $PSScriptRoot '..\scripts\Test-RcloneConfigPassword.ps1')
)

if ($Filter -and $Filter.Count -gt 0) {
    $testScripts = @(
        $testScripts | Where-Object {
            $leaf = Split-Path $_ -Leaf
            $matched = $false
            foreach ($pattern in $Filter) {
                if ($leaf -like "*$pattern*") {
                    $matched = $true
                    break
                }
            }
            $matched
        }
    )
    if ($testScripts.Count -eq 0) {
        throw "No test scripts matched filter: $($Filter -join ', ')"
    }
}

function Get-TestRunnerPowerShellExecutable {
    $currentProc = Get-Process -Id $PID -ErrorAction SilentlyContinue
    if ($currentProc -and $currentProc.PSObject.Properties['Path'] -and -not [string]::IsNullOrWhiteSpace($currentProc.Path) -and (Test-Path -LiteralPath $currentProc.Path -PathType Leaf)) {
        return $currentProc.Path
    }
    if ($PSVersionTable.PSVersion.Major -le 5) {
        return 'powershell.exe'
    }
    return 'pwsh'
}

function Invoke-IsolatedTestScript {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ScriptPath,
        [Parameter(Mandatory = $true)]
        [string]$PowerShellExe,
        [Parameter(Mandatory = $true)]
        [string]$TempRoot,
        [Parameter(Mandatory = $true)]
        [int]$Index
    )

    $isUnix = ([System.Environment]::OSVersion.Platform -eq [System.PlatformID]::Unix)
    $psArgs = @('-NoProfile', '-NonInteractive')
    if (-not $isUnix) {
        $psArgs += @('-ExecutionPolicy', 'Bypass')
    }
    $psArgs += @('-File', $ScriptPath)

    $testTempDir = Join-Path $TempRoot ("t$Index")
    [void](New-Item -ItemType Directory -Path $testTempDir -Force)

    $origTemp = $env:TEMP
    $origTmp = $env:TMP
    $origTmpDir = $env:TMPDIR
    $hasNativePref = Test-Path -Path 'Variable:\PSNativeCommandUseErrorActionPreference'
    $origNativePref = if ($hasNativePref) { $PSNativeCommandUseErrorActionPreference } else { $false }
    $origErrorAction = $ErrorActionPreference

    try {
        $env:TEMP = $testTempDir
        $env:TMP = $testTempDir
        if ($isUnix) {
            $env:TMPDIR = $testTempDir
        }
        if ($hasNativePref) {
            $PSNativeCommandUseErrorActionPreference = $false
        }
        $ErrorActionPreference = 'Continue'
        $global:LASTEXITCODE = 0
        & $PowerShellExe @psArgs 2>&1 | ForEach-Object {
            if ($_ -is [System.Management.Automation.ErrorRecord]) {
                $_.ToString()
            } else {
                $_
            }
        } | Out-Host
        $exitCode = if ($null -ne $LASTEXITCODE) { [int]$LASTEXITCODE } else { 0 }
        return [ordered]@{
            ExitCode = $exitCode
            ErrorMessage = $(if ($exitCode -ne 0) { "Exited with code $exitCode" } else { $null })
        }
    } catch {
        $exitCode = if ($null -ne $LASTEXITCODE -and [int]$LASTEXITCODE -ne 0) { [int]$LASTEXITCODE } else { 1 }
        return [ordered]@{
            ExitCode = $exitCode
            ErrorMessage = $_.Exception.Message
        }
    } finally {
        $ErrorActionPreference = $origErrorAction
        if ($hasNativePref) {
            $PSNativeCommandUseErrorActionPreference = $origNativePref
        }
        $env:TEMP = $origTemp
        $env:TMP = $origTmp
        $env:TMPDIR = $origTmpDir
        try {
            if (Test-Path -LiteralPath $testTempDir) {
                Remove-Item -LiteralPath $testTempDir -Recurse -Force -ErrorAction SilentlyContinue
            }
        } catch { }
    }
}

$passed = 0
$failed = 0
$failedTests = [System.Collections.Generic.List[string]]::new()
$psExe = Get-TestRunnerPowerShellExecutable
$runnerTempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("nscd_suite_" + [Guid]::NewGuid().ToString('N').Substring(0, 8))
$origLocation = Get-Location

try {
    [void](New-Item -ItemType Directory -Path $runnerTempRoot -Force)
    Set-Location -LiteralPath $repoRoot

    $index = 0
    foreach ($script in $testScripts) {
        $index++
        $scriptName = Split-Path $script -Leaf
        Write-Output "`n[RUNNING] $scriptName"

        if (-not (Test-Path -LiteralPath $script -PathType Leaf)) {
            $failed++
            $missingMsg = "${scriptName}: Test script not found at '$script'"
            [void]$failedTests.Add($missingMsg)
            Write-Output "[FAILED]  $missingMsg"
            continue
        }

        if ($InProcess) {
            try {
                $global:LASTEXITCODE = 0
                & $script
                $inProcExitCode = if ($null -ne $LASTEXITCODE) { [int]$LASTEXITCODE } else { 0 }
                if ($inProcExitCode -ne 0) {
                    $failed++
                    $msg = "${scriptName}: Exited with code $inProcExitCode"
                    [void]$failedTests.Add($msg)
                    Write-Output "[FAILED]  $msg"
                } else {
                    $passed++
                    Write-Output "[PASSED]  $scriptName"
                }
            } catch {
                $failed++
                $msg = "${scriptName}: $($_.Exception.Message)"
                [void]$failedTests.Add($msg)
                Write-Output "[FAILED]  $msg"
            } finally {
                Set-Location -LiteralPath $repoRoot
            }
        } else {
            $result = Invoke-IsolatedTestScript -ScriptPath $script -PowerShellExe $psExe -TempRoot $runnerTempRoot -Index $index
            if ($result.ExitCode -eq 0) {
                $passed++
                Write-Output "[PASSED]  $scriptName"
            } else {
                $failed++
                $msg = "${scriptName}: $($result.ErrorMessage)"
                [void]$failedTests.Add($msg)
                Write-Output "[FAILED]  $msg"
            }
        }
    }
} finally {
    Set-Location -LiteralPath $origLocation
    try {
        if (Test-Path -LiteralPath $runnerTempRoot) {
            Remove-Item -LiteralPath $runnerTempRoot -Recurse -Force -ErrorAction SilentlyContinue
        }
    } catch { }
}

Write-Output "`n============================================"
Write-Output "Test Results: $passed Passed, $failed Failed"
if ($failed -gt 0) {
    Write-Output 'Failed Tests:'
    foreach ($failedEntry in $failedTests) {
        Write-Output "  - $failedEntry"
    }
}
Write-Output '============================================'

if ($failed -gt 0) {
    exit 1
}
