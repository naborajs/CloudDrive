Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:NSBackgroundPoolLock = [object]::new()
$script:NSBackgroundRunspacePool = $null
$script:NSBackgroundPoolMinRunspaces = 1
$script:NSBackgroundPoolMaxRunspaces = 4

$script:NSBackgroundIsolationWrapper = @'
param([string]$__nsCode, [object[]]$__nsArgs)
if ($null -eq $script:__nsBaselineVars) {
    $script:__nsBaselineVars = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($v in (Microsoft.PowerShell.Utility\Get-Variable -Scope Global)) {
        [void]$script:__nsBaselineVars.Add($v.Name)
    }
    [void]$script:__nsBaselineVars.Add('__nsBaselineVars')
    [void]$script:__nsBaselineVars.Add('__nsBaselineFuncs')
    $script:__nsBaselineFuncs = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($f in (Microsoft.PowerShell.Management\Get-ChildItem Function:\)) {
        [void]$script:__nsBaselineFuncs.Add($f.Name)
    }
}
$ErrorActionPreference = 'Continue'
Set-StrictMode -Off
try {
    $__sb = [scriptblock]::Create($__nsCode)
    if ($null -ne $__nsArgs -and $__nsArgs.Count -gt 0) {
        & $__sb @__nsArgs
    } else {
        & $__sb
    }
} finally {
    try { Set-StrictMode -Off } catch { }
    try { $global:ErrorActionPreference = 'Continue' } catch { }
    try {
        foreach ($v in @(Microsoft.PowerShell.Utility\Get-Variable -Scope Global)) {
            if (-not $script:__nsBaselineVars.Contains($v.Name)) {
                Microsoft.PowerShell.Utility\Remove-Variable -Name $v.Name -Scope Global -Force -ErrorAction SilentlyContinue
            }
        }
    } catch { }
    try {
        foreach ($f in @(Microsoft.PowerShell.Management\Get-ChildItem Function:\)) {
            if (-not $script:__nsBaselineFuncs.Contains($f.Name)) {
                Microsoft.PowerShell.Management\Remove-Item -LiteralPath ("Function:\" + $f.Name) -Force -ErrorAction SilentlyContinue
            }
        }
    } catch { }
}
'@

function Get-NSBackgroundRunspacePool {
    [CmdletBinding()]
    param()

    [System.Threading.Monitor]::Enter($script:NSBackgroundPoolLock)
    try {
        $needsCreate = ($null -eq $script:NSBackgroundRunspacePool)
        if (-not $needsCreate) {
            try {
                $state = $script:NSBackgroundRunspacePool.RunspacePoolStateInfo.State
                if ($state -eq [System.Management.Automation.Runspaces.RunspacePoolState]::Closed -or
                    $state -eq [System.Management.Automation.Runspaces.RunspacePoolState]::Closing -or
                    $state -eq [System.Management.Automation.Runspaces.RunspacePoolState]::Broken) {
                    try { $script:NSBackgroundRunspacePool.Dispose() } catch { }
                    $script:NSBackgroundRunspacePool = $null
                    $needsCreate = $true
                }
            } catch {
                $script:NSBackgroundRunspacePool = $null
                $needsCreate = $true
            }
        }

        if ($needsCreate) {
            $pool = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspacePool(
                $script:NSBackgroundPoolMinRunspaces,
                $script:NSBackgroundPoolMaxRunspaces
            )
            $pool.ApartmentState = [System.Threading.ApartmentState]::MTA
            $pool.ThreadOptions = [System.Management.Automation.Runspaces.PSThreadOptions]::ReuseThread
            $pool.CleanupInterval = [TimeSpan]::FromMinutes(2)
            $pool.Open()
            $script:NSBackgroundRunspacePool = $pool
        }

        return $script:NSBackgroundRunspacePool
    } finally {
        [System.Threading.Monitor]::Exit($script:NSBackgroundPoolLock)
    }
}

function Close-NSBackgroundRunspacePool {
    [CmdletBinding()]
    param()

    [System.Threading.Monitor]::Enter($script:NSBackgroundPoolLock)
    try {
        if ($null -ne $script:NSBackgroundRunspacePool) {
            try { $script:NSBackgroundRunspacePool.Close() } catch { }
            try { $script:NSBackgroundRunspacePool.Dispose() } catch { }
            $script:NSBackgroundRunspacePool = $null
        }
    } finally {
        [System.Threading.Monitor]::Exit($script:NSBackgroundPoolLock)
    }
}

function Start-NSBackgroundOperation(
    [Parameter(Mandatory = $true)]
    [scriptblock]$ScriptBlock,
    [object[]]$ArgumentList = @()
) {
    $pool = Get-NSBackgroundRunspacePool
    $powerShell = [System.Management.Automation.PowerShell]::Create()
    $powerShell.RunspacePool = $pool

    try {
        $argArray = if ($null -eq $ArgumentList) { @() } else { [object[]]$ArgumentList }
        [void]$powerShell.AddScript($script:NSBackgroundIsolationWrapper, $true)
        [void]$powerShell.AddArgument($ScriptBlock.ToString())
        [void]$powerShell.AddArgument($argArray)

        $handle = $powerShell.BeginInvoke()
        return [pscustomobject]@{
            PowerShell = $powerShell
            Runspace = $null
            RunspacePool = $pool
            Handle = $handle
            StartedAt = [DateTime]::UtcNow
        }
    } catch {
        $powerShell.Dispose()
        throw
    }
}

function Test-NSBackgroundOperationCompleted([object]$Operation) {
    return ($null -ne $Operation -and $null -ne $Operation.Handle -and $Operation.Handle.IsCompleted)
}

function Complete-NSBackgroundOperation([Parameter(Mandatory = $true)][object]$Operation) {
    if (-not (Test-NSBackgroundOperationCompleted $Operation)) {
        throw 'The background operation has not completed.'
    }

    try {
        $completionError = $null
        try {
            $output = $Operation.PowerShell.EndInvoke($Operation.Handle)
        } catch {
            $output = @()
            $completionError = $_
        }
        $errors = @($Operation.PowerShell.Streams.Error)
        if ($completionError) { $errors += $completionError }
        return [pscustomobject]@{
            Output = @($output)
            Errors = $errors
            HadErrors = [bool]($errors.Count -gt 0 -or $Operation.PowerShell.HadErrors -or $completionError)
            Duration = ([DateTime]::UtcNow - $Operation.StartedAt)
        }
    } finally {
        try { $Operation.PowerShell.Dispose() } catch { }
    }
}

function Stop-NSBackgroundOperation([object]$Operation) {
    if ($null -eq $Operation) { return }
    try {
        if (-not (Test-NSBackgroundOperationCompleted $Operation)) {
            $Operation.PowerShell.Stop()
        }
    } catch { }
    try { $Operation.PowerShell.Dispose() } catch { }
}
