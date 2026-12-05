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

if (-not (Get-Command 'Format-SafeProcessArgument' -CommandType Function -ErrorAction SilentlyContinue)) {
    function Format-SafeProcessArgument([string]$Argument) {
        if ([string]::IsNullOrEmpty($Argument)) { return '""' }
        if ($Argument -notmatch '[\s"\\]') { return $Argument }
        $escaped = [regex]::Replace($Argument, '(\\+)(")', '$1$1\"')
        $escaped = [regex]::Replace($escaped, '(\\+)$', '$1$1')
        $escaped = $escaped -replace '"', '\"'
        return "`"$escaped`""
    }
}

function Set-TeraBoxBridgeKeyFileAcl {
    param([Parameter(Mandatory = $true)][string]$Path)

    if ([string]::IsNullOrWhiteSpace($Path) -or -not (Test-Path -LiteralPath $Path -PathType Leaf)) { return }
    $linuxVar = Get-Variable -Name 'IsLinux' -ValueOnly -ErrorAction SilentlyContinue
    $onLinux = if ($null -ne $linuxVar) { [bool]$linuxVar } elseif ([System.Environment]::OSVersion.Platform -eq [System.PlatformID]::Unix) { $true } else { $false }
    if ($onLinux) {
        try { & chmod 600 $Path 2>$null } catch { }
        return
    }

    try {
        $userSid = [System.Security.Principal.WindowsIdentity]::GetCurrent().User
        $systemSid = [System.Security.Principal.SecurityIdentifier]::new('S-1-5-18')
        $fs = [System.Security.AccessControl.FileSecurity]::new()
        $fs.SetAccessRuleProtection($true, $false)
        foreach ($sid in @($userSid, $systemSid)) {
            $rule = [System.Security.AccessControl.FileSystemAccessRule]::new(
                $sid,
                [System.Security.AccessControl.FileSystemRights]::FullControl,
                [System.Security.AccessControl.AccessControlType]::Allow
            )
            [void]$fs.AddAccessRule($rule)
        }
        try {
            [System.IO.File]::SetAccessControl($Path, $fs)
        } catch {
            Set-Acl -LiteralPath $Path -AclObject $fs -ErrorAction Stop
        }
    } catch {
        try {
            $icaclsPath = Join-Path $env:SystemRoot 'System32\icacls.exe'
            if (Test-Path -LiteralPath $icaclsPath -PathType Leaf) {
                $userSid = [System.Security.Principal.WindowsIdentity]::GetCurrent().User
                $systemSid = [System.Security.Principal.SecurityIdentifier]::new('S-1-5-18')
                & $icaclsPath $Path '/inheritance:r' '/grant:r' "*$($userSid.Value):(F)" "*$($systemSid.Value):(F)" 2>&1 | Out-Null
            }
        } catch { }
    }
}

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

    $sourceCs = Join-Path $PSScriptRoot '..\bridge\TeraBoxWebDavBridge.cs'
    $rootCandidate = Join-Path $PSScriptRoot '..\..\NSCloudDrive.TeraBoxBridge.exe'
    if (Test-Path -LiteralPath $rootCandidate -PathType Leaf) {
        $useRoot = $true
        if (Test-Path -LiteralPath $sourceCs -PathType Leaf) {
            $csItem = Get-Item -LiteralPath $sourceCs
            $rootItem = Get-Item -LiteralPath $rootCandidate
            if ($csItem.LastWriteTimeUtc -gt $rootItem.LastWriteTimeUtc) {
                $useRoot = $false
            }
        }
        if ($useRoot) {
            return ([System.IO.Path]::GetFullPath($rootCandidate))
        }
    }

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
        [string]$CustomPath = '',
        [switch]$PreferExternal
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

    # 1. Prefer built-in multi-tenant NS Cloud Drive TeraBox WebDAV bridge (compiled or auto-compiled via .NET 4.8)
    if (-not $PreferExternal) {
        $builtInBridge = Resolve-BuiltInTeraBoxBridgeBinary
        if ($builtInBridge) {
            return $builtInBridge
        }
    }

    # 2. Pinned local app tools directory (external cpx.exe if explicitly installed)
    if (-not [string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) {
        $localTool = Join-Path $env:LOCALAPPDATA 'NSCloudDrive\tools\cpx\cpx.exe'
        if (Test-Path -LiteralPath $localTool -PathType Leaf) {
            return $localTool
        }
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

    # 6. Fallback to built-in bridge if -PreferExternal was requested but no external cpx.exe exists
    if ($PreferExternal) {
        $builtInBridge = Resolve-BuiltInTeraBoxBridgeBinary
        if ($builtInBridge) {
            return $builtInBridge
        }
    }

    return $null
}

function Test-IsBuiltInTeraBoxBridgeBinary {
    [CmdletBinding()]
    param(
        [string]$BinaryPath = ''
    )

    if ([string]::IsNullOrWhiteSpace($BinaryPath)) { return $false }
    return ([System.IO.Path]::GetFileName($BinaryPath) -ieq 'NSCloudDrive.TeraBoxBridge.exe')
}

function Get-TeraBoxBridgeRootDirectory {
    [CmdletBinding()]
    param()

    $baseDir = if (-not [string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) {
        Join-Path $env:LOCALAPPDATA 'NSCloudDrive\terabox-bridge'
    } else {
        Join-Path ([System.IO.Path]::GetTempPath()) 'NSCloudDrive\terabox-bridge'
    }
    if (-not (Test-Path -LiteralPath $baseDir)) {
        [void](New-Item -ItemType Directory -Path $baseDir -Force)
    }
    return $baseDir
}

function Get-TeraBoxBridgeDaemonDirectory {
    [CmdletBinding()]
    param()

    $daemonDir = Join-Path (Get-TeraBoxBridgeRootDirectory) '_daemon'
    if (-not (Test-Path -LiteralPath $daemonDir)) {
        [void](New-Item -ItemType Directory -Path $daemonDir -Force)
    }
    return $daemonDir
}

function Get-TeraBoxBridgeDaemonControlSecret {
    [CmdletBinding()]
    param(
        [string]$DaemonDirectory = $null
    )

    try {
        $dir = if ($DaemonDirectory) { $DaemonDirectory } else { Get-TeraBoxBridgeDaemonDirectory }
        $keyFile = Join-Path $dir 'daemon.key'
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

function Set-TeraBoxBridgeDaemonControlSecret {
    [CmdletBinding()]
    param(
        [string]$DaemonDirectory = $null
    )

    $dir = if ($DaemonDirectory) { $DaemonDirectory } else { Get-TeraBoxBridgeDaemonDirectory }
    if (-not (Test-Path -LiteralPath $dir)) {
        [void](New-Item -ItemType Directory -Path $dir -Force)
    }

    $daemonKeyPath = Join-Path $dir 'daemon.key'
    $existing = Get-TeraBoxBridgeDaemonControlSecret -DaemonDirectory $dir
    if (-not [string]::IsNullOrWhiteSpace($existing)) {
        Set-TeraBoxBridgeKeyFileAcl -Path $daemonKeyPath
        return $existing
    }

    $tokenBytes = [byte[]]::new(24)
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try { $rng.GetBytes($tokenBytes) } finally { $rng.Dispose() }
    $secret = 'cpxd_' + [Convert]::ToBase64String($tokenBytes).Replace('+', '').Replace('/', '').Replace('=', '')

    $secretBytes = [System.Text.Encoding]::UTF8.GetBytes($secret)
    $encSecret = [System.Security.Cryptography.ProtectedData]::Protect(
        $secretBytes,
        $script:BridgeEntropy,
        [System.Security.Cryptography.DataProtectionScope]::CurrentUser
    )
    [System.IO.File]::WriteAllBytes($daemonKeyPath, $encSecret)
    Set-TeraBoxBridgeKeyFileAcl -Path $daemonKeyPath
    return $secret
}

function Get-TeraBoxBridgeDaemonPort {
    [CmdletBinding()]
    param(
        [string]$DaemonDirectory = $null
    )

    try {
        $dir = if ($DaemonDirectory) { $DaemonDirectory } else { Get-TeraBoxBridgeDaemonDirectory }
        $portFile = Join-Path $dir 'daemon.port'
        if (Test-Path -LiteralPath $portFile -PathType Leaf) {
            $raw = ([System.IO.File]::ReadAllText($portFile)).Trim()
            $parsed = 0
            if ([int]::TryParse($raw, [ref]$parsed) -and $parsed -gt 0 -and $parsed -le 65535) {
                return $parsed
            }
        }
    } catch { }
    return 0
}

function Select-TeraBoxBridgeControlPort {
    [CmdletBinding()]
    param(
        [string]$DaemonDirectory = $null
    )

    $dir = if ($DaemonDirectory) { $DaemonDirectory } else { Get-TeraBoxBridgeDaemonDirectory }
    $normDir = [System.IO.Path]::GetFullPath($dir).TrimEnd('\').ToLowerInvariant()
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { $digest = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($normDir)) } finally { $sha.Dispose() }
    $val = [BitConverter]::ToUInt32($digest, 0)
    $preferredPort = 40000 + [int]($val % 9000)

    try {
        $probe = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, $preferredPort)
        $probe.Start()
        $probe.Stop()
        return $preferredPort
    } catch { }

    $ephemeral = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
    $ephemeral.Start()
    try {
        return ([System.Net.IPEndPoint]$ephemeral.LocalEndpoint).Port
    } finally {
        $ephemeral.Stop()
    }
}

function Invoke-TeraBoxBridgeDaemonRequest {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][int]$ControlPort,
        [Parameter(Mandatory = $true)][string]$ControlSecret,
        [Parameter(Mandatory = $true)][string]$Path,
        [string]$Method = 'GET',
        [hashtable]$Body = $null,
        [int]$TimeoutSec = 5
    )

    $headers = @{}
    $auth = [Convert]::ToBase64String([System.Text.Encoding]::ASCII.GetBytes("cpx:$ControlSecret"))
    $headers['Authorization'] = "Basic $auth"
    $uri = "http://127.0.0.1:$ControlPort$Path"
    if ($null -ne $Body) {
        $jsonBody = ConvertTo-Json -InputObject $Body -Depth 5 -Compress
        return (Invoke-RestMethod -Uri $uri -Method $Method -Headers $headers -ContentType 'application/json; charset=utf-8' -Body $jsonBody -TimeoutSec $TimeoutSec -ErrorAction Stop)
    }
    return (Invoke-RestMethod -Uri $uri -Method $Method -Headers $headers -TimeoutSec $TimeoutSec -ErrorAction Stop)
}

function Get-TeraBoxBridgeDaemonHealthInfo {
    [CmdletBinding()]
    param(
        [string]$DaemonDirectory = $null,
        [int]$TimeoutSec = 2
    )

    try {
        $dir = if ($DaemonDirectory) { $DaemonDirectory } else { Get-TeraBoxBridgeDaemonDirectory }
        $ctrlPort = Get-TeraBoxBridgeDaemonPort -DaemonDirectory $dir
        $ctrlSecret = Get-TeraBoxBridgeDaemonControlSecret -DaemonDirectory $dir
        if ($ctrlPort -le 0 -or [string]::IsNullOrWhiteSpace($ctrlSecret)) {
            return $null
        }
        $resp = Invoke-TeraBoxBridgeDaemonRequest -ControlPort $ctrlPort -ControlSecret $ctrlSecret -Path '/.cloudplayx/daemon/health' -Method 'GET' -TimeoutSec $TimeoutSec
        if ($resp -and $resp.PSObject.Properties['ok'] -and [bool]$resp.ok) {
            return $resp
        }
    } catch { }
    return $null
}

function Get-TeraBoxBridgeDaemonMutexName([string]$DaemonDirectory) {
    $norm = [System.IO.Path]::GetFullPath($DaemonDirectory).TrimEnd('\').ToLowerInvariant()
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { $digest = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($norm)) } finally { $sha.Dispose() }
    $hex = ([BitConverter]::ToString($digest)).Replace('-', '').Substring(0, 16)
    return "Local\NSCloudDrive_TBBridgeDaemon_$hex"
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
    Set-TeraBoxBridgeKeyFileAcl -Path $keyFile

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
    Set-TeraBoxBridgeKeyFileAcl -Path $sessionFile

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
        $existingPid = if ($runningHandle) { $runningHandle.Id } else { $null }
        if ($null -eq $existingPid -and (Test-IsBuiltInTeraBoxBridgeBinary -BinaryPath $cpx)) {
            $daemonInfo = Get-TeraBoxBridgeDaemonHealthInfo -TimeoutSec 1
            if ($daemonInfo -and $daemonInfo.PSObject.Properties['pid'] -and $daemonInfo.pid) {
                $existingPid = [int]$daemonInfo.pid
            }
        }
        return [ordered]@{
            Success = $true
            Port = $Port
            Url = "http://127.0.0.1:$Port/"
            User = 'cpx'
            Password = $existingPw
            ProcessId = $existingPid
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
        Start-Sleep -Milliseconds 150
    } catch { }

    $secret = Set-TeraBoxBridgeSecrets -Session $session -HomeDirectory $homeDir

    if (Test-IsBuiltInTeraBoxBridgeBinary -BinaryPath $cpx) {
        $daemonDir = Get-TeraBoxBridgeDaemonDirectory
        $mutexName = Get-TeraBoxBridgeDaemonMutexName $daemonDir
        $mutex = [System.Threading.Mutex]::new($false, $mutexName)
        $acquired = $false
        try {
            try {
                $acquired = $mutex.WaitOne([TimeSpan]::FromSeconds(15))
            } catch [System.Threading.AbandonedMutexException] {
                $acquired = $true
            }
            if (-not $acquired) {
                throw 'Timed out waiting for TeraBox bridge daemon startup lock.'
            }

            $daemonPid = $null
            $daemonProc = $null
            $healthInfo = Get-TeraBoxBridgeDaemonHealthInfo -DaemonDirectory $daemonDir -TimeoutSec 2
            if ($healthInfo) {
                $ctrlPort = Get-TeraBoxBridgeDaemonPort -DaemonDirectory $daemonDir
                $ctrlSecret = Get-TeraBoxBridgeDaemonControlSecret -DaemonDirectory $daemonDir
                $upsertResp = Invoke-TeraBoxBridgeDaemonRequest -ControlPort $ctrlPort -ControlSecret $ctrlSecret -Path '/.cloudplayx/daemon/tenants/upsert' -Method 'POST' -Body @{
                    accountId = $AccountId
                    port = $Port
                    homeDir = $homeDir
                } -TimeoutSec 5
                if (-not $upsertResp -or -not $upsertResp.PSObject.Properties['ok'] -or -not [bool]$upsertResp.ok) {
                    throw "Failed to register TeraBox tenant '$AccountId' with shared bridge daemon."
                }
                if ($healthInfo.PSObject.Properties['pid'] -and $healthInfo.pid) {
                    $daemonPid = [int]$healthInfo.pid
                    try { $daemonProc = Get-Process -Id $daemonPid -ErrorAction SilentlyContinue } catch { }
                }
            } else {
                # Clean up any hung multi-tenant daemon bound to this same control home
                $expectedDaemonHome = [System.IO.Path]::GetFullPath($daemonDir).TrimEnd('\')
                try {
                    $staleDaemons = Get-CimInstance Win32_Process -Filter "Name = 'NSCloudDrive.TeraBoxBridge.exe'" -ErrorAction SilentlyContinue
                    foreach ($sd in $staleDaemons) {
                        if (-not $sd.CommandLine -or -not $sd.CommandLine.Contains('--multi-tenant')) { continue }
                        $ctrlMatch = [regex]::Match($sd.CommandLine, '--control-home\s+"([^"]+)"|--control-home\s+([^\s"]+)')
                        $sdHome = if ($ctrlMatch.Success) {
                            $v = if ($ctrlMatch.Groups[1].Success -and $ctrlMatch.Groups[1].Value) { $ctrlMatch.Groups[1].Value } else { $ctrlMatch.Groups[2].Value }
                            try { [System.IO.Path]::GetFullPath($v).TrimEnd('\') } catch { '' }
                        } else { '' }
                        if ([string]::Equals($sdHome, $expectedDaemonHome, [System.StringComparison]::OrdinalIgnoreCase)) {
                            try { Stop-Process -Id $sd.ProcessId -Force -ErrorAction SilentlyContinue } catch { }
                        }
                    }
                } catch { }

                [void](Set-TeraBoxBridgeDaemonControlSecret -DaemonDirectory $daemonDir)
                $ctrlPort = Select-TeraBoxBridgeControlPort -DaemonDirectory $daemonDir
                [System.IO.File]::WriteAllText((Join-Path $daemonDir 'daemon.port'), [string]$ctrlPort, [System.Text.Encoding]::ASCII)

                $psi = [System.Diagnostics.ProcessStartInfo]::new()
                $psi.FileName = $cpx
                $bridgeArgs = @(
                    'terabox-bridge',
                    '--multi-tenant',
                    '--control-port', [string]$ctrlPort,
                    '--control-home', $daemonDir,
                    '--initial-port', [string]$Port,
                    '--initial-home', $homeDir,
                    '--initial-account', $AccountId
                )
                $psi.Arguments = ($bridgeArgs | ForEach-Object { Format-SafeProcessArgument $_ }) -join ' '
                $psi.UseShellExecute = $false
                $psi.CreateNoWindow = $true
                $psi.WindowStyle = [System.Diagnostics.ProcessWindowStyle]::Hidden

                $daemonProc = [System.Diagnostics.Process]::Start($psi)
                $daemonPid = $daemonProc.Id
            }

            if ($daemonProc) {
                $script:RunningBridgeProcess = $daemonProc
                $script:RunningBridgeProcesses[$AccountId] = $daemonProc
            }

            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            $ready = $false
            while ($sw.Elapsed.TotalSeconds -lt $WaitTimeoutSec) {
                if ($daemonProc -and $daemonProc.HasExited) {
                    throw "TeraBox WebDAV bridge process exited prematurely with code $($daemonProc.ExitCode)."
                }
                if (Test-TeraBoxBridgeHealth -Port $Port -BridgePassword $secret -TimeoutSec 1) {
                    $ready = $true
                    break
                }
                Start-Sleep -Milliseconds 150
            }

            if (-not $ready) {
                if ($daemonProc -and -not $daemonProc.HasExited) {
                    $postInfo = Get-TeraBoxBridgeDaemonHealthInfo -DaemonDirectory $daemonDir -TimeoutSec 1
                    if (-not $postInfo -or ($postInfo.PSObject.Properties['tenantCount'] -and [int]$postInfo.tenantCount -eq 0)) {
                        try { $daemonProc.Kill() } catch { }
                    }
                }
                throw "Timed out waiting for TeraBox WebDAV bridge to become ready on port $Port."
            }

            return [ordered]@{
                Success = $true
                Port = $Port
                Url = "http://127.0.0.1:$Port/"
                User = 'cpx'
                Password = $secret
                ProcessId = $daemonPid
            }
        } finally {
            if ($acquired) {
                try { $mutex.ReleaseMutex() } catch { }
            }
            $mutex.Dispose()
        }
    }

    # Fallback: single-tenant external cpx.exe background bridge process
    $psi = [System.Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = $cpx
    $fallbackArgs = @('terabox-bridge', '--port', [string]$Port, '--home', $homeDir)
    $psi.Arguments = ($fallbackArgs | ForEach-Object { Format-SafeProcessArgument $_ }) -join ' '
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

    $daemonDir = Get-TeraBoxBridgeDaemonDirectory
    $daemonInfo = Get-TeraBoxBridgeDaemonHealthInfo -DaemonDirectory $daemonDir -TimeoutSec 1
    if ($daemonInfo) {
        # Ensure this specific tenant is removed from the multi-tenant daemon
        # without terminating unrelated active account tenants.
        try {
            $ctrlPort = Get-TeraBoxBridgeDaemonPort -DaemonDirectory $daemonDir
            $ctrlSecret = Get-TeraBoxBridgeDaemonControlSecret -DaemonDirectory $daemonDir
            if ($ctrlPort -gt 0 -and $ctrlSecret) {
                $remResp = Invoke-TeraBoxBridgeDaemonRequest -ControlPort $ctrlPort -ControlSecret $ctrlSecret -Path '/.cloudplayx/daemon/tenants/remove' -Method 'POST' -Body @{
                    port = $Port
                    accountId = $AccountId
                } -TimeoutSec 2
                if ($remResp -and $remResp.PSObject.Properties['remainingTenants'] -and [int]$remResp.remainingTenants -eq 0) {
                    $daemonPid = if ($daemonInfo.PSObject.Properties['pid'] -and $daemonInfo.pid) { [int]$daemonInfo.pid } else { 0 }
                    if ($daemonPid -gt 0) {
                        $swExit = [System.Diagnostics.Stopwatch]::StartNew()
                        while ($swExit.Elapsed.TotalMilliseconds -lt 1000) {
                            $stillUp = Get-Process -Id $daemonPid -ErrorAction SilentlyContinue
                            if (-not $stillUp) { break }
                            Start-Sleep -Milliseconds 50
                        }
                    }
                }
            }
        } catch { }
    }

    # Terminate only a single-tenant bridge whose --home argument resolves exactly
    # to this account's isolated home directory. Multi-tenant daemons are only
    # force-terminated when they have zero remaining tenants and fail to exit.
    try {
        $expectedHome = [System.IO.Path]::GetFullPath($homeDir).TrimEnd('\')
        $expectedDaemonHome = [System.IO.Path]::GetFullPath($daemonDir).TrimEnd('\')
        $procs = Get-CimInstance Win32_Process -Filter "Name = 'cpx.exe' OR Name = 'NSCloudDrive.TeraBoxBridge.exe'" -ErrorAction SilentlyContinue
        foreach ($p in $procs) {
            if (-not $p.CommandLine -or -not $p.CommandLine.Contains('terabox-bridge')) { continue }
            if ($p.CommandLine.Contains('--multi-tenant')) {
                $ctrlMatch = [regex]::Match($p.CommandLine, '--control-home\s+"([^"]+)"|--control-home\s+([^\s"]+)')
                $procCtrlHome = if ($ctrlMatch.Success) {
                    $value = if ($ctrlMatch.Groups[1].Success -and $ctrlMatch.Groups[1].Value) { $ctrlMatch.Groups[1].Value } else { $ctrlMatch.Groups[2].Value }
                    try { [System.IO.Path]::GetFullPath($value).TrimEnd('\') } catch { '' }
                } else { '' }
                if (-not [string]::Equals($procCtrlHome, $expectedDaemonHome, [System.StringComparison]::OrdinalIgnoreCase)) { continue }
                $liveInfo = Get-TeraBoxBridgeDaemonHealthInfo -DaemonDirectory $daemonDir -TimeoutSec 1
                if ($liveInfo -and $liveInfo.PSObject.Properties['tenantCount'] -and [int]$liveInfo.tenantCount -gt 0) {
                    # Keep shared multi-tenant daemon alive while other accounts remain mounted
                    continue
                }
                # Wait briefly for graceful self-exit when 0 tenants remain before force-stopping
                $waited = 0
                while ($waited -lt 500) {
                    if (-not (Get-Process -Id ([int]$p.ProcessId) -ErrorAction SilentlyContinue)) { break }
                    Start-Sleep -Milliseconds 50
                    $waited += 50
                }
                if (Get-Process -Id ([int]$p.ProcessId) -ErrorAction SilentlyContinue) {
                    try { Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue } catch { }
                }
                continue
            }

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

    if ($script:RunningBridgeProcesses.ContainsKey($AccountId)) {
        $script:RunningBridgeProcesses.Remove($AccountId)
    }
    if ($script:RunningBridgeProcesses.Count -eq 0) {
        $script:RunningBridgeProcess = $null
    }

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
