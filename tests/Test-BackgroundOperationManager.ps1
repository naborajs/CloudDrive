Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot '..\src\services\BackgroundOperationManager.ps1')

Write-Output 'Testing BackgroundOperationManager...'

$worker = Start-NSBackgroundOperation -ScriptBlock {
    param([int]$DelayMilliseconds)
    Start-Sleep -Milliseconds $DelayMilliseconds
    'background-result'
} -ArgumentList 300

if (Test-NSBackgroundOperationCompleted $worker) {
    Stop-NSBackgroundOperation $worker
    throw 'A delayed worker must not complete synchronously.'
}

$waitClock = [System.Diagnostics.Stopwatch]::StartNew()
while (-not (Test-NSBackgroundOperationCompleted $worker) -and $waitClock.Elapsed.TotalSeconds -lt 5) {
    Start-Sleep -Milliseconds 25
}
$waitClock.Stop()
if (-not (Test-NSBackgroundOperationCompleted $worker)) {
    Stop-NSBackgroundOperation $worker
    throw 'The background worker did not complete within the test bound.'
}

$result = Complete-NSBackgroundOperation $worker
if ($result.HadErrors -or $result.Output.Count -ne 1 -or $result.Output[0] -ne 'background-result') {
    throw 'The completed background worker returned an unexpected result.'
}
Write-Output '  [PASS] Nonblocking execution and result collection verified'

$failedWorker = Start-NSBackgroundOperation -ScriptBlock { throw 'synthetic-worker-error' }
if (-not $failedWorker.Handle.AsyncWaitHandle.WaitOne(5000)) {
    Stop-NSBackgroundOperation $failedWorker
    throw 'The synthetic failing worker did not complete within the test bound.'
}
$failedResult = Complete-NSBackgroundOperation $failedWorker
if (-not $failedResult.HadErrors -or $failedResult.Errors.Count -eq 0) {
    throw 'Terminating worker errors must be returned to the caller.'
}
Write-Output '  [PASS] Terminating error capture verified'

$stoppableWorker = Start-NSBackgroundOperation -ScriptBlock {
    while ($true) { Start-Sleep -Milliseconds 50 }
}
Stop-NSBackgroundOperation $stoppableWorker
Write-Output '  [PASS] Worker cancellation verified'

# Verify bounded RunspacePool reuse & clean variable/StrictMode isolation
$dirtyWorker = Start-NSBackgroundOperation -ScriptBlock {
    Set-StrictMode -Version Latest
    $global:ErrorActionPreference = 'Stop'
    $script:LeakedScriptVar = 'dirty-value'
    $global:LeakedGlobalVar = 12345
    function global:Invoke-LeakedHelper { 'leaked' }
    'dirty-done'
}
if (-not $dirtyWorker.Handle.AsyncWaitHandle.WaitOne(5000)) {
    Stop-NSBackgroundOperation $dirtyWorker
    throw 'The dirty isolation test worker did not complete within the test bound.'
}
$dirtyResult = Complete-NSBackgroundOperation $dirtyWorker
if ($dirtyResult.HadErrors -or $dirtyResult.Output[0] -ne 'dirty-done') {
    throw 'Dirty isolation test worker failed unexpectedly.'
}

$cleanWorker = Start-NSBackgroundOperation -ScriptBlock {
    $leakedScript = Test-Path variable:script:LeakedScriptVar
    $leakedGlobal = Test-Path variable:global:LeakedGlobalVar
    $leakedFunc = [bool](Get-Command Invoke-LeakedHelper -ErrorAction SilentlyContinue)
    $probeObj = [pscustomobject]@{ Name = 'ok' }
    $missingProp = $probeObj.NonExistentProperty # Throws if StrictMode leaked
    [pscustomobject]@{
        LeakedScript = $leakedScript
        LeakedGlobal = $leakedGlobal
        LeakedFunc = $leakedFunc
        ErrorPref = $ErrorActionPreference
        MissingProp = $missingProp
    }
}
if (-not $cleanWorker.Handle.AsyncWaitHandle.WaitOne(5000)) {
    Stop-NSBackgroundOperation $cleanWorker
    throw 'The clean isolation verification worker did not complete within the test bound.'
}
$cleanResult = Complete-NSBackgroundOperation $cleanWorker
if ($cleanResult.HadErrors -or $cleanResult.Output.Count -eq 0) {
    throw 'Clean isolation verification worker failed.'
}
$iso = $cleanResult.Output[-1]
if ($iso.LeakedScript -or $iso.LeakedGlobal -or $iso.LeakedFunc -or $iso.ErrorPref -ne 'Continue') {
    throw "RunspacePool leaked state across invocations: LeakedScript=$($iso.LeakedScript), LeakedGlobal=$($iso.LeakedGlobal), LeakedFunc=$($iso.LeakedFunc), ErrorPref=$($iso.ErrorPref)"
}
if ($dirtyWorker.RunspacePool.InstanceId -ne $cleanWorker.RunspacePool.InstanceId -or
    $cleanWorker.RunspacePool.GetMinRunspaces() -ne 1 -or
    $cleanWorker.RunspacePool.GetMaxRunspaces() -ne 4) {
    throw 'Expected bounded reusable RunspacePool (Min=1, Max=4) shared across invocations.'
}
Write-Output '  [PASS] Bounded RunspacePool reuse and variable/StrictMode isolation verified'

# Verify 4 concurrent workers complete cleanly inside the bounded pool
$concurrentWorkers = @()
for ($ci = 1; $ci -le 4; $ci++) {
    $concurrentWorkers += Start-NSBackgroundOperation -ArgumentList $ci -ScriptBlock {
        param([int]$id)
        Start-Sleep -Milliseconds 100
        return ($id * 10)
    }
}
$sum = 0
foreach ($cw in $concurrentWorkers) {
    if (-not $cw.Handle.AsyncWaitHandle.WaitOne(8000)) {
        Stop-NSBackgroundOperation $cw
        throw 'Concurrent pooled worker timed out.'
    }
    $cr = Complete-NSBackgroundOperation $cw
    if ($cr.HadErrors -or $cr.Output.Count -eq 0) {
        throw 'Concurrent pooled worker returned errors.'
    }
    $sum += [int]$cr.Output[-1]
}
if ($sum -ne 100) {
    throw "Expected concurrent pooled workers sum=100, got $sum"
}
Write-Output '  [PASS] Concurrent execution inside bounded RunspacePool verified'

Close-NSBackgroundRunspacePool
Write-Output 'All BackgroundOperationManager tests passed.'
