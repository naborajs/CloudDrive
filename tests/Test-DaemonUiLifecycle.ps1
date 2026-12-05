# Test-DaemonUiLifecycle.ps1
# Verifies Phase 3B C# 24/7 daemon isolation, IPC, webhook, DPAPI session
# compatibility, headless recovery/stop modes, and NSCloudDrive.ps1 idle/lifecycle contracts.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Assert-True([bool]$Condition, [string]$Message) {
    if (-not $Condition) {
        Write-Output "  [FAIL] $Message"
        throw $Message
    }
    Write-Output "  [PASS] $Message"
}

$repoRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$exePath = Join-Path $repoRoot 'NSCloudDrive.exe'
$mainScript = Join-Path $repoRoot 'src\NSCloudDrive.ps1'

Write-Output '=== Testing Phase 3B C# Daemon & UI Lifecycle ==='

# 1. Compiled executable check
Assert-True (Test-Path -LiteralPath $exePath -PathType Leaf) 'NSCloudDrive.exe exists at repo root'

# 2. Static & AST contract checks on src/NSCloudDrive.ps1
$bytes = [System.IO.File]::ReadAllBytes($mainScript)
$nonAscii = @($bytes | Where-Object { $_ -gt 127 }).Count
Assert-True ($nonAscii -eq 0) 'NSCloudDrive.ps1 is 100% 7-bit ASCII compliant'

$parseErrors = $null
[void][System.Management.Automation.Language.Parser]::ParseFile($mainScript, [ref]$null, [ref]$parseErrors)
Assert-True (@($parseErrors).Count -eq 0) 'NSCloudDrive.ps1 parses with zero syntax errors'

$nsContent = [System.IO.File]::ReadAllText($mainScript, [System.Text.Encoding]::UTF8)
Assert-True ($nsContent -match '\[switch\]\$DaemonControlled') 'NSCloudDrive.ps1 declares -DaemonControlled parameter'
Assert-True ($nsContent -match 'function\s+Test-HasActiveTransferBatchJobs') 'NSCloudDrive.ps1 defines Test-HasActiveTransferBatchJobs'
Assert-True ($nsContent -match 'function\s+Stop-NSUiBackgroundWorkersAndPool') 'NSCloudDrive.ps1 defines Stop-NSUiBackgroundWorkersAndPool'
Assert-True ($nsContent -match 'function\s+Invoke-DaemonControlledUiExit') 'NSCloudDrive.ps1 defines Invoke-DaemonControlledUiExit'
Assert-True ($nsContent -match 'function\s+Stop-NSUiBackgroundWorkersAndPool[\s\S]*?Close-NSBackgroundRunspacePool') 'Stop-NSUiBackgroundWorkersAndPool closes the background runspace pool'
Assert-True ($nsContent -match 'function\s+Invoke-DaemonControlledUiExit[\s\S]*?Stop-NSUiBackgroundWorkersAndPool') 'Invoke-DaemonControlledUiExit stops background workers and closes runspace pool'
Assert-True ($nsContent -match 'function\s+Show-AndRestoreMainWindow\s*\{\s*if\s*\(\$script:IsExiting\)\s*\{\s*return\s*\}') 'Show-AndRestoreMainWindow guards against restoring while exiting'
Assert-True ($nsContent -match 'function\s+Get-CachedBrush') 'NSCloudDrive.ps1 defines Get-CachedBrush'
Assert-True ($nsContent -match 'GC\]::Collect\(2,\s*\[System\.GCCollectionMode\]::Optimized,\s*\$true,\s*\$true\)') 'NSCloudDrive.ps1 triggers Gen2 optimized GC before working-set trim on Hide/Exit'
Assert-True ($nsContent -match 'Test-VirtualDriveSharedDaemonHealth' -and $nsContent -match 'Restore-VirtualDriveSharedDaemonMounts') 'Invoke-AutoReconnectWatchdog integrates shared rcd health and restore helpers'
Assert-True ($nsContent -notmatch 'Test-TeraBoxBackendSession\s*\r?\n' -and $nsContent -notmatch 'Get-TeraBoxRcloneEnvironment\s*\r?\n') 'Legacy TeraBox calls pass -AccountId explicitly'

