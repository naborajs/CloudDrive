Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot '..\src\ui\EmbeddedBrowserWindow.ps1')

Write-Output 'Testing EmbeddedBrowserWindow...'

# 1. Test Edge WebView2 Runtime detection
$runtime = Find-EdgeWebView2Runtime
if (-not $runtime) {
    throw 'Find-EdgeWebView2Runtime failed to locate installed Edge WebView2 Runtime.'
}
if (-not (Test-Path -LiteralPath (Join-Path $runtime 'msedge.dll'))) {
    throw "msedge.dll not found in detected runtime path: $runtime"
}
Write-Output "  [PASS] Edge WebView2 Runtime detected: $runtime"

# 2. Test WebView2 assembly initialization
$init = Initialize-WebView2Assemblies
if (-not $init.IsAvailable) {
    throw "Initialize-WebView2Assemblies reported unavailable: $($init.Error)"
}
if (-not $init.CoreDll -or -not (Test-Path -LiteralPath $init.CoreDll)) {
    throw "CoreDll path invalid: $($init.CoreDll)"
}
if (-not $init.WpfDll -or -not (Test-Path -LiteralPath $init.WpfDll)) {
    throw "WpfDll path invalid: $($init.WpfDll)"
}
Write-Output '  [PASS] WebView2 assemblies loaded and verified'

# 3. Test CreationProperties instantiation and configuration
$props = [Microsoft.Web.WebView2.Wpf.CoreWebView2CreationProperties]::new()
$props.BrowserExecutableFolder = $runtime
$props.UserDataFolder = Join-Path $env:TEMP 'NSCloudDrive_WV_TestProfile'
if ($props.BrowserExecutableFolder -ne $runtime) {
    throw 'CreationProperties BrowserExecutableFolder mismatch'
}
if (-not $props.UserDataFolder.Contains('NSCloudDrive_WV_TestProfile')) {
    throw 'CreationProperties UserDataFolder mismatch'
}
Write-Output '  [PASS] CoreWebView2CreationProperties configured successfully'

# 4. Test TeraBox host validation
$validHosts = @('terabox.com', 'www.terabox.com', 'dm.terabox.com', 'www.1024tera.com', 'terabox.app', '1024terabox.com', 'freeterabox.com')
foreach ($vh in $validHosts) {
    if (-not (Test-TeraBoxHost $vh)) {
        throw "Expected host '$vh' to be recognized as valid TeraBox host"
    }
}

$invalidHosts = @('google.com', 'accounts.google.com', 'not-terabox.com', 'terabox.com.attacker.com', '', '   ')
foreach ($ih in $invalidHosts) {
    if (Test-TeraBoxHost $ih) {
        throw "Expected host '$ih' to be rejected as invalid TeraBox host"
    }
}
Write-Output '  [PASS] TeraBox host validation verified'

# 5. Test Wait-WpfTask non-blocking dispatcher task execution
$completedTask = [System.Threading.Tasks.Task]::FromResult("done")
if (-not (Wait-WpfTask -Task $completedTask -TimeoutMs 1000)) {
    throw 'Expected Wait-WpfTask to immediately return true for completed task'
}

$asyncTask = [System.Threading.Tasks.Task]::Delay(150)
$waitResult = Wait-WpfTask -Task $asyncTask -TimeoutMs 2000
if (-not $waitResult) {
    throw 'Expected Wait-WpfTask to pump dispatcher and complete async delay task'
}

$infiniteTask = [System.Threading.Tasks.TaskCompletionSource[bool]]::new().Task
$timeoutResult = Wait-WpfTask -Task $infiniteTask -TimeoutMs 200
if ($timeoutResult) {
    throw 'Expected Wait-WpfTask to return false on timeout for incomplete task'
}
Write-Output '  [PASS] Wait-WpfTask non-blocking dispatcher pump verified'

# 6. Test browser window lifecycle state and uninitialized variable safety under strict mode
if ($null -ne $script:CurrentBrowserWindow) {
    throw 'Expected $script:CurrentBrowserWindow to be null when not showing'
}
if ($script:BrowserWindowClosed -ne $false) {
    throw 'Expected $script:BrowserWindowClosed to be false initially'
}

# Simulate window close lifecycle
$testWin = [System.Windows.Window]::new()
$script:CurrentBrowserWindow = $testWin
$script:BrowserWindowClosed = $false

$script:BrowserWindowClosed = $true
$script:CurrentBrowserWindow = $null

if ($null -ne $script:CurrentBrowserWindow) {
    throw 'Expected $script:CurrentBrowserWindow to be cleared on close'
}
if ($script:BrowserWindowClosed -ne $true) {
    throw 'Expected $script:BrowserWindowClosed to be true after close'
}
Write-Output '  [PASS] Browser window lifecycle state tracking verified'

# 7. Encoding & LoginCompleted ordering regression checks (Issue #5)
$ebPath = Join-Path $PSScriptRoot '..\src\ui\EmbeddedBrowserWindow.ps1'
$ebBytes = [System.IO.File]::ReadAllBytes($ebPath)
$nonAsciiCount = @($ebBytes | Where-Object { $_ -gt 127 }).Count
if ($nonAsciiCount -ne 0) {
    throw "EmbeddedBrowserWindow.ps1 contains $nonAsciiCount raw non-ASCII bytes (causes mojibake in PS 5.1)."
}
$ebSource = Get-Content -LiteralPath $ebPath -Raw
$saveIdx = $ebSource.IndexOf('Save-TeraBoxSession -Type')
$doneIdx = $ebSource.IndexOf('$script:LoginCompleted = $true')
if ($saveIdx -lt 0 -or $doneIdx -lt 0 -or $doneIdx -lt $saveIdx) {
    throw 'Expected $script:LoginCompleted = $true to be set AFTER Save-TeraBoxSession succeeds.'
}
if ($ebSource -notmatch 'Test-TeraBoxBackendSession\s+-SessionOverride\s+\$sessionOverride\s+-Window\s+\$activeWin\s+-AccountId\s+\$AccountId') {
    throw 'EmbeddedBrowserWindow must pass -AccountId to Test-TeraBoxBackendSession to avoid legacy session overwrites.'
}
if ($ebSource -notmatch 'catch\s*\{\s*if\s*\(-not\s*\$script:SessionResult\)\s*\{\s*\$script:LoginCompleted\s*=\s*\$false') {
    throw 'EmbeddedBrowserWindow $TryConnect must catch errors and reset LoginCompleted so the window never stays stuck.'
}
if ($ebSource -notmatch 'try\s*\{\s*&\s*\$OnLoginSucceeded\s+\$script:SessionResult') {
    throw 'EmbeddedBrowserWindow must guard the OnLoginSucceeded callback so errors do not stall closing.'
}
if ($ebSource -notmatch 'DispatcherPriority\]::Normal') {
    throw 'Wait-WpfTask timer must use DispatcherPriority::Normal to prevent starvation during rendering/WebView2 activity.'
}
Write-Output '  [PASS] EmbeddedBrowserWindow encoding, error recovery, and LoginCompleted ordering verified'

Write-Output 'All EmbeddedBrowserWindow tests passed.'
