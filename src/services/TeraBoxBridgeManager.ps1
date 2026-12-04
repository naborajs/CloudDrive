# TeraBoxBridgeManager.ps1 - Manages the local CPX WebDAV bridge daemon for TeraBox
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Add-Type -AssemblyName System.Security

$script:BridgeEntropy = [System.Text.Encoding]::UTF8.GetBytes('CloudPlayX.v1.secret')
$script:DefaultBridgePort = 19191
$script:RunningBridgeProcess = $null
# Per-account bridge process handles keyed by the safe account id. The legacy
# single $script:RunningBridgeProcess handle is kept for backward compatibility.
$script:RunningBridgeProcesses = @{}

function Get-TeraBoxBridgePort([string]$AccountId = '') {
    if ([string]::IsNullOrWhiteSpace($AccountId) -or $AccountId -eq 'terabox') { return $script:DefaultBridgePort }
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { $digest = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($AccountId)) } finally { $sha.Dispose() }
    $value = [BitConverter]::ToUInt32($digest, 0)
    # Keep per-account listeners in a stable high unprivileged range, below
    # Windows' usual dynamic client-port range. A collision is detected by the
    # caller's authenticated health check without terminating the other service.
    return 30000 + [int]($value % 10000)
}

function Resolve-BuiltInTeraBoxBridgeBinary {
    [CmdletBinding()]
    param()

    $rootCandidate = Join-Path $PSScriptRoot '..\..\NSCloudDrive.TeraBoxBridge.exe'
    if (Test-Path -LiteralPath $rootCandidate -PathType Leaf) {
        return ([System.IO.Path]::GetFullPath($rootCandidate))
    }

    $sourceCs = Join-Path $PSScriptRoot '..\bridge\TeraBoxWebDavBridge.cs'
    if (-not [string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) {
        $localBridge = Join-Path $env:LOCALAPPDATA 'NSCloudDrive\tools\bridge\NSCloudDrive.TeraBoxBridge.exe'
        $needsBuild = -not (Test-Path -LiteralPath $localBridge -PathType Leaf)
        if (-not $needsBuild -and (Test-Path -LiteralPath $sourceCs -PathType Leaf)) {
            $csItem = Get-Item -LiteralPath $sourceCs
            $exeItem = Get-Item -LiteralPath $localBridge
            if ($csItem.LastWriteTimeUtc -gt $exeItem.LastWriteTimeUtc) {
                $needsBuild = $true
            }
        }

        if (-not $needsBuild) {
            return $localBridge
        }

        if (Test-Path -LiteralPath $sourceCs -PathType Leaf) {
            $cscPath = Join-Path $env:SystemRoot 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
            if (-not (Test-Path -LiteralPath $cscPath -PathType Leaf)) {
                $cscPath = Join-Path $env:SystemRoot 'Microsoft.NET\Framework\v4.0.30319\csc.exe'
            }
            if (Test-Path -LiteralPath $cscPath -PathType Leaf) {
                $bridgeDir = Split-Path -Path $localBridge -Parent
                if (-not (Test-Path -LiteralPath $bridgeDir -PathType Container)) {
                    [void](New-Item -ItemType Directory -Path $bridgeDir -Force)
                }
                $tempOut = Join-Path $bridgeDir ("NSCloudDrive.TeraBoxBridge." + [Guid]::NewGuid().ToString('N') + ".tmp.exe")
                try {
                    $cscArgs = @(
                        '/nologo',
                        '/target:exe',
                        '/platform:x64',
                        '/optimize+',
                        "/out:`"$tempOut`"",
                        '/r:System.dll',
                        '/r:System.Core.dll',
                        '/r:System.Net.Http.dll',
                        '/r:System.Security.dll',
                        '/r:System.Web.Extensions.dll',
                        '/r:System.Xml.dll',
                        "`"$([System.IO.Path]::GetFullPath($sourceCs))`""
                    )
                    $pinfo = [System.Diagnostics.ProcessStartInfo]::new()
                    $pinfo.FileName = $cscPath
                    $pinfo.Arguments = ($cscArgs -join ' ')
                    $pinfo.RedirectStandardOutput = $true
                    $pinfo.RedirectStandardError = $true
                    $pinfo.UseShellExecute = $false
                    $pinfo.CreateNoWindow = $true
                    $proc = [System.Diagnostics.Process]::Start($pinfo)
                    [void]$proc.StandardOutput.ReadToEnd()
                    [void]$proc.StandardError.ReadToEnd()
                    $proc.WaitForExit()
                    if ($proc.ExitCode -eq 0 -and (Test-Path -LiteralPath $tempOut -PathType Leaf)) {
                        if (Test-Path -LiteralPath $localBridge -PathType Leaf) {
                            try {
                                $stream = [System.IO.File]::Open($localBridge, [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
                                $stream.Close()
                                $stream.Dispose()
                            } catch {
                                $oldBackup = "$localBridge.old"
                                if (Test-Path -LiteralPath $oldBackup -PathType Leaf) {
                                    Remove-Item -LiteralPath $oldBackup -Force -ErrorAction SilentlyContinue
                                }
                                Move-Item -LiteralPath $localBridge -Destination $oldBackup -Force -ErrorAction SilentlyContinue
                            }
                        }
                        Move-Item -LiteralPath $tempOut -Destination $localBridge -Force
                        return $localBridge
                    }
                } catch {
                    if (Test-Path -LiteralPath $localBridge -PathType Leaf) {
                        return $localBridge
                    }
                } finally {
                    if (Test-Path -LiteralPath $tempOut) {
                        Remove-Item -LiteralPath $tempOut -Force -ErrorAction SilentlyContinue
                    }
                }
            }
        }
    }

    return $null
}

function Find-CpxBinary {
    [CmdletBinding()]
    param(
        [string]$CustomPath = ''
    )

    # 0. Explicit override (parameter first, then environment variable)
    if (-not [string]::IsNullOrWhiteSpace($CustomPath)) {
        if (Test-Path -LiteralPath $CustomPath -PathType Leaf) {
            return $CustomPath
        }
        return $null
    }

    if (-not [string]::IsNullOrWhiteSpace($env:CPX_EXE_PATH)) {
        if (Test-Path -LiteralPath $env:CPX_EXE_PATH -PathType Leaf) {
            return $env:CPX_EXE_PATH
        }
        return $null
    }

    # 1. Pinned local app tools directory (external cpx.exe if explicitly installed)
    if (-not [string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) {
        $localTool = Join-Path $env:LOCALAPPDATA 'NSCloudDrive\tools\cpx\cpx.exe'
        if (Test-Path -LiteralPath $localTool -PathType Leaf) {
            return $localTool
        }
    }

    # 2. Built-in NS Cloud Drive TeraBox WebDAV bridge (compiled or auto-compiled via .NET 4.8)
    $builtInBridge = Resolve-BuiltInTeraBoxBridgeBinary
    if ($builtInBridge) {
        return $builtInBridge
    }

    # 3. Extracted downloads package
    $downloadPath = 'C:\Users\Naboraj_sarkar\Downloads\CloudPlayX_extracted\CloudPlayX\cpx.exe'
    if (Test-Path -LiteralPath $downloadPath -PathType Leaf) {
        return $downloadPath
    }

    # 4. Reference project bin / publish folder
    $refCli = 'D:\Projects\CloudPlayX\src\CloudPlayX.Cli\bin\Debug\net10.0-windows\cpx.exe'
    if (Test-Path -LiteralPath $refCli -PathType Leaf) {
        return $refCli
    }

    # 5. PATH lookup
    $cmd = Get-Command 'cpx.exe' -ErrorAction SilentlyContinue
    if ($cmd -and $cmd.PSObject.Properties['Source'] -and $cmd.Source -and (Test-Path -LiteralPath $cmd.Source -PathType Leaf)) {
        return $cmd.Source
    }

    return $null
}

function Get-TeraBoxBridgeHomeDirectory {
    [CmdletBinding()]
    param(
        [string]$AccountId = ''
    )

    $homeDir = if (-not [string]::IsNullOrEmpty($AccountId) -and $AccountId -ne 'terabox') {
        $safeAccId = [regex]::Replace($AccountId, '[^a-zA-Z0-9_\-]', '_')
        Join-Path $env:LOCALAPPDATA "NSCloudDrive\terabox-bridge\$safeAccId"
    } else {
        Join-Path $env:LOCALAPPDATA 'NSCloudDrive\terabox-bridge'
    }

    if (-not (Test-Path -LiteralPath $homeDir)) {
        [void](New-Item -ItemType Directory -Path $homeDir -Force)
    }
    return $homeDir
}

function Initialize-TeraBoxBridgeHome {
    [CmdletBinding()]
    param(
        [string]$HomeDirectory = $null
    )

    $dir = if ($HomeDirectory) { $HomeDirectory } else { Get-TeraBoxBridgeHomeDirectory }
    $cacheDir = Join-Path $dir 'cache'
    $logDir = Join-Path $dir 'logs'

    if (-not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Path $dir -Force) }
    if (-not (Test-Path -LiteralPath $cacheDir)) { [void](New-Item -ItemType Directory -Path $cacheDir -Force) }
    if (-not (Test-Path -LiteralPath $logDir)) { [void](New-Item -ItemType Directory -Path $logDir -Force) }

    $settingsPath = Join-Path $dir 'settings.json'
    $settings = [ordered]@{
        TeraBox = [ordered]@{
            Transport = 'web'
            WebRoot = '/'
        }
        Cache = [ordered]@{
            CacheRoot = $cacheDir
            MinFreeSpaceBytes = 536870912
        }
    }

    $json = ConvertTo-Json -InputObject $settings -Depth 5
    [System.IO.File]::WriteAllText($settingsPath, $json, [System.Text.Encoding]::UTF8)

    return $dir
}

function Set-TeraBoxBridgeSecrets {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$Session,
        [string]$HomeDirectory = $null,
        [string]$BridgePassword = $null
    )

    $dir = if ($HomeDirectory) { $HomeDirectory } else { Get-TeraBoxBridgeHomeDirectory }
    [void](Initialize-TeraBoxBridgeHome -HomeDirectory $dir)

    # Generate or reuse bridge password
    $secret = if ($BridgePassword) {
        $BridgePassword
    } else {
        $tokenBytes = [byte[]]::new(18)
        [System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($tokenBytes)
        'cpx_' + [Convert]::ToBase64String($tokenBytes).Replace('+', '').Replace('/', '').Replace('=', '')
    }

    # Encrypt bridge secret with DPAPI and CloudPlayX entropy
    $secretBytes = [System.Text.Encoding]::UTF8.GetBytes($secret)
    $encSecret = [System.Security.Cryptography.ProtectedData]::Protect(
        $secretBytes,
        $script:BridgeEntropy,
        [System.Security.Cryptography.DataProtectionScope]::CurrentUser
    )
    $keyFile = Join-Path $dir 'terabox.bridge.key'
    [System.IO.File]::WriteAllBytes($keyFile, $encSecret)

    # Format web-session payload conforming to CloudPlayX TeraBoxWebSession record
    $baseUrl = if ($Session.ContainsKey('BaseUrl') -and $Session.BaseUrl) { [string]$Session.BaseUrl } else { 'https://www.terabox.com' }
    $cookie = if ($Session.ContainsKey('Secret') -and $Session.Secret) { [string]$Session.Secret } else { '' }
    $ua = if ($Session.ContainsKey('UserAgent') -and $Session.UserAgent) { [string]$Session.UserAgent } else { 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)' }
    $jsToken = if ($Session.ContainsKey('JsToken') -and $Session.JsToken) { [string]$Session.JsToken } else { $null }

    $webSessionObj = [ordered]@{
        BaseUrl = $baseUrl
        Cookie = $cookie
        UserAgent = $ua
        JsToken = $jsToken
        SignedIn = [DateTime]::UtcNow.ToString('o')
    }

    $wsJson = ConvertTo-Json -InputObject $webSessionObj -Depth 5
    $wsBytes = [System.Text.Encoding]::UTF8.GetBytes($wsJson)
    $encWs = [System.Security.Cryptography.ProtectedData]::Protect(
        $wsBytes,
        $script:BridgeEntropy,
        [System.Security.Cryptography.DataProtectionScope]::CurrentUser
    )
    $sessionFile = Join-Path $dir 'terabox.websession.key'
    [System.IO.File]::WriteAllBytes($sessionFile, $encWs)

    return $secret
}

function Get-TeraBoxBridgeExistingPassword([string]$HomeDirectory = $null) {
    try {
        $dir = if ($HomeDirectory) { $HomeDirectory } else { Get-TeraBoxBridgeHomeDirectory }
        $keyFile = Join-Path $dir 'terabox.bridge.key'
        if (Test-Path -LiteralPath $keyFile -PathType Leaf) {
            $encBytes = [System.IO.File]::ReadAllBytes($keyFile)
            $decBytes = [System.Security.Cryptography.ProtectedData]::Unprotect(
                $encBytes,
                $script:BridgeEntropy,
                [System.Security.Cryptography.DataProtectionScope]::CurrentUser
            )
            return [System.Text.Encoding]::UTF8.GetString($decBytes)
        }
    } catch { }
    return $null
}

function Test-TeraBoxBridgeHealth {
    [CmdletBinding()]
    param(
        [int]$Port = 19191,
        [string]$BridgePassword = $null,
        [int]$TimeoutSec = 3
    )

    try {
        $headers = @{}
        if ($BridgePassword) {
            $auth = [Convert]::ToBase64String([System.Text.Encoding]::ASCII.GetBytes("cpx:$BridgePassword"))
            $headers['Authorization'] = "Basic $auth"
        }
        $resp = Invoke-WebRequest -Uri "http://127.0.0.1:$Port/.cloudplayx/health" -Headers $headers -TimeoutSec $TimeoutSec -UseBasicParsing -ErrorAction Stop
        return ($resp.StatusCode -eq 200)
    } catch {
        return $false
    }
}

function Get-TeraBoxBridgeStatus {
    [CmdletBinding()]
    param(
        [string]$AccountId = '',
        [int]$Port = 0,
        [string]$BridgePassword = $null,
        [int]$TimeoutSec = 3
    )

    if ($Port -le 0) { $Port = Get-TeraBoxBridgePort -AccountId $AccountId }
    $homeDir = Get-TeraBoxBridgeHomeDirectory -AccountId $AccountId
    if (-not $BridgePassword) { $BridgePassword = Get-TeraBoxBridgeExistingPassword -HomeDirectory $homeDir }

    if (-not $BridgePassword) {
        return [ordered]@{
            Success = $false
            Error = 'No bridge password found for account'
            Plan = $null
            IsPremium = $false
            MaxFileSizeBytes = 4000000000L # 4 GB safe fallback for free tier
            QuotaTotal = 0L
            QuotaUsed = 0L
            Uploads = 0L
            UploadBytes = 0L
            Reads = 0L
            ReadBytes = 0L
            Errors = 0L
            LastError = $null
            Throttled = 0L
        }
    }

    try {
        $headers = @{}
        $auth = [Convert]::ToBase64String([System.Text.Encoding]::ASCII.GetBytes("cpx:$BridgePassword"))
        $headers['Authorization'] = "Basic $auth"
        $resp = Invoke-RestMethod -Uri "http://127.0.0.1:$Port/.cloudplayx/status" -Headers $headers -TimeoutSec $TimeoutSec -ErrorAction Stop

        $planStr = if ($resp.PSObject.Properties['plan'] -and $resp.plan) { [string]$resp.plan } else { 'Free' }
        $isPremium = ($planStr -match '(?i)premium|vip')
        $maxBytes = if ($isPremium) { 128L * 1000 * 1000 * 1000 } else { 4L * 1000 * 1000 * 1000 }

        return [ordered]@{
            Success = $true
            Transport = if ($resp.PSObject.Properties['transport']) { [string]$resp.transport } else { 'web' }
            User = if ($resp.PSObject.Properties['user']) { [string]$resp.user } else { '' }
            Plan = $planStr
            IsPremium = [bool]$isPremium
            MaxFileSizeBytes = [int64]$maxBytes
            QuotaTotal = if ($resp.PSObject.Properties['quotaTotal'] -and $resp.quotaTotal) { [int64]$resp.quotaTotal } else { 0L }
            QuotaUsed = if ($resp.PSObject.Properties['quotaUsed'] -and $resp.quotaUsed) { [int64]$resp.quotaUsed } else { 0L }
            Uploads = if ($resp.PSObject.Properties['uploads']) { [int64]$resp.uploads } else { 0L }
            UploadBytes = if ($resp.PSObject.Properties['uploadBytes']) { [int64]$resp.uploadBytes } else { 0L }
            Reads = if ($resp.PSObject.Properties['reads']) { [int64]$resp.reads } else { 0L }
            ReadBytes = if ($resp.PSObject.Properties['readBytes']) { [int64]$resp.readBytes } else { 0L }
            Errors = if ($resp.PSObject.Properties['errors']) { [int64]$resp.errors } else { 0L }
            LastError = if ($resp.PSObject.Properties['lastError']) { [string]$resp.lastError } else { $null }
            Throttled = if ($resp.PSObject.Properties['throttled']) { [int64]$resp.throttled } else { 0L }
        }
    } catch {
        return [ordered]@{
            Success = $false
            Error = $_.Exception.Message
            Plan = 'Free'
            IsPremium = $false
            MaxFileSizeBytes = 4000000000L # 4 GB safe fallback
            QuotaTotal = 0L
            QuotaUsed = 0L
            Uploads = 0L
            UploadBytes = 0L
            Reads = 0L
            ReadBytes = 0L
            Errors = 0L
            LastError = $null
            Throttled = 0L
        }
    }
}

function Start-TeraBoxBridge {
    [CmdletBinding()]
    param(
        [hashtable]$SessionOverride = $null,
        [string]$AccountId = '',
        [int]$Port = 0,
        [int]$WaitTimeoutSec = 10
    )

    if ($Port -le 0) { $Port = Get-TeraBoxBridgePort -AccountId $AccountId }

    $cpx = Find-CpxBinary
    if (-not $cpx) {
        throw 'TeraBox WebDAV bridge executable (NSCloudDrive.TeraBoxBridge.exe or cpx.exe) was not found.'
    }

    $session = if ($SessionOverride) {
        $SessionOverride
    } else {
        . (Join-Path $PSScriptRoot '..\providers\TeraBoxProvider.ps1')
        Get-TeraBoxStoredSession -AccountId $AccountId
    }

    if (-not $session -or -not $session.Secret) {
        throw 'No valid TeraBox session found. Please sign in to TeraBox first.'
    }

    $homeDir = Get-TeraBoxBridgeHomeDirectory -AccountId $AccountId
    $existingPw = Get-TeraBoxBridgeExistingPassword -HomeDirectory $homeDir

    # Check if already healthy with existing password
    if ($existingPw -and (Test-TeraBoxBridgeHealth -Port $Port -BridgePassword $existingPw -TimeoutSec 1)) {
        $runningHandle = $null
        if ($script:RunningBridgeProcesses.ContainsKey($AccountId) -and $script:RunningBridgeProcesses[$AccountId] -and (-not $script:RunningBridgeProcesses[$AccountId].HasExited)) {
            $runningHandle = $script:RunningBridgeProcesses[$AccountId]
        }
        return [ordered]@{
            Success = $true
            Port = $Port
            Url = "http://127.0.0.1:$Port/"
            User = 'cpx'
            Password = $existingPw
            ProcessId = if ($runningHandle) { $runningHandle.Id } else { $null }
        }
    }

    # If an unhealthy or unresponsive cpx bridge is running, terminate it before starting fresh
    try {
        # Discard the sentinel output of the shutdown helper: called uncaptured
        # it leaked its 'return $true' into this function's pipeline, so the
        # cold-start result became an Object[] of two items and the consumer's
        # StrictMode property access on 'Success' threw
        # PropertyNotFoundException instead of returning the status dictionary.
        [void](Stop-TeraBoxBridge -Port $Port -AccountId $AccountId -BridgePassword $existingPw)
        Start-Sleep -Milliseconds 250
    } catch { }

    $secret = Set-TeraBoxBridgeSecrets -Session $session -HomeDirectory $homeDir

    # Start cpx.exe background bridge process
    $psi = [System.Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = $cpx
    $psi.Arguments = "terabox-bridge --port $Port --home `"$homeDir`""
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.WindowStyle = [System.Diagnostics.ProcessWindowStyle]::Hidden

    $proc = [System.Diagnostics.Process]::Start($psi)
    $script:RunningBridgeProcess = $proc
    $script:RunningBridgeProcesses[$AccountId] = $proc

    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $ready = $false
    while ($sw.Elapsed.TotalSeconds -lt $WaitTimeoutSec) {
        if ($proc.HasExited) {
            throw "TeraBox WebDAV bridge process exited prematurely with code $($proc.ExitCode)."
        }
        if (Test-TeraBoxBridgeHealth -Port $Port -BridgePassword $secret -TimeoutSec 1) {
            $ready = $true
            break
        }
        Start-Sleep -Milliseconds 250
    }

    if (-not $ready) {
        try { if (-not $proc.HasExited) { $proc.Kill() } } catch { }
        throw "Timed out waiting for TeraBox WebDAV bridge to become ready on port $Port."
    }

    return [ordered]@{
        Success = $true
        Port = $Port
        Url = "http://127.0.0.1:$Port/"
        User = 'cpx'
        Password = $secret
        ProcessId = $proc.Id
    }
}

function Stop-TeraBoxBridge {
    [CmdletBinding()]
    param(
        [string]$AccountId = '',
        [int]$Port = 0,
        [string]$BridgePassword = $null
    )

    if ($Port -le 0) { $Port = Get-TeraBoxBridgePort -AccountId $AccountId }
    $homeDir = Get-TeraBoxBridgeHomeDirectory -AccountId $AccountId
    if (-not $BridgePassword) { $BridgePassword = Get-TeraBoxBridgeExistingPassword -HomeDirectory $homeDir }

    # Only send the shutdown request when this account's bridge credential is
    # available. Unauthenticated shutdown requests could affect another local
    # service bound to the same port.
    try {
        if ($BridgePassword) {
        $headers = @{}
        $auth = [Convert]::ToBase64String([System.Text.Encoding]::ASCII.GetBytes("cpx:$BridgePassword"))
        $headers['Authorization'] = "Basic $auth"
        [void](Invoke-WebRequest -Uri "http://127.0.0.1:$Port/.cloudplayx/shutdown" -Method Post -Headers $headers -TimeoutSec 2 -UseBasicParsing -ErrorAction SilentlyContinue)
        }
    } catch { }

    # Terminate only a bridge whose --home argument resolves exactly to this
    # account's isolated home directory. The legacy home is a prefix of every
    # per-account home, so a substring match would also terminate unrelated
    # account bridges; match the quoted argument value itself instead.
    try {
        $expectedHome = [System.IO.Path]::GetFullPath($homeDir).TrimEnd('\')
        $procs = Get-CimInstance Win32_Process -Filter "Name = 'cpx.exe' OR Name = 'NSCloudDrive.TeraBoxBridge.exe'" -ErrorAction SilentlyContinue
        foreach ($p in $procs) {
            if (-not $p.CommandLine -or -not $p.CommandLine.Contains('terabox-bridge')) { continue }
            $homeArgMatch = [regex]::Match($p.CommandLine, '--home\s+"([^"]+)"|--home\s+([^\s"]+)')
            $procHome = if ($homeArgMatch.Success) {
                $value = if ($homeArgMatch.Groups[1].Success -and $homeArgMatch.Groups[1].Value) { $homeArgMatch.Groups[1].Value } else { $homeArgMatch.Groups[2].Value }
                try { [System.IO.Path]::GetFullPath($value).TrimEnd('\') } catch { '' }
            } else { '' }
            if ([string]::IsNullOrEmpty($procHome)) { continue }
            if (-not [string]::Equals($procHome, $expectedHome, [System.StringComparison]::OrdinalIgnoreCase)) { continue }
            try { Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue } catch { }
            if ($script:RunningBridgeProcesses.ContainsKey($AccountId) -and $script:RunningBridgeProcesses[$AccountId] -and $script:RunningBridgeProcesses[$AccountId].Id -eq [int]$p.ProcessId) {
                $script:RunningBridgeProcesses.Remove($AccountId)
            }
            if ($script:RunningBridgeProcess -and $script:RunningBridgeProcess.Id -eq [int]$p.ProcessId) { $script:RunningBridgeProcess = $null }
        }
    } catch { }

    return $true
}

function Get-TeraBoxBridgeRcloneEnvironment {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$BridgePassword,
        [int]$Port = 19191,
        [string]$RcloneBinary = $null,
        [string]$RemoteName = 'terabox'
    )

    $obscured = $null
    if ($RcloneBinary -and (Test-Path -LiteralPath $RcloneBinary)) {
        try {
            $obscured = (& $RcloneBinary obscure $BridgePassword 2>$null).Trim()
        } catch { }
    }

    $upperRemote = $RemoteName.ToUpperInvariant()

    $envVars = [ordered]@{
        "RCLONE_CONFIG_${upperRemote}_TYPE" = 'webdav'
        "RCLONE_CONFIG_${upperRemote}_URL" = "http://127.0.0.1:$Port/"
        "RCLONE_CONFIG_${upperRemote}_VENDOR" = 'other'
        "RCLONE_CONFIG_${upperRemote}_USER" = 'cpx'
    }

    if ($obscured) {
        $envVars["RCLONE_CONFIG_${upperRemote}_PASS"] = $obscured
    }

    return $envVars
}