$programCsPath = Join-Path $repoRoot 'src\launcher\Program.cs'
$programCsText = [System.IO.File]::ReadAllText($programCsPath, [System.Text.Encoding]::UTF8)
Assert-True ($programCsText -notmatch '\$tbStatus\.IsRunning') 'Program.cs RunRecoverMounts does not access non-existent $tbStatus.IsRunning under StrictMode'
Assert-True ($programCsText -match '\$tbStatus -is \[System\.Collections\.IDictionary\] -and \[bool\]\$tbStatus\[''Success''\]') 'Program.cs RunRecoverMounts checks IDictionary Success key safely'
Assert-True ($programCsText -match 'if \(File\.Exists\(portFile\) && File\.Exists\(keyFile\)\)[\s\S]*?/\.cloudplayx/daemon/health[\s\S]*?Process\.GetProcessesByName\("NSCloudDrive\.TeraBoxBridge"\)') 'Program.cs IsTeraBoxBridgeHealthy probes daemon health endpoint before trusting process presence'
Assert-True ($programCsText -match 'ctx\.Response\.Close\(\)') 'Program.cs DaemonWebhookServer ListenLoop closes ctx.Response in exception handler'
Assert-True ($programCsText -match 'int uiExitCode = RunSingleUiInstance\(scriptPath, baseDir, args\);\s*Environment\.Exit\(uiExitCode\);') 'Program.cs --ui calls Environment.Exit(uiExitCode) after RunSingleUiInstance'
Assert-True ($programCsText -match 'DisposeRunspaceWithTimeout\(ps, rs, 1500\)') 'Program.cs uses bounded DisposeRunspaceWithTimeout in RunUiInProcess and RunStopMounts'
Assert-True ($programCsText -match 'EnsureOwnedMountsAndBridgeStopped\(preSession, preBridgePid\)') 'Program.cs RunStopMounts and RequestDaemonShutdown enforce bounded fallback cleanup'
Assert-True ($programCsText -match 'TryActivateExistingWindow\(') 'Program.cs OpenOrFocusUi checks TryActivateExistingWindow before deciding whether to relaunch'
Assert-True ($programCsText -match 'KeepAliveCloudConnections\(') 'Program.cs WatchdogLoop continuously keeps cloud connections warm via KeepAliveCloudConnections'
Assert-True ($programCsText -match 'operations/about' -and $programCsText -match 'vfs/refresh') 'Program.cs keep-alive probes operations/about and refreshes Google Drive vfs/refresh tree'
Assert-True ($programCsText -match 'Invoke-ShutdownCacheCleanup') 'Program.cs RunStopMounts runs Invoke-ShutdownCacheCleanup before daemon teardown'

# 3. Check whether an existing daemon or webhook listener is already running on host
$existingDaemonMutex = $null
$daemonAlreadyActive = [System.Threading.Mutex]::TryOpenExisting('Local\NSCloudDrive_DaemonMutex', [ref]$existingDaemonMutex)
if ($existingDaemonMutex) { $existingDaemonMutex.Close() }

$port5998InUse = $false
try {
    $probe = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 5998)
    $probe.Start()
    $probe.Stop()
} catch {
    $port5998InUse = $true
}

$origLocalAppData = $env:LOCALAPPDATA
$origAppData = $env:APPDATA
$sandboxDir = Join-Path $env:TEMP ("nscd_daemon_test_" + [Guid]::NewGuid().ToString('N'))
[void][System.IO.Directory]::CreateDirectory($sandboxDir)
$sandboxConfigDir = Join-Path $sandboxDir 'NSCloudDrive\config'
$sandboxCacheDir = Join-Path $sandboxDir 'CloudCache'
[void][System.IO.Directory]::CreateDirectory($sandboxConfigDir)
[void][System.IO.Directory]::CreateDirectory($sandboxCacheDir)
@{ AutoMountDrives = $false; CacheDirectory = $sandboxCacheDir } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $sandboxConfigDir 'settings.json') -Encoding UTF8
'[]' | Set-Content -LiteralPath (Join-Path $sandboxConfigDir 'accounts.json') -Encoding UTF8

$testExe = $exePath
$stagedAppDir = $null
if ($env:NSCD_TEST_EXE -and (Test-Path -LiteralPath $env:NSCD_TEST_EXE -PathType Leaf)) {
    $stagedAppDir = Join-Path $sandboxDir 'staged_app'
    [void][System.IO.Directory]::CreateDirectory($stagedAppDir)
    Copy-Item -LiteralPath $env:NSCD_TEST_EXE -Destination (Join-Path $stagedAppDir 'NSCloudDrive.exe') -Force
    foreach ($sub in @('src', 'assets', 'scripts')) {
        $srcTarget = Join-Path $repoRoot $sub
        if (Test-Path -LiteralPath $srcTarget) {
            cmd /c mklink /J (Join-Path $stagedAppDir $sub) $srcTarget | Out-Null
        }
    }
    $testExe = Join-Path $stagedAppDir 'NSCloudDrive.exe'
}
$testExeDir = Split-Path -Parent $testExe

$daemonProc = $null
$uiTestProc = $null
try {
    $env:LOCALAPPDATA = $sandboxDir
    $env:APPDATA = $sandboxDir

    if (-not $daemonAlreadyActive) {
        # Start pure C# daemon in sandboxed LOCALAPPDATA
        $psi = [System.Diagnostics.ProcessStartInfo]::new()
        $psi.FileName = $testExe
        $psi.Arguments = '--daemon --no-watchdog'
        $psi.WorkingDirectory = $testExeDir
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        $daemonProc = [System.Diagnostics.Process]::Start($psi)
        Assert-True ($null -ne $daemonProc) 'Daemon process started successfully'

        # Wait up to 5s for DaemonReady event
        $ready = $false
        for ($i = 0; $i -lt 50; $i++) {
            try {
                $re = [System.Threading.EventWaitHandle]::OpenExisting('Local\NSCloudDrive_DaemonReady_Event')
                if ($re.WaitOne(100)) {
                    $ready = $true
                    $re.Dispose()
                    break
                }
                $re.Dispose()
            } catch {
                Start-Sleep -Milliseconds 100
            }
        }
        Assert-True $ready 'Daemon signaled Local\NSCloudDrive_DaemonReady_Event'

        # Verify pure C# daemon NEVER loads System.Management.Automation.dll
        $daemonProc.Refresh()
        $loadedModuleNames = @($daemonProc.Modules | ForEach-Object { [string]$_.ModuleName })
        $hasAutomation = @($loadedModuleNames | Where-Object { $_ -match 'System\.Management\.Automation' }).Count -gt 0
        Assert-True (-not $hasAutomation) '24/7 daemon process does NOT load System.Management.Automation.dll'
        $wsMb = [Math]::Round($daemonProc.WorkingSet64 / 1MB, 1)
        Write-Output "  [INFO] Pure C# daemon WorkingSet = $wsMb MB ($($loadedModuleNames.Count) modules)"

        if (-not $port5998InUse) {
            $healthResp = Invoke-RestMethod -Uri 'http://127.0.0.1:5998/health' -Method Get -TimeoutSec 3
            Assert-True ([bool]$healthResp.success -and $healthResp.status -eq 'online') 'Daemon C# AgentWebhookServer responds on /health'

            $notifyResp = Invoke-RestMethod -Uri 'http://127.0.0.1:5998/agent-notify' -Method Post -ContentType 'application/json' -Body '{"event":"daemon_test","message":"Hello from test"}' -TimeoutSec 3
            Assert-True ([bool]$notifyResp.success -and $notifyResp.status -eq 'received') 'Daemon C# AgentWebhookServer accepts /agent-notify'

            $jsonlPath = Join-Path $sandboxDir 'NSCloudDrive\state\agent-notifications.jsonl'
            Assert-True (Test-Path -LiteralPath $jsonlPath -PathType Leaf) 'Daemon wrote agent-notifications.jsonl'
            $jsonlText = [System.IO.File]::ReadAllText($jsonlPath)
            Assert-True ($jsonlText -match 'daemon_test') 'agent-notifications.jsonl contains posted event'
        } else {
            Write-Output '  [SKIP] Port 5998 already bound on host; skipping live webhook HTTP bind assertions'
        }

        # Signal daemon shutdown via Local\NSCloudDrive_DaemonExit_Event
        $exitEvt = [System.Threading.EventWaitHandle]::OpenExisting('Local\NSCloudDrive_DaemonExit_Event')
        [void]$exitEvt.Set()
        $exitEvt.Dispose()

        $exited = $daemonProc.WaitForExit(6000)
        Assert-True $exited 'Daemon exited cleanly within 6s on DaemonExit event'
        Assert-True ($daemonProc.ExitCode -eq 0) "Daemon exited with code 0 (actual: $($daemonProc.ExitCode))"
        $daemonProc = $null

        # Verify --daemon --bootstrap-minimized auto-exits --ui and subsequent OpenUi works
        $existingUiM = $null
        $uiMutexBusy = [System.Threading.Mutex]::TryOpenExisting('Local\NSCloudDrive_UiMutex', [ref]$existingUiM)
        if ($existingUiM) { $existingUiM.Close() }
        if (-not $uiMutexBusy) {
            $bootPsi = [System.Diagnostics.ProcessStartInfo]::new()
            $bootPsi.FileName = $testExe
            $bootPsi.Arguments = '--daemon --bootstrap-minimized --no-watchdog --no-webhook'
            $bootPsi.WorkingDirectory = $testExeDir
            $bootPsi.UseShellExecute = $false
            $bootPsi.CreateNoWindow = $true
            $daemonProc = [System.Diagnostics.Process]::Start($bootPsi)
            Assert-True ($null -ne $daemonProc) 'Bootstrap-minimized daemon started'

            $bootReady = $false
            for ($i = 0; $i -lt 50; $i++) {
                try {
                    $re = [System.Threading.EventWaitHandle]::OpenExisting('Local\NSCloudDrive_DaemonReady_Event')
                    if ($re.WaitOne(100)) { $bootReady = $true; $re.Dispose(); break }
                    $re.Dispose()
                } catch { Start-Sleep -Milliseconds 100 }
            }
            Assert-True $bootReady 'Bootstrap-minimized daemon signaled ready'

            # Wait for --ui -Minimized -DaemonControlled to run and exit cleanly
            $uiSawActive = $false
            $uiExitedCleanly = $false
            $swBoot = [System.Diagnostics.Stopwatch]::StartNew()
            while ($swBoot.ElapsedMilliseconds -lt 20000) {
                $m = $null
                $held = [System.Threading.Mutex]::TryOpenExisting('Local\NSCloudDrive_UiMutex', [ref]$m)
                if ($m) { $m.Close() }
                if ($held) {
                    $uiSawActive = $true
                } elseif ($uiSawActive) {
                    $uiExitedCleanly = $true
                    break
                }
                Start-Sleep -Milliseconds 150
            }
            Assert-True $uiExitedCleanly 'Bootstrap --ui -Minimized -DaemonControlled exited cleanly and released UiMutex'

            # Signal DaemonOpenUiEvent (OpenOrFocusUi) and verify fresh --ui starts cleanly
            $openEvt = [System.Threading.EventWaitHandle]::OpenExisting('Local\NSCloudDrive_DaemonOpenUi_Event')
            [void]$openEvt.Set()
            $openEvt.Dispose()

            $reopened = $false
            $swOpen = [System.Diagnostics.Stopwatch]::StartNew()
            while ($swOpen.ElapsedMilliseconds -lt 10000) {
                $m = $null
                $held = [System.Threading.Mutex]::TryOpenExisting('Local\NSCloudDrive_UiMutex', [ref]$m)
                if ($m) { $m.Close() }
                if ($held) { $reopened = $true; break }
                Start-Sleep -Milliseconds 100
            }
            Assert-True $reopened 'Subsequent DaemonOpenUiEvent launched fresh --ui cleanly'

            $exitEvt2 = [System.Threading.EventWaitHandle]::OpenExisting('Local\NSCloudDrive_DaemonExit_Event')
            [void]$exitEvt2.Set()
            $exitEvt2.Dispose()
            $bootExited = $daemonProc.WaitForExit(8000)
            Assert-True ($bootExited -and $daemonProc.ExitCode -eq 0) 'Bootstrap daemon and reopened --ui shut down cleanly'
            $daemonProc = $null
        }
    } else {
        Write-Output '  [SKIP] Local\NSCloudDrive_DaemonMutex already held on host; skipping live daemon spawn checks'
    }

    # 3b. Direct --ui -Minimized -DaemonControlled exit + subsequent OpenUi regression check
    $existingUiMutex = $null
    $uiAlreadyActive = [System.Threading.Mutex]::TryOpenExisting('Local\NSCloudDrive_UiMutex', [ref]$existingUiMutex)
    if ($existingUiMutex) { $existingUiMutex.Close() }
    if (-not $uiAlreadyActive) {
        $minUiPsi = [System.Diagnostics.ProcessStartInfo]::new()
        $minUiPsi.FileName = $testExe
        $minUiPsi.Arguments = '--ui -Minimized -DaemonControlled'
        $minUiPsi.WorkingDirectory = $testExeDir
        $minUiPsi.UseShellExecute = $false
        $minUiPsi.CreateNoWindow = $true
        $uiTestProc = [System.Diagnostics.Process]::Start($minUiPsi)
        $minUiExited = $uiTestProc.WaitForExit(20000)
        Assert-True ($minUiExited -and $uiTestProc.ExitCode -eq 0) "--ui -Minimized -DaemonControlled exits cleanly with code 0 (exited=$minUiExited)"
        $uiTestProc.Dispose()
        $uiTestProc = $null

        $postMinMutex = $null
        $stillHeld = [System.Threading.Mutex]::TryOpenExisting('Local\NSCloudDrive_UiMutex', [ref]$postMinMutex)
        if ($postMinMutex) { $postMinMutex.Close() }
        Assert-True (-not $stillHeld) 'Local\NSCloudDrive_UiMutex is released after minimized --ui exit'

        # Subsequent OpenUi (--ui -DaemonControlled) starts, exposes RestoreEvent/window, and closes to tray exit cleanly
        $openUiPsi = [System.Diagnostics.ProcessStartInfo]::new()
        $openUiPsi.FileName = $testExe
        $openUiPsi.Arguments = '--ui -DaemonControlled'
        $openUiPsi.WorkingDirectory = $testExeDir
        $openUiPsi.UseShellExecute = $false
        $openUiPsi.CreateNoWindow = $true
        $uiTestProc = [System.Diagnostics.Process]::Start($openUiPsi)
        $windowShown = $false
        $swWin = [System.Diagnostics.Stopwatch]::StartNew()
        while ($swWin.ElapsedMilliseconds -lt 15000) {
            if ($uiTestProc.HasExited) { break }
            $uiTestProc.Refresh()
            if ($uiTestProc.MainWindowHandle -ne [IntPtr]::Zero) {
                $windowShown = $true
                break
            }
            Start-Sleep -Milliseconds 150
        }
        Assert-True $windowShown 'Subsequent --ui -DaemonControlled opens main window cleanly'
        [void]$uiTestProc.CloseMainWindow()
        $closedCleanly = $uiTestProc.WaitForExit(10000)
        Assert-True ($closedCleanly -and $uiTestProc.ExitCode -eq 0) "Closing --ui -DaemonControlled to tray exits cleanly with code 0 (exited=$closedCleanly)"
        $uiTestProc.Dispose()
        $uiTestProc = $null
    } else {
        Write-Output '  [SKIP] Local\NSCloudDrive_UiMutex already held on host; skipping direct --ui exit regression check'
    }

    # 4. Headless --recover-mounts and --stop-mounts smoke check in sandbox
    $recoverPsi = [System.Diagnostics.ProcessStartInfo]::new()
    $recoverPsi.FileName = $testExe
    $recoverPsi.Arguments = '--recover-mounts'
    $recoverPsi.WorkingDirectory = $testExeDir
    $recoverPsi.UseShellExecute = $false
    $recoverPsi.CreateNoWindow = $true
    $recoverProc = [System.Diagnostics.Process]::Start($recoverPsi)
    Assert-True ($recoverProc.WaitForExit(20000) -and $recoverProc.ExitCode -eq 0) 'NSCloudDrive.exe --recover-mounts exits 0 with empty sandboxed session'

    $stopPsi = [System.Diagnostics.ProcessStartInfo]::new()
    $stopPsi.FileName = $testExe
    $stopPsi.Arguments = '--stop-mounts'
    $stopPsi.WorkingDirectory = $testExeDir
    $stopPsi.UseShellExecute = $false
    $stopPsi.CreateNoWindow = $true
    $stopProc = [System.Diagnostics.Process]::Start($stopPsi)
    Assert-True ($stopProc.WaitForExit(20000) -and $stopProc.ExitCode -eq 0) 'NSCloudDrive.exe --stop-mounts exits 0 cleanly'

    # 5. STA verification of hidden-window Update-AllUIState skip & Test-HasActiveTransferBatchJobs
    $staScript = @"
Set-StrictMode -Version Latest
`$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase
. '$($mainScript.Replace("'", "''"))'

# Simulate live hidden state: Update-AllUIState must skip UI rebuild
`$script:AppRunningLive = `$true
`$accountsStack.Children.Clear()
`$accountsStack.Children.Add((New-Label 'Sentinel' 11 '#FFFFFF' `$false)) | Out-Null
Update-AllUIState
if (`$accountsStack.Children.Count -ne 1 -or `$accountsStack.Children[0].Text -ne 'Sentinel') {
    throw 'Update-AllUIState rebuilt UI children while window was hidden under live mode'
}

# Verify Test-HasActiveTransferBatchJobs
`$script:CloudTransferQueue.Clear()
if (Test-HasActiveTransferBatchJobs) {
    throw 'Test-HasActiveTransferBatchJobs returned true for empty queue'
}
[void]`$script:CloudTransferQueue.Add(@{ QueueId = 'q1'; Status = 'Completed and remotely confirmed' })
if (Test-HasActiveTransferBatchJobs) {
    throw 'Test-HasActiveTransferBatchJobs returned true for completed job'
}
[void]`$script:CloudTransferQueue.Add(@{ QueueId = 'q2'; Status = 'Uploading' })
if (-not (Test-HasActiveTransferBatchJobs)) {
    throw 'Test-HasActiveTransferBatchJobs returned false for active Uploading job'
}
Write-Output 'STA_LIFECYCLE_OK'
"@
    $staOut = powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -Command $staScript 2>&1 | Out-String
    Assert-True ($staOut -match 'STA_LIFECYCLE_OK') "Hidden UI skip & Test-HasActiveTransferBatchJobs verified in STA: $staOut"

    Write-Output '=== ALL DAEMON & UI LIFECYCLE TESTS PASSED ==='
} finally {
    if ($uiTestProc -and -not $uiTestProc.HasExited) {
        try { $uiTestProc.Kill() } catch { }
        try { $uiTestProc.Dispose() } catch { }
    }
    if ($daemonProc -and -not $daemonProc.HasExited) {
        try { $daemonProc.Kill() } catch { }
        try { $daemonProc.Dispose() } catch { }
    }
    $env:LOCALAPPDATA = $origLocalAppData
    $env:APPDATA = $origAppData
    if ($stagedAppDir) {
        foreach ($sub in @('src', 'assets', 'scripts')) {
            $jPath = Join-Path $stagedAppDir $sub
            if (Test-Path -LiteralPath $jPath) { cmd /c rmdir $jPath 2>$null }
        }
    }
    Remove-Item -LiteralPath $sandboxDir -Recurse -Force -ErrorAction SilentlyContinue
}
