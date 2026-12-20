Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot '..\..\scripts\CachePathSafety.ps1')
. (Join-Path $PSScriptRoot '..\models\ConnectionState.ps1')
. (Join-Path $PSScriptRoot 'SettingsManager.ps1')
. (Join-Path $PSScriptRoot '..\providers\ProviderContract.ps1')
. (Join-Path $PSScriptRoot 'TeraBoxBridgeManager.ps1')
. (Join-Path $PSScriptRoot '..\providers\VpsProvider.ps1')
. (Join-Path $PSScriptRoot '..\providers\ProtonDriveProvider.ps1')
. (Join-Path $PSScriptRoot '..\providers\MegaProvider.ps1')
. (Join-Path $PSScriptRoot '..\providers\S3Provider.ps1')

$script:DefaultDriveLetter = 'T'
$script:DefaultCacheDirectory = if ([System.Environment]::OSVersion.Platform -eq [System.PlatformID]::Unix) {
    $cacheHome = if ($env:HOME) { $env:HOME } else { [System.Environment]::GetFolderPath([System.Environment+SpecialFolder]::UserProfile) }
    Join-Path $cacheHome 'CloudCache'
} else {
    'D:\CloudCache'
}
$script:ActiveMountProcesses = @{}
$script:ProviderDriveMapping = @{}
$script:MountProcess = $null
$script:VfsSmoothedSpeeds = @{}
$script:VfsItemSmoothedSpeeds = @{}
$script:DefaultRcdPort = 5579
$script:RcdSessionEntropy = [System.Text.Encoding]::UTF8.GetBytes('NSCloudDrive.RcdSession.v1')
$script:SharedRcdSession = $null
$script:SharedRcdMountSpecs = @{}
$script:SharedRcdStatePathOverride = ''

if (-not ([System.Management.Automation.PSTypeName]'NSCloudDrive.VirtualDriveHelper').Type) {
    try {
        Add-Type -TypeDefinition @"
using System;
using System.IO;
using System.Net;
using System.Text;
using System.Threading;

namespace NSCloudDrive
{
    public static class VirtualDriveHelper
    {
        public static void PrewarmRoot(int rcPort)
        {
            PrewarmRoot(rcPort, null, null, null);
        }

        public static void PrewarmRoot(int rcPort, string rcUser, string rcPass, string fsName)
        {
            if (rcPort <= 0) return;
            ThreadPool.QueueUserWorkItem(_ =>
            {
                try
                {
                    Thread.Sleep(200);
                    HttpWebRequest req = (HttpWebRequest)WebRequest.Create("http://127.0.0.1:" + rcPort + "/vfs/stats");
                    req.Method = "POST";
                    req.ContentType = "application/json";
                    req.Timeout = 4000;
                    if (!string.IsNullOrEmpty(rcUser) || !string.IsNullOrEmpty(rcPass))
                    {
                        string token = Convert.ToBase64String(Encoding.ASCII.GetBytes((rcUser ?? "") + ":" + (rcPass ?? "")));
                        req.Headers["Authorization"] = "Basic " + token;
                    }
                    string payload = string.IsNullOrEmpty(fsName)
                        ? "{}"
                        : "{\"fs\":\"" + fsName.Replace("\\", "\\\\").Replace("\"", "\\\"") + "\"}";
                    byte[] body = Encoding.UTF8.GetBytes(payload);
                    req.ContentLength = body.Length;
                    using (Stream stream = req.GetRequestStream())
                    {
                        stream.Write(body, 0, body.Length);
                    }
                    using (WebResponse resp = req.GetResponse()) { }

                    if (!string.IsNullOrEmpty(fsName) &&
                        (fsName.IndexOf("gdrive", StringComparison.OrdinalIgnoreCase) >= 0 ||
                         fsName.IndexOf("google", StringComparison.OrdinalIgnoreCase) >= 0))
                    {
                        HttpWebRequest refreshReq = (HttpWebRequest)WebRequest.Create("http://127.0.0.1:" + rcPort + "/vfs/refresh");
                        refreshReq.Method = "POST";
                        refreshReq.ContentType = "application/json";
                        refreshReq.Timeout = 4000;
                        if (!string.IsNullOrEmpty(rcUser) || !string.IsNullOrEmpty(rcPass))
                        {
                            string token = Convert.ToBase64String(Encoding.ASCII.GetBytes((rcUser ?? "") + ":" + (rcPass ?? "")));
                            refreshReq.Headers["Authorization"] = "Basic " + token;
                        }
                        string refreshPayload = "{\"fs\":\"" + fsName.Replace("\\", "\\\\").Replace("\"", "\\\"") + "\",\"recursive\":\"true\",\"_async\":\"true\"}";
                        byte[] refreshBody = Encoding.UTF8.GetBytes(refreshPayload);
                        refreshReq.ContentLength = refreshBody.Length;
                        using (Stream rStream = refreshReq.GetRequestStream())
                        {
                            rStream.Write(refreshBody, 0, refreshBody.Length);
                        }
                        using (WebResponse refreshResp = refreshReq.GetResponse()) { }
                    }
                }
                catch { }
            });
        }
    }
}
"@ -ErrorAction SilentlyContinue
    } catch { }
}

if (-not ([System.Management.Automation.PSTypeName]'NSCloudDrive.VirtualDriveKeepAliveHelper').Type) {
    try {
        Add-Type -TypeDefinition @"
using System;
using System.IO;
using System.Net;
using System.Text;
using System.Threading;

namespace NSCloudDrive
{
    public static class VirtualDriveKeepAliveHelper
    {
        public static bool PingRc(int rcPort, int timeoutMs = 2000)
        {
            return PingRc(rcPort, timeoutMs, null, null, null);
        }

        public static bool PingRc(int rcPort, int timeoutMs, string rcUser, string rcPass, string fsName)
        {
            if (rcPort <= 0) return false;
            string authHeader = null;
            if (!string.IsNullOrEmpty(rcUser) || !string.IsNullOrEmpty(rcPass))
            {
                authHeader = "Basic " + Convert.ToBase64String(Encoding.ASCII.GetBytes((rcUser ?? "") + ":" + (rcPass ?? "")));
            }
            try
            {
                HttpWebRequest req = (HttpWebRequest)WebRequest.Create("http://127.0.0.1:" + rcPort + "/vfs/stats");
                req.Method = "POST";
                req.ContentType = "application/json";
                req.Timeout = timeoutMs;
                req.ReadWriteTimeout = timeoutMs;
                if (authHeader != null) req.Headers["Authorization"] = authHeader;
                string payload = string.IsNullOrEmpty(fsName)
                    ? "{}"
                    : "{\"fs\":\"" + fsName.Replace("\\", "\\\\").Replace("\"", "\\\"") + "\"}";
                byte[] body = Encoding.UTF8.GetBytes(payload);
                req.ContentLength = body.Length;
                using (Stream stream = req.GetRequestStream())
                {
                    stream.Write(body, 0, body.Length);
                }
                using (WebResponse resp = req.GetResponse()) { }
                return true;
            }
            catch
            {
                try
                {
                    HttpWebRequest req2 = (HttpWebRequest)WebRequest.Create("http://127.0.0.1:" + rcPort + "/core/version");
                    req2.Method = "POST";
                    req2.ContentType = "application/json";
                    req2.Timeout = timeoutMs;
                    req2.ReadWriteTimeout = timeoutMs;
                    if (authHeader != null) req2.Headers["Authorization"] = authHeader;
                    byte[] body2 = Encoding.UTF8.GetBytes("{}");
                    req2.ContentLength = body2.Length;
                    using (Stream stream2 = req2.GetRequestStream())
                    {
                        stream2.Write(body2, 0, body2.Length);
                    }
                    using (WebResponse resp2 = req2.GetResponse()) { }
                    return true;
                }
                catch
                {
                    return false;
                }
            }
        }

        public static void PingRcAsync(int rcPort, int timeoutMs = 2000)
        {
            PingRcAsync(rcPort, timeoutMs, null, null, null);
        }

        public static void PingRcAsync(int rcPort, int timeoutMs, string rcUser, string rcPass, string fsName)
        {
            if (rcPort <= 0) return;
            ThreadPool.QueueUserWorkItem(_ =>
            {
                PingRc(rcPort, timeoutMs, rcUser, rcPass, fsName);
            });
        }

        public static bool PingDriveRoot(string driveRoot)
        {
            if (string.IsNullOrEmpty(driveRoot)) return false;
            try
            {
                DirectoryInfo di = new DirectoryInfo(driveRoot);
                if (di.Exists)
                {
                    var attr = di.Attributes;
                    return true;
                }
                return false;
            }
            catch
            {
                return false;
            }
        }

        public static void PingDriveRootAsync(string driveRoot)
        {
            if (string.IsNullOrEmpty(driveRoot)) return;
            ThreadPool.QueueUserWorkItem(_ =>
            {
                PingDriveRoot(driveRoot);
            });
        }
    }
}
"@ -ErrorAction SilentlyContinue
    } catch { }
}

function Test-IsLinuxOperatingSystem {
    $linuxVar = Get-Variable -Name 'IsLinux' -ValueOnly -ErrorAction SilentlyContinue
    if ($null -ne $linuxVar) { return [bool]$linuxVar }
    if ([System.Environment]::OSVersion.Platform -eq [System.PlatformID]::Unix) { return $true }
    return $false
}

function Format-SafeProcessArgument([string]$Argument) {
    if ([string]::IsNullOrEmpty($Argument)) { return '""' }
    if ($Argument -notmatch '[\s"\\]') { return $Argument }
    $escaped = [regex]::Replace($Argument, '(\\+)(")', '$1$1\"')
    $escaped = [regex]::Replace($escaped, '(\\+)$', '$1$1')
    $escaped = $escaped -replace '"', '\"'
    return "`"$escaped`""
}

function Find-RcloneBinary([string]$CustomPath = '') {
    if (-not [string]::IsNullOrEmpty($CustomPath) -and (Test-Path -LiteralPath $CustomPath -PathType Leaf)) {
        return $CustomPath
    }

    $onLinux = Test-IsLinuxOperatingSystem

    $candidates = @()
    if ($env:RCLONE_EXE_PATH) {
        $candidates += $env:RCLONE_EXE_PATH
    }

    $baseDataDir = if (Get-Command 'Get-NSCloudDriveDataRoot' -ErrorAction SilentlyContinue) {
        Get-NSCloudDriveDataRoot
    } elseif ($env:LOCALAPPDATA) {
        Join-Path $env:LOCALAPPDATA 'NSCloudDrive'
    } else {
        $homeDir = if ($env:HOME) { $env:HOME } else { [System.Environment]::GetFolderPath([System.Environment+SpecialFolder]::UserProfile) }
        Join-Path $homeDir '.local/share/nsclouddrive'
    }

    if ($onLinux) {
        $candidates += '/usr/bin/rclone'
        $candidates += '/usr/local/bin/rclone'
        $candidates += '/bin/rclone'
        $homeDir = if ($env:HOME) { $env:HOME } else { [System.Environment]::GetFolderPath([System.Environment+SpecialFolder]::UserProfile) }
        $candidates += (Join-Path $homeDir '.local/bin/rclone')
        $candidates += (Join-Path $baseDataDir 'tools/rclone/rclone')
        $onPath = Get-Command 'rclone' -ErrorAction SilentlyContinue
        if ($onPath) { $candidates += $onPath.Source }
    } else {
        $candidates += (Join-Path $baseDataDir 'tools\rclone\rclone.exe')
        $candidates += (Join-Path $baseDataDir 'builds\rclone-extra-v1.75.2-extra\rclone.exe')
        if ($env:USERPROFILE) {
            $candidates += (Join-Path $env:USERPROFILE 'Downloads\CloudPlayX\tools\rclone\rclone.exe')
            $candidates += (Join-Path $env:USERPROFILE 'Downloads\CloudPlayX_extracted\CloudPlayX\tools\rclone\rclone.exe')
        }
        $onPath = Get-Command 'rclone.exe' -ErrorAction SilentlyContinue
        if ($onPath) { $candidates += $onPath.Source }
        $onPathBare = Get-Command 'rclone' -ErrorAction SilentlyContinue
        if ($onPathBare) { $candidates += $onPathBare.Source }
    }

    foreach ($candidate in $candidates) {
        if ($candidate -and (Test-Path -LiteralPath $candidate -PathType Leaf)) {
            return $candidate
        }
    }
    return $null
}

function Get-VerifiedRclonePath([string]$CustomPath = '') {
    $r = Find-RcloneBinary -CustomPath $CustomPath
    if ($r -and (Test-Path -LiteralPath $r -PathType Leaf)) {
        return $r
    }
    return $null
}

function Test-WinFspInstalled {
    $onLinux = Test-IsLinuxOperatingSystem

    if ($onLinux) {
        $fuseCmd = Get-Command 'fusermount3', 'fusermount' -ErrorAction SilentlyContinue
        if ($fuseCmd) { return $true }
        foreach ($p in @('/bin/fusermount3', '/usr/bin/fusermount3', '/bin/fusermount', '/usr/bin/fusermount')) {
            if (Test-Path -LiteralPath $p) { return $true }
        }
        if (Test-Path -LiteralPath '/dev/fuse') { return $true }
        return $false
    }

    $paths = @(
        'C:\Program Files (x86)\WinFsp\bin\winfsp-x64.dll',
        'C:\Program Files\WinFsp\bin\winfsp-x64.dll'
    )
    foreach ($path in $paths) {
        if (Test-Path -LiteralPath $path) { return $true }
    }

    # Check WinFsp registry keys for custom install locations
    $regKeys = @(
        'HKLM:\Software\WOW6432Node\WinFsp',
        'HKLM:\Software\WinFsp'
    )
    foreach ($regKey in $regKeys) {
        if (Test-Path -LiteralPath $regKey) {
            try {
                $installDir = (Get-ItemProperty -LiteralPath $regKey -Name 'InstallDir' -ErrorAction SilentlyContinue).InstallDir
                if ($installDir -and (Test-Path -LiteralPath (Join-Path $installDir 'bin\winfsp-x64.dll'))) {
                    return $true
                }
            } catch { }
        }
    }

    # Check service status
    $svc = Get-Service -Name 'WinFsp.Launcher' -ErrorAction SilentlyContinue
    if ($svc -and $svc.Status -eq 'Running') {
        return $true
    }

    return $false
}

function Test-DriveLetterAvailable([string]$DriveLetter) {
    if ([string]::IsNullOrEmpty($DriveLetter)) { return $false }
    $letter = $DriveLetter.ToUpperInvariant().TrimEnd(':').TrimEnd('\')
    if ($letter.Length -ne 1) { return $false }
    $path = "$letter`:\"
    $used = [System.IO.DriveInfo]::GetDrives().Name -contains $path
    return (-not $used)
}

function Set-SharedRcdSessionStatePathOverride {
    [CmdletBinding()]
    param([AllowNull()][string]$Path = '')
    $script:SharedRcdStatePathOverride = if ($Path) { $Path } else { '' }
}

function Get-SharedRcdSessionStatePath {
    if (-not [string]::IsNullOrWhiteSpace($script:SharedRcdStatePathOverride)) {
        return $script:SharedRcdStatePathOverride
    }
    $onLinux = Test-IsLinuxOperatingSystem
    if ($onLinux) {
        $dataRoot = if (Get-Command 'Get-NSCloudDriveDataRoot' -ErrorAction SilentlyContinue) {
            Get-NSCloudDriveDataRoot
        } else {
            $homeDir = if ($env:HOME) { $env:HOME } else { [System.Environment]::GetFolderPath([System.Environment+SpecialFolder]::UserProfile) }
            Join-Path $homeDir '.local/share/nsclouddrive'
        }
        return (Join-Path (Join-Path $dataRoot 'runtime') 'rcd-session.json')
    }
    $winRoot = if (Get-Command 'Get-NSCloudDriveDataRoot' -ErrorAction SilentlyContinue) {
        Get-NSCloudDriveDataRoot
    } elseif ($env:LOCALAPPDATA) {
        Join-Path $env:LOCALAPPDATA 'NSCloudDrive'
    } else {
        Join-Path ([System.IO.Path]::GetTempPath()) 'NSCloudDrive'
    }
    return (Join-Path (Join-Path $winRoot 'runtime') 'rcd-session.key')
}

function New-EphemeralRcdCredentials {
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try {
        $uBytes = [byte[]]::new(8)
        $pBytes = [byte[]]::new(24)
        $rng.GetBytes($uBytes)
        $rng.GetBytes($pBytes)
        $user = 'nscd_' + ([BitConverter]::ToString($uBytes).Replace('-', '').ToLowerInvariant())
        $pass = [Convert]::ToBase64String($pBytes).Replace('+', '-').Replace('/', '_').TrimEnd('=')
        return @{ User = $user; Pass = $pass }
    } finally {
        $rng.Dispose()
    }
}

function Get-FreeLoopbackPort {
    [CmdletBinding()]
    param([int]$PreferredPort = 0)

    if ($PreferredPort -ge 1 -and $PreferredPort -le 65535) {
        $probe = $null
        try {
            $probe = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, $PreferredPort)
            $probe.Start()
            return $PreferredPort
        } catch {
        } finally {
            if ($probe) { try { $probe.Stop() } catch { } }
        }
    }

    $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
    try {
        $listener.Start()
        return [int]$listener.LocalEndpoint.Port
    } finally {
        try { $listener.Stop() } catch { }
    }
}

function ConvertTo-PlainHashtableRecursive {
    param([object]$InputObject)
    if ($null -eq $InputObject) { return $null }
    if ($InputObject -is [System.Collections.IDictionary]) {
        $ht = @{}
        foreach ($k in $InputObject.Keys) {
            $ht[[string]$k] = ConvertTo-PlainHashtableRecursive $InputObject[$k]
        }
        return $ht
    }
    if ($InputObject -is [System.Management.Automation.PSCustomObject]) {
        $ht = @{}
        foreach ($prop in $InputObject.PSObject.Properties) {
            $ht[[string]$prop.Name] = ConvertTo-PlainHashtableRecursive $prop.Value
        }
        return $ht
    }
    if ($InputObject -is [System.Collections.IEnumerable] -and $InputObject -isnot [string]) {
        $list = [System.Collections.Generic.List[object]]::new()
        foreach ($item in $InputObject) {
            $list.Add((ConvertTo-PlainHashtableRecursive $item))
        }
        return ,$list.ToArray()
    }
    return $InputObject
}

function Set-RestrictiveKeyFileAcl {
    param([Parameter(Mandatory = $true)][string]$Path)

    if ([string]::IsNullOrWhiteSpace($Path) -or -not (Test-Path -LiteralPath $Path -PathType Leaf)) { return }
    if (Test-IsLinuxOperatingSystem) {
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

function Save-SharedRcdSessionState {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][hashtable]$Session)

    $mountsCopy = @{}
    if ($Session.ContainsKey('Mounts') -and $Session['Mounts'] -is [System.Collections.IDictionary]) {
        foreach ($mk in @($Session['Mounts'].Keys)) {
            $m = $Session['Mounts'][$mk]
            if ($m -is [System.Collections.IDictionary]) {
                $mountsCopy[[string]$mk] = @{
                    MountKey = [string]($m['MountKey'])
                    UniqueRemoteName = [string]($m['UniqueRemoteName'])
                    RemoteName = [string]($m['RemoteName'])
                    ProviderId = [string]($m['ProviderId'])
                    AccountId = [string]($m['AccountId'])
                    DriveLetter = [string]($m['DriveLetter'])
                    DriveRoot = [string]($m['DriveRoot'])
                    MountPoint = [string]($m['MountPoint'])
                    VolumeLabel = [string]($m['VolumeLabel'])
                    ReadOnly = [bool]($m['ReadOnly'])
                    CacheDirectory = [string]($m['CacheDirectory'])
                    CacheMaxGigabytes = [int]($m['CacheMaxGigabytes'])
                    InitialBwLimit = [string]($m['InitialBwLimit'])
                    VfsCacheMaxAge = [string]($m['VfsCacheMaxAge'])
                    Fs = [string]($m['Fs'])
                    DiskCachePath = [string]($m['DiskCachePath'])
                    DiskCacheMetaPath = [string]($m['DiskCacheMetaPath'])
                    MountedAtUtc = [string]($m['MountedAtUtc'])
                }
            }
        }
    }

    $persisted = [ordered]@{
        Pid = [int]$Session['Pid']
        Port = [int]$Session['Port']
        User = [string]$Session['User']
        Pass = [string]$Session['Pass']
        CacheDirectory = [string]$Session['CacheDirectory']
        LogPath = [string]$Session['LogPath']
        StartedAtUtc = [string]$Session['StartedAtUtc']
        Mounts = $mountsCopy
    }

    $script:SharedRcdSession = ConvertTo-PlainHashtableRecursive $persisted
    $statePath = Get-SharedRcdSessionStatePath
    $stateDir = Split-Path -Path $statePath -Parent
    if ($stateDir -and -not (Test-Path -LiteralPath $stateDir -PathType Container)) {
        [void][System.IO.Directory]::CreateDirectory($stateDir)
    }

    $json = ConvertTo-Json -InputObject $persisted -Depth 8 -Compress
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($json)
    if (Test-IsLinuxOperatingSystem) {
        [System.IO.File]::WriteAllBytes($statePath, $bytes)
        try { & chmod 600 $statePath 2>$null } catch { }
    } else {
        Add-Type -AssemblyName System.Security -ErrorAction SilentlyContinue
        $enc = [System.Security.Cryptography.ProtectedData]::Protect(
            $bytes,
            $script:RcdSessionEntropy,
            [System.Security.Cryptography.DataProtectionScope]::CurrentUser
        )
        $tempPath = "$statePath.tmp." + [Guid]::NewGuid().ToString('N')
        [System.IO.File]::WriteAllBytes($tempPath, $enc)
        Set-RestrictiveKeyFileAcl -Path $tempPath
        [System.IO.File]::Copy($tempPath, $statePath, $true)
        Set-RestrictiveKeyFileAcl -Path $statePath
        [System.IO.File]::Delete($tempPath)
    }
    return $script:SharedRcdSession
}

function Clear-SharedRcdSessionState {
    $script:SharedRcdSession = $null
    $statePath = Get-SharedRcdSessionStatePath
    if ($statePath -and (Test-Path -LiteralPath $statePath -PathType Leaf)) {
        try { [System.IO.File]::Delete($statePath) } catch { }
    }
}

function Read-PersistedSharedRcdSessionState {
    $statePath = Get-SharedRcdSessionStatePath
    if (-not $statePath -or -not (Test-Path -LiteralPath $statePath -PathType Leaf)) {
        return $null
    }
    try {
        $rawBytes = [System.IO.File]::ReadAllBytes($statePath)
        if ($rawBytes.Length -eq 0) { return $null }
        $plainBytes = if (Test-IsLinuxOperatingSystem) {
            $rawBytes
        } else {
            Add-Type -AssemblyName System.Security -ErrorAction SilentlyContinue
            [System.Security.Cryptography.ProtectedData]::Unprotect(
                $rawBytes,
                $script:RcdSessionEntropy,
                [System.Security.Cryptography.DataProtectionScope]::CurrentUser
            )
        }
        $jsonText = [System.Text.Encoding]::UTF8.GetString($plainBytes)
        $parsed = $jsonText | ConvertFrom-Json -ErrorAction Stop
        $state = ConvertTo-PlainHashtableRecursive $parsed
        if (-not $state.ContainsKey('Mounts') -or $null -eq $state['Mounts']) {
            $state['Mounts'] = @{}
        }
        return $state
    } catch {
        return $null
    }
}

function Test-SharedRcdProcessAlive {
    param([int]$ProcessId)
    if ($ProcessId -le 0) { return $false }
    try {
        $p = Get-Process -Id $ProcessId -ErrorAction Stop
        if ($null -eq $p -or $p.HasExited) { return $false }
        return ($p.ProcessName -match '(?i)^rclone')
    } catch {
        return $false
    }
}

function Get-SharedRcdSessionState {
    [CmdletBinding()]
    param([switch]$IncludeStopped)

    $candidate = $null
    if ($script:SharedRcdSession -is [System.Collections.IDictionary]) {
        $candidate = $script:SharedRcdSession
    } else {
        $candidate = Read-PersistedSharedRcdSessionState
        if ($candidate -is [System.Collections.IDictionary]) {
            $script:SharedRcdSession = $candidate
        }
    }

    if ($null -eq $candidate) { return $null }
    if ($IncludeStopped) { return $candidate }

    $pidVal = if ($candidate.ContainsKey('Pid')) { [int]$candidate['Pid'] } else { 0 }
    if (-not (Test-SharedRcdProcessAlive -ProcessId $pidVal)) {
        return $null
    }
    return $candidate
}

function Invoke-VirtualDriveRcRequest {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][int]$Port,
        [Parameter(Mandatory = $true)][string]$Method,
        [object]$Body = @{},
        [string]$User = '',
        [string]$Pass = '',
        [int]$TimeoutSec = 3
    )

    if ($Port -le 0) { throw 'A valid RC port is required.' }

    if ([string]::IsNullOrEmpty($User) -and [string]::IsNullOrEmpty($Pass)) {
        $sess = Get-SharedRcdSessionState
        if ($sess -and [int]$sess['Port'] -eq $Port) {
            $User = [string]$sess['User']
            $Pass = [string]$sess['Pass']
        }
    }

    $headers = @{}
    if (-not [string]::IsNullOrEmpty($User) -or -not [string]::IsNullOrEmpty($Pass)) {
        $pair = [Convert]::ToBase64String([System.Text.Encoding]::ASCII.GetBytes("${User}:${Pass}"))
        $headers['Authorization'] = "Basic $pair"
    }

    $jsonBody = if ($Body -is [string]) {
        if ([string]::IsNullOrWhiteSpace($Body)) { '{}' } else { $Body }
    } elseif ($null -eq $Body) {
        '{}'
    } else {
        ConvertTo-Json -InputObject $Body -Depth 10 -Compress
    }

    $cleanMethod = $Method.TrimStart('/')
    $uri = "http://127.0.0.1:$Port/$cleanMethod"
    return Invoke-RestMethod -Uri $uri -Method Post -Headers $headers -ContentType 'application/json' -Body $jsonBody -TimeoutSec $TimeoutSec -ErrorAction Stop
}

function Resolve-VirtualDriveRemoteName {
    [CmdletBinding()]
    param(
        [string]$RemoteName = '',
        [string]$ProviderId = '',
        [string]$AccountId = ''
    )

    $rawProvider = if (-not [string]::IsNullOrWhiteSpace($ProviderId)) { $ProviderId.Trim() } elseif (-not [string]::IsNullOrWhiteSpace($RemoteName)) { $RemoteName.Trim() } else { 'cloud' }
    $cleanProvider = [regex]::Replace($rawProvider, '[^a-zA-Z0-9_\-]', '_')

    if (-not [string]::IsNullOrWhiteSpace($AccountId)) {
        $cleanAccount = [regex]::Replace($AccountId.Trim(), '[^a-zA-Z0-9_\-]', '_')
        if ($cleanAccount.StartsWith("${cleanProvider}_", [System.StringComparison]::OrdinalIgnoreCase)) {
            return $cleanAccount
        }
        return "${cleanProvider}_${cleanAccount}"
    }

    $baseName = if (-not [string]::IsNullOrWhiteSpace($RemoteName)) { $RemoteName.Trim() } else { $cleanProvider }
    return ([regex]::Replace($baseName, '[^a-zA-Z0-9_\-]', '_'))
}

function ConvertFrom-RcloneEnvironmentToConfigSpec {
    [CmdletBinding()]
    param(
        [string]$RemoteName = '',
        [string]$ProviderId = '',
        [string]$UniqueRemoteName = '',
        [hashtable]$EnvironmentVariables = @{}
    )

    $resolvedProvider = if (-not [string]::IsNullOrWhiteSpace($ProviderId)) { $ProviderId } else { $RemoteName }
    $safeRemote = [regex]::Replace(([string]$RemoteName).ToUpperInvariant(), '[^A-Z0-9_]', '_')
    $safeProvider = [regex]::Replace(([string]$resolvedProvider).ToUpperInvariant(), '[^A-Z0-9_]', '_')
    $safeUnique = [regex]::Replace(([string]$UniqueRemoteName).ToUpperInvariant(), '[^A-Z0-9_]', '_')

    $prefixes = [System.Collections.Generic.List[string]]::new()
    foreach ($prefixBase in @($safeUnique, $safeRemote, $safeProvider)) {
        if (-not [string]::IsNullOrWhiteSpace($prefixBase)) {
            $pfx = "RCLONE_CONFIG_${prefixBase}_"
            if (-not $prefixes.Contains($pfx)) { $prefixes.Add($pfx) }
        }
    }

    $remoteType = ''
    $parameters = @{}
    $nonConfigEnv = @{}

    if ($EnvironmentVariables) {
        foreach ($k in @($EnvironmentVariables.Keys)) {
            $strKey = [string]$k
            $upperKey = $strKey.ToUpperInvariant()
            $propName = ''
            $isConfigVar = $false

            foreach ($pfx in $prefixes) {
                if ($upperKey.StartsWith($pfx, [System.StringComparison]::OrdinalIgnoreCase)) {
                    $propName = $strKey.Substring($pfx.Length).ToLowerInvariant()
                    $isConfigVar = $true
                    break
                }
            }

            if (-not $isConfigVar -and $upperKey -match '^RCLONE_CONFIG_[A-Z0-9_]+_([A-Z0-9_]+)$') {
                # Fallback if caller used a custom remote name inside EnvironmentVariables
                $propName = $Matches[1].ToLowerInvariant()
                $isConfigVar = $true
            } elseif (-not $isConfigVar -and $upperKey -match '^RCLONE_CONFIG_(TYPE|SCOPE|TOKEN|CLIENT_ID|CLIENT_SECRET|ROOT_FOLDER_ID|URL|VENDOR|USER|PASS|COOKIE|JS_TOKEN|HOST|PORT|KEY_FILE|KEY_PEM|KEY_FILE_PASS|PATH_OVERRIDE|ASK_PASSWORD|PIN_HOST_KEY|USERNAME|PASSWORD|2FA|MAILBOX_PASSWORD|ENABLE_CACHING|ORIGINAL_FILE_SIZE|PROVIDER|ACCESS_KEY_ID|SECRET_ACCESS_KEY|ENDPOINT|REGION)$') {
                $propName = $Matches[1].ToLowerInvariant()
                $isConfigVar = $true
            }

            if ($isConfigVar -and -not [string]::IsNullOrEmpty($propName)) {
                $val = [string]$EnvironmentVariables[$k]
                if ($propName -eq 'type') {
                    $remoteType = $val
                } else {
                    $parameters[$propName] = $val
                }
            } else {
                $nonConfigEnv[$strKey] = [string]$EnvironmentVariables[$k]
            }
        }
    }

    if ([string]::IsNullOrWhiteSpace($remoteType)) {
        switch -Regex ($resolvedProvider.ToLowerInvariant()) {
            '^(gdrive|google)' { $remoteType = 'drive'; break }
            '^terabox' { $remoteType = if (Test-IsLinuxOperatingSystem) { 'terabox' } else { 'webdav' }; break }
            '^vps' { $remoteType = 'sftp'; break }
            '^proton' { $remoteType = 'protondrive'; break }
            '^mega' { $remoteType = 'mega'; break }
            '^s3' { $remoteType = 's3'; break }
        }
    }

    if ($remoteType -eq 'drive') {
        if (-not $parameters.ContainsKey('chunk_size')) { $parameters['chunk_size'] = '32M' }
        if (-not $parameters.ContainsKey('upload_cutoff')) { $parameters['upload_cutoff'] = '32M' }
        if (-not $parameters.ContainsKey('pacer_min_sleep')) { $parameters['pacer_min_sleep'] = '10ms' }
    }

    return [ordered]@{
        Type = $remoteType
        Parameters = $parameters
        NonConfigEnv = $nonConfigEnv
    }
}

function ConvertTo-RcloneDurationNanoseconds {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$Duration)

    if ($Duration -notmatch '^([1-9][0-9]*)(ms|s|m|h|d|w)$') {
        throw "Invalid rclone duration '$Duration'."
    }
    $val = [int64]$Matches[1]
    $unit = $Matches[2]
    $mult = switch ($unit) {
        'ms' { 1000000L }
        's'  { 1000000000L }
        'm'  { 60000000000L }
        'h'  { 3600000000000L }
        'd'  { 86400000000000L }
        'w'  { 604800000000000L }
    }
    return ([int64]($val * $mult))
}

function Build-RcloneSharedDaemonArguments {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][int]$Port,
        [Parameter(Mandatory = $true)][string]$User,
        [Parameter(Mandatory = $true)][string]$Pass,
        [string]$CacheDirectory = $script:DefaultCacheDirectory,
        [string]$LogFile = '',
        [string]$InitialBwLimit = ''
    )

    if ($Port -lt 1 -or $Port -gt 65535) { throw 'RC port must be between 1 and 65535.' }
    if ([string]::IsNullOrWhiteSpace($User) -or [string]::IsNullOrWhiteSpace($Pass)) {
        throw 'Authenticated RC user and password are required for rclone rcd.'
    }

    $onLinux = Test-IsLinuxOperatingSystem
    $nullConfigPath = if ($onLinux) { '/dev/null' } else { 'NUL' }
    $safeCache = Resolve-SafeCacheDirectory $CacheDirectory

    $args = @(
        'rcd',
        '--rc-addr', "127.0.0.1:$Port",
        '--rc-user', $User,
        '--rc-pass', $Pass,
        '--config', $nullConfigPath,
        '--cache-dir', $safeCache,
        '--links',
        '--ask-password=false',
        '--buffer-size', '16M',
        '--transfers', '4',
        '--log-level', 'ERROR'
    )

    if (-not [string]::IsNullOrEmpty($InitialBwLimit) -and $InitialBwLimit -ne 'off') {
        $args += @('--bwlimit', $InitialBwLimit)
    }
    if (-not [string]::IsNullOrEmpty($LogFile)) {
        $args += @('--log-file', $LogFile)
    }

    return $args
}

function Get-SharedRcdMountList {
    [CmdletBinding()]
    param([hashtable]$Session = $null)

    $sess = if ($Session) { $Session } else { Get-SharedRcdSessionState }
    if (-not $sess) { return @() }
    try {
        $resp = Invoke-VirtualDriveRcRequest -Port ([int]$sess['Port']) -Method 'mount/listmounts' -Body @{} -User ([string]$sess['User']) -Pass ([string]$sess['Pass']) -TimeoutSec 2
        if ($resp -and $resp.PSObject.Properties['mountPoints'] -and $resp.mountPoints) {
            return @($resp.mountPoints)
        }
    } catch { }
    return @()
}

function Stop-VirtualDriveSharedDaemonProcess {
    [CmdletBinding()]
    param([hashtable]$Session = $null)

    $sess = if ($Session) { $Session } else { Get-SharedRcdSessionState }
    if (-not $sess) {
        Clear-SharedRcdSessionState
        return $true
    }

    $port = [int]$sess['Port']
    $user = [string]$sess['User']
    $pass = [string]$sess['Pass']
    $pidVal = [int]$sess['Pid']

    try { $null = Invoke-VirtualDriveRcRequest -Port $port -Method 'mount/unmountall' -Body @{} -User $user -Pass $pass -TimeoutSec 3 } catch { }
    try { $null = Invoke-VirtualDriveRcRequest -Port $port -Method 'core/quit' -Body @{} -User $user -Pass $pass -TimeoutSec 2 } catch { }

    if ($pidVal -gt 0) {
        try {
            $proc = Get-Process -Id $pidVal -ErrorAction SilentlyContinue
            if ($proc -and -not $proc.HasExited) {
                if (-not $proc.WaitForExit(3000)) {
                    $proc.Kill()
                    $proc.WaitForExit(3000) | Out-Null
                }
            }
        } catch { }
    }

    Clear-SharedRcdSessionState
    return $true
}

function Ensure-VirtualDriveSharedDaemon {
    [CmdletBinding()]
    param(
        [string]$CacheDirectory = $script:DefaultCacheDirectory,
        [string]$RclonePath = '',
        [hashtable]$EnvironmentVariables = @{},
        [string]$InitialBwLimit = '',
        [int]$TimeoutSeconds = 15
    )

    if ([string]::IsNullOrWhiteSpace($RclonePath)) {
        $RclonePath = Find-RcloneBinary
    }
    if ([string]::IsNullOrWhiteSpace($RclonePath)) {
        throw 'No valid rclone executable found on this machine.'
    }
    if ([string]::IsNullOrWhiteSpace($CacheDirectory)) {
        $CacheDirectory = $script:DefaultCacheDirectory
    }
    $safeCache = Resolve-SafeCacheDirectory $CacheDirectory

    $mutex = [System.Threading.Mutex]::new($false, 'Local\NSCloudDrive_SharedRcdMutex')
    $acquired = $false
    try {
        try {
            $acquired = $mutex.WaitOne(15000)
        } catch [System.Threading.AbandonedMutexException] {
            $acquired = $true
        }
        if (-not $acquired) {
            throw 'Timed out waiting for shared rclone daemon lock.'
        }

        $existing = Get-SharedRcdSessionState
        if ($existing) {
            $alive = $false
            try {
                $null = Invoke-VirtualDriveRcRequest -Port ([int]$existing['Port']) -Method 'core/version' -Body @{} -User ([string]$existing['User']) -Pass ([string]$existing['Pass']) -TimeoutSec 2
                $alive = $true
            } catch { }

            if ($alive) {
                $existingCache = ConvertTo-NormalizedFullPath -Path ([string]$existing['CacheDirectory'])
                $targetCache = ConvertTo-NormalizedFullPath -Path $safeCache
                if ([string]::Equals($existingCache, $targetCache, [System.StringComparison]::OrdinalIgnoreCase)) {
                    return $existing
                }
                $liveMounts = @(Get-SharedRcdMountList -Session $existing)
                if ($liveMounts.Count -gt 0) {
                    return $existing
                }
                Stop-VirtualDriveSharedDaemonProcess -Session $existing | Out-Null
            } else {
                # Stale/hung daemon with dead RC; kill it cleanly if process still exists
                $stalePid = [int]$existing['Pid']
                if ($stalePid -gt 0) {
                    try { Stop-Process -Id $stalePid -Force -ErrorAction SilentlyContinue } catch { }
                }
                Clear-SharedRcdSessionState
            }
        }

        $logDir = if (Get-Command 'Get-NSCloudDriveDataRoot' -ErrorAction SilentlyContinue) {
            Join-Path (Get-NSCloudDriveDataRoot) 'logs'
        } elseif ($env:LOCALAPPDATA) {
            Join-Path $env:LOCALAPPDATA 'NSCloudDrive\logs'
        } else {
            $homeDir = if ($env:HOME) { $env:HOME } else { [System.Environment]::GetFolderPath([System.Environment+SpecialFolder]::UserProfile) }
            Join-Path $homeDir '.local/share/nsclouddrive/logs'
        }
        if (-not (Test-Path -LiteralPath $logDir -PathType Container)) {
            [void](New-Item -ItemType Directory -Path $logDir -Force)
        }
        $logPath = Join-Path $logDir 'rclone-rcd.log'
        if (Test-Path -LiteralPath $logPath -PathType Leaf) {
            try {
                $fi = [System.IO.FileInfo]::new($logPath)
                if ($fi.Length -gt 5MB) {
                    $oldLog = Join-Path $logDir 'rclone-rcd.1.log'
                    Move-Item -LiteralPath $logPath -Destination $oldLog -Force -ErrorAction SilentlyContinue
                }
            } catch { }
        }

        $creds = New-EphemeralRcdCredentials
        $rcPort = Get-FreeLoopbackPort -PreferredPort $script:DefaultRcdPort
        $rcdArgs = Build-RcloneSharedDaemonArguments -Port $rcPort -User $creds.User -Pass $creds.Pass -CacheDirectory $safeCache -LogFile $logPath -InitialBwLimit $InitialBwLimit

        $psi = [System.Diagnostics.ProcessStartInfo]::new()
        $psi.FileName = $RclonePath
        $psi.Arguments = ($rcdArgs | ForEach-Object { Format-SafeProcessArgument $_ }) -join ' '
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        $psi.RedirectStandardError = $false

        # Go runtime memory-release tuning so unused heap pages return to OS automatically
        $goDebug = if ($env:NSCD_RCLONE_GODEBUG) { $env:NSCD_RCLONE_GODEBUG } else { 'madvdontneed=1' }
        $goGc = if ($env:NSCD_RCLONE_GOGC) { $env:NSCD_RCLONE_GOGC } else { '35' }
        $goMemLimit = if ($env:NSCD_RCLONE_GOMEMLIMIT) { $env:NSCD_RCLONE_GOMEMLIMIT } else { '96MiB' }
        $psi.EnvironmentVariables['GODEBUG'] = $goDebug
        $psi.EnvironmentVariables['GOGC'] = $goGc
        $psi.EnvironmentVariables['GOMEMLIMIT'] = $goMemLimit

        if ($EnvironmentVariables) {
            foreach ($key in @($EnvironmentVariables.Keys)) {
                $strKey = [string]$key
                if ($strKey -match '(?i)^RCLONE_CONFIG_') { continue }
                $psi.EnvironmentVariables[$strKey] = [string]$EnvironmentVariables[$key]
            }
        }

        $proc = [System.Diagnostics.Process]::Start($psi)
        if ($null -eq $proc) {
            throw 'Failed to start shared rclone rcd process.'
        }

        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $ready = $false
        while ($sw.Elapsed.TotalSeconds -lt $TimeoutSeconds) {
            if ($proc.HasExited) {
                $err = ''
                if (Test-Path -LiteralPath $logPath -PathType Leaf) {
                    try { $err = (Get-Content -LiteralPath $logPath -Tail 20 -ErrorAction SilentlyContinue) -join "`n" } catch { }
                }
                throw "rclone rcd exited prematurely (exit code $($proc.ExitCode)): $err"
            }
            try {
                $null = Invoke-VirtualDriveRcRequest -Port $rcPort -Method 'core/version' -Body @{} -User $creds.User -Pass $creds.Pass -TimeoutSec 1
                $ready = $true
                break
            } catch { }
            [System.Threading.Thread]::Sleep(150)
        }

        if (-not $ready) {
            try { $proc.Kill(); $proc.WaitForExit(3000) | Out-Null } catch { }
            throw "Timed out waiting for shared rclone rcd RC endpoint on 127.0.0.1:$rcPort."
        }

        $newSession = @{
            Pid = [int]$proc.Id
            Port = [int]$rcPort
            User = [string]$creds.User
            Pass = [string]$creds.Pass
            CacheDirectory = $safeCache
            LogPath = $logPath
            StartedAtUtc = [DateTime]::UtcNow.ToString('o')
            Mounts = @{}
        }
        return (Save-SharedRcdSessionState -Session $newSession)
    } finally {
        if ($acquired) { try { $mutex.ReleaseMutex() } catch { } }
        $mutex.Dispose()
    }
}

function Get-VirtualDriveRcPort([string]$DriveLetter, [string]$AccountId = '', [string]$ProviderId = '') {
    if ($AccountId -or $ProviderId) {
        $mountKey = if ($AccountId) { $AccountId } else { $ProviderId }
        $mountProcess = Find-ActiveMountProcess -DriveLetter $DriveLetter -MountKey $mountKey
        if (-not $mountProcess -or [bool]$mountProcess.OwnershipUnknown -or [int]$mountProcess.RcPort -lt 1) { return 0 }
        return [int]$mountProcess.RcPort
    }
    if (-not [string]::IsNullOrWhiteSpace($DriveLetter)) {
        $mountProcess = Find-ActiveMountProcess -DriveLetter $DriveLetter
        if ($mountProcess -and -not [bool]$mountProcess.OwnershipUnknown -and [int]$mountProcess.RcPort -gt 0) {
            return [int]$mountProcess.RcPort
        }
    }
    if ([string]::IsNullOrWhiteSpace($DriveLetter)) { return 5580 }
    $letter = $DriveLetter.ToUpperInvariant().TrimEnd(':').TrimEnd('\')
    if ($letter.Length -ne 1) { return 5580 }
    return 5580 + ([int]$letter[0] - [int][char]'A')
}

function Test-VirtualDriveFilesystem([string]$DriveRoot, [int]$TimeoutSeconds = 5) {
    if ($TimeoutSeconds -lt 1 -or $TimeoutSeconds -gt 30) { throw 'Filesystem check timeout must be between 1 and 30 seconds.' }

    $onLinux = Test-IsLinuxOperatingSystem

    if ($onLinux) {
        if ([string]::IsNullOrWhiteSpace($DriveRoot) -or -not (Test-Path -LiteralPath $DriveRoot -PathType Container)) {
            return [ordered]@{ Success = $false; State = 'Unavailable'; Error = "Directory '$DriveRoot' does not exist." }
        }
        try {
            $null = [System.IO.Directory]::EnumerateFileSystemEntries($DriveRoot)
            return [ordered]@{ Success = $true; State = 'Accessible'; Error = $null }
        } catch {
            return [ordered]@{ Success = $false; State = 'Unavailable'; Error = $_.Exception.Message }
        }
    }

    if ($DriveRoot -notmatch '^[A-Za-z]:\\$') { throw 'A valid drive root is required for the filesystem check.' }

    # Enumerate the root in a child process so a stalled WinFsp callback cannot
    # hold the WPF dispatcher or this worker forever. The directory output is
    # discarded; only the process result is used as the accessibility signal.
    $command = 'dir /b "{0}" > NUL 2>&1' -f $DriveRoot
    $startInfo = [System.Diagnostics.ProcessStartInfo]::new()
    $startInfo.FileName = Join-Path $env:SystemRoot 'System32\cmd.exe'
    $startInfo.Arguments = "/d /c $command"
    $startInfo.UseShellExecute = $false
    $startInfo.CreateNoWindow = $true
    $process = [System.Diagnostics.Process]::Start($startInfo)
    try {
        if (-not $process.WaitForExit($TimeoutSeconds * 1000)) {
            try { $process.Kill() } catch { }
            return [ordered]@{ Success = $false; State = 'Timeout'; Error = "Filesystem root did not respond within $TimeoutSeconds seconds." }
        }
        if ($process.ExitCode -ne 0) {
            return [ordered]@{ Success = $false; State = 'Unavailable'; Error = 'Windows could not enumerate the mounted filesystem root.' }
        }
        return [ordered]@{ Success = $true; State = 'Accessible'; Error = $null }
    } finally {
        $process.Dispose()
    }
}

function Clear-StaleDriveLetterMapping([string]$DriveLetter, [string]$VolumeLabel = '') {
    $onLinux = Test-IsLinuxOperatingSystem
    if ($onLinux) { return }

    if ([string]::IsNullOrWhiteSpace($DriveLetter)) { return }
    $letter = $DriveLetter.ToUpperInvariant().TrimEnd(':').TrimEnd('\')
    if ($letter.Length -ne 1) { return }

    # Clean orphaned network redirector mapping if present (eliminates Explorer red X artifacts)
    try {
        $null = & net.exe use "$letter`:" /delete /y 2>&1
    } catch { }

    # Clean orphaned subst mapping if present
    try {
        $null = & subst.exe "$letter`:" /d 2>&1
    } catch { }

    # Clean stale HKCU:\Network\$letter if present
    try {
        $netKey = "HKCU:\Network\$letter"
        if (Test-Path -LiteralPath $netKey) {
            Remove-Item -LiteralPath $netKey -Recurse -Force -ErrorAction SilentlyContinue
        }
    } catch { }

    # Remove stale Explorer cache entry for this drive letter.
    try {
        $mpKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\MountPoints2'
        $letterSubKey = Join-Path $mpKey $letter
        if (Test-Path -LiteralPath $letterSubKey) {
            Remove-Item -LiteralPath $letterSubKey -Recurse -Force -ErrorAction SilentlyContinue
        }

        # Also purge any stale rclone/WinFsp network redirector keys (##server#*) that cause Explorer
        # to treat fixed disk mounts as "Network locations" with "\\server".
        try {
            $regBase = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Software\Microsoft\Windows\CurrentVersion\Explorer\MountPoints2', $true)
            if ($regBase) {
                $purged = $false
                foreach ($subKey in $regBase.GetSubKeyNames()) {
                    if ([string]::IsNullOrEmpty($VolumeLabel) -or $subKey -eq "##server#$VolumeLabel" -or $subKey -like '##server#*') {
                        try {
                            $regBase.DeleteSubKeyTree($subKey)
                            $purged = $true
                        } catch { }
                    }
                }
                $regBase.Close()
                if ($purged -and ('NSCloudDrive.ExplorerNative' -as [type])) {
                    try {
                        [NSCloudDrive.ExplorerNative]::SHChangeNotify(0x08000000, 0x0000, $null, [IntPtr]::Zero)
                    } catch { }
                }
            }
        } catch { }
    } catch { }
}

function Get-NextAvailableDriveLetter([string]$PreferredLetter = 'T') {
    $cleanPref = $PreferredLetter.ToUpperInvariant().TrimEnd(':').TrimEnd('\')
    if ($cleanPref.Length -eq 1 -and (Test-DriveLetterAvailable $cleanPref)) {
        return $cleanPref
    }

    $candidates = @('G', 'T', 'S', 'V', 'W', 'X', 'Y', 'Z', 'H', 'I', 'J', 'K', 'L', 'M', 'N', 'O', 'P', 'Q', 'R')
    foreach ($cand in $candidates) {
        if (Test-DriveLetterAvailable $cand) {
            return $cand
        }
    }

    throw 'No available drive letters found on system.'
}

function Test-MountProcessOwnership([string]$CommandLine, [string]$DriveLetter, [string]$MountKey) {
    if ([string]::IsNullOrWhiteSpace($CommandLine) -or
        [string]::IsNullOrWhiteSpace($DriveLetter) -or
        [string]::IsNullOrWhiteSpace($MountKey)) { return $false }

    $letter = $DriveLetter.ToUpperInvariant().TrimEnd(':').TrimEnd('\')
    $targetPattern = "(?i)\bmount\b.*\s+[`"']?${letter}:\\?[`"']?(\s+|$)"
    $logPattern = '(?i)(?:^|[\\/"\s])rclone-' + [regex]::Escape($MountKey) + '\.log(?:["\s]|$)'
    return ($CommandLine -match $targetPattern) -and ($CommandLine -match $logPattern)
}

function Get-VirtualDriveMountProcessSnapshot {
    if (Test-IsLinuxOperatingSystem) {
        $snapshots = [System.Collections.Generic.List[object]]::new()
        $allInspectable = $true
        try {
            $rcloneProcesses = [System.Diagnostics.Process]::GetProcessesByName('rclone')
        } catch {
            return @{ Known = $false; Processes = @() }
        }

        foreach ($process in @($rcloneProcesses)) {
            try {
                $processId = [int]$process.Id
                $commandLinePath = "/proc/$processId/cmdline"
                $commandLineBytes = [System.IO.File]::ReadAllBytes($commandLinePath)
                if ($commandLineBytes.Length -eq 0) {
                    throw 'The process command line is empty.'
                }

                $commandLineText = [System.Text.Encoding]::UTF8.GetString($commandLineBytes)
                $arguments = @($commandLineText.Split([char]0, [System.StringSplitOptions]::RemoveEmptyEntries))
                if ($arguments.Count -eq 0) {
                    throw 'The process command line could not be parsed.'
                }

                $snapshots.Add([ordered]@{
                    ProcessId = $processId
                    Arguments = $arguments
                    CommandLine = ($arguments -join ' ')
                    Inspectable = $true
                })
            } catch {
                $processExited = $false
                try { $processExited = [bool]$process.HasExited } catch { }
                if (-not $processExited) { $allInspectable = $false }
            } finally {
                try { $process.Dispose() } catch { }
            }
        }

        return @{ Known = $allInspectable; Processes = $snapshots.ToArray() }
    }

    try {
        $rcloneProcesses = @(Get-CimInstance Win32_Process -Filter "Name = 'rclone.exe'" -ErrorAction Stop)
        $snapshots = [System.Collections.Generic.List[object]]::new()
        foreach ($process in $rcloneProcesses) {
            $commandLine = [string]$process.CommandLine
            if ([string]::IsNullOrWhiteSpace($commandLine)) {
                return @{ Known = $false; Processes = $snapshots.ToArray() }
            }
            $snapshots.Add([ordered]@{
                ProcessId = [int]$process.ProcessId
                CommandLine = $commandLine
                Inspectable = $true
            })
        }
        return @{ Known = $true; Processes = $snapshots.ToArray() }
    } catch {
        return @{ Known = $false; Processes = @() }
    }
}

function Get-LinuxRcloneMountProcessEvidence {
    [CmdletBinding()]
    param(
        [object[]]$ProcessSnapshots = @(),
        [string]$MountKey = '',
        [bool]$EnumerationSucceeded = $true
    )

    $unknown = @{ Known = $false; IsActive = $false; ProcessId = 0; IsReadOnly = $false; RcPort = 0 }
    if (-not $EnumerationSucceeded) { return $unknown }

    $matchedProcesses = [System.Collections.Generic.List[object]]::new()
    foreach ($process in @($ProcessSnapshots)) {
        if ($null -eq $process -or -not [bool]$process.Inspectable) { return $unknown }
        $arguments = @($process.Arguments)
        if ($arguments.Count -eq 0) { return $unknown }

        $mountCommandFound = $false
        foreach ($argument in $arguments) {
            if ([string]::Equals([string]$argument, 'mount', [System.StringComparison]::OrdinalIgnoreCase)) {
                $mountCommandFound = $true
                break
            }
        }
        if (-not $mountCommandFound) { continue }

        $hasMatchingIdentity = [string]::IsNullOrWhiteSpace($MountKey)
        if (-not $hasMatchingIdentity) {
            $expectedLog = "rclone-$MountKey.log"
            $expectedConfig = "mount-$MountKey.conf"
            for ($argumentIndex = 0; $argumentIndex -lt $arguments.Count; $argumentIndex++) {
                $argument = [string]$arguments[$argumentIndex]
                $value = ''
                if ($argument -in @('--log-file', '--config') -and ($argumentIndex + 1) -lt $arguments.Count) {
                    $value = [string]$arguments[$argumentIndex + 1]
                } elseif ($argument -match '^(?:--log-file|--config)=(.*)$') {
                    $value = [string]$Matches[1]
                }
                if (-not $value) { continue }
                $leaf = @($value -split '[\\/]')[-1]
                if ([string]::Equals($leaf, $expectedLog, [System.StringComparison]::Ordinal) -or
                    [string]::Equals($leaf, $expectedConfig, [System.StringComparison]::Ordinal)) {
                    $hasMatchingIdentity = $true
                    break
                }
            }
        }
        if (-not $hasMatchingIdentity) { continue }

        $rcPort = 0
        for ($argumentIndex = 0; $argumentIndex -lt $arguments.Count; $argumentIndex++) {
            $argument = [string]$arguments[$argumentIndex]
            $rcAddress = ''
            if ($argument -eq '--rc-addr' -and ($argumentIndex + 1) -lt $arguments.Count) {
                $rcAddress = [string]$arguments[$argumentIndex + 1]
            } elseif ($argument -match '^--rc-addr=(.+)$') {
                $rcAddress = [string]$Matches[1]
            }
            if ($rcAddress -match ':(?<port>[0-9]{1,5})$') {
                $parsedPort = 0
                if ([int]::TryParse($Matches['port'], [ref]$parsedPort) -and $parsedPort -ge 1 -and $parsedPort -le 65535) {
                    $rcPort = $parsedPort
                }
            }
        }

        $isReadOnly = $arguments -contains '--read-only'
        $processId = 0
        if (-not [int]::TryParse([string]$process.ProcessId, [ref]$processId)) { return $unknown }
        $matchedProcesses.Add([object]@{ ProcessId = $processId; IsReadOnly = $isReadOnly; RcPort = $rcPort })
    }

    if ($matchedProcesses.Count -gt 1) { return $unknown }
    if ($matchedProcesses.Count -eq 0) {
        return @{ Known = $true; IsActive = $false; ProcessId = 0; IsReadOnly = $false; RcPort = 0 }
    }

    return @{
        Known = $true
        IsActive = $true
        ProcessId = [int]$matchedProcesses[0].ProcessId
        IsReadOnly = [bool]$matchedProcesses[0].IsReadOnly
        RcPort = [int]$matchedProcesses[0].RcPort
    }
}

function Resolve-VirtualDriveRcContext {
    [CmdletBinding()]
    param(
        [string]$DriveLetter = '',
        [string]$AccountId = '',
        [string]$ProviderId = ''
    )

    $mountKey = if (-not [string]::IsNullOrWhiteSpace($AccountId)) { $AccountId } elseif (-not [string]::IsNullOrWhiteSpace($ProviderId)) { $ProviderId } else { '' }
    $letter = if (-not [string]::IsNullOrWhiteSpace($DriveLetter)) { $DriveLetter.ToUpperInvariant().TrimEnd(':').TrimEnd('\') } else { '' }
    $procInfo = if ($mountKey) {
        Find-ActiveMountProcess -DriveLetter $letter -MountKey $mountKey
    } elseif ($letter) {
        Find-ActiveMountProcess -DriveLetter $letter
    } else {
        $null
    }

    if ($procInfo) {
        if ([bool]($procInfo['OwnershipUnknown'])) {
            return [ordered]@{
                RcPort = 0
                RcUser = ''
                RcPass = ''
                Fs = ''
                MountPoint = ''
                DriveLetter = $letter
                SharedDaemon = $false
                OwnershipUnknown = $true
            }
        }
        $rcPort = if ($procInfo.ContainsKey('RcPort')) { [int]$procInfo['RcPort'] } else { 0 }
        $isShared = ($procInfo.ContainsKey('SharedDaemon') -and [bool]$procInfo['SharedDaemon'])
        $rcUser = ''
        $rcPass = ''
        if ($isShared) {
            $sess = Get-SharedRcdSessionState
            if ($sess -and [int]$sess['Port'] -eq $rcPort) {
                $rcUser = [string]$sess['User']
                $rcPass = [string]$sess['Pass']
            }
        }
        return [ordered]@{
            RcPort = $rcPort
            RcUser = $rcUser
            RcPass = $rcPass
            Fs = if ($procInfo.ContainsKey('Fs')) { [string]$procInfo['Fs'] } else { '' }
            MountPoint = if ($procInfo.ContainsKey('MountPoint')) { [string]$procInfo['MountPoint'] } else { '' }
            DriveLetter = if ($procInfo.ContainsKey('DriveLetter') -and $procInfo['DriveLetter']) { [string]$procInfo['DriveLetter'] } else { $letter }
            SharedDaemon = $isShared
            OwnershipUnknown = $false
        }
    }

    $fallbackPort = Get-VirtualDriveRcPort -DriveLetter $letter -AccountId $AccountId -ProviderId $ProviderId
    return [ordered]@{
        RcPort = $fallbackPort
        RcUser = ''
        RcPass = ''
        Fs = ''
        MountPoint = ''
        DriveLetter = $letter
        SharedDaemon = $false
        OwnershipUnknown = $false
    }
}

function Find-ActiveMountProcess([string]$DriveLetter = '', [string]$MountKey = '') {
    if ([string]::IsNullOrWhiteSpace($DriveLetter) -and [string]::IsNullOrWhiteSpace($MountKey)) { return $null }

    $snapshot = Get-VirtualDriveMountProcessSnapshot
    if (-not [bool]$snapshot.Known) {
        return @{ ProcessId = 0; IsReadOnly = $false; RcPort = 0; OwnershipUnknown = $true }
    }

    # Check shared rclone rcd process first when present in the live process snapshot
    $rcdProcs = @($snapshot.Processes | Where-Object { $_ -and [string]$_.CommandLine -match '(?i)\brcd\b' })
    if ($rcdProcs.Count -gt 0) {
        $sess = Get-SharedRcdSessionState
        $rcdMatchedPid = $false
        if ($sess) {
            $sessPid = [int]$sess['Pid']
            foreach ($rp in $rcdProcs) {
                if ([int]$rp.ProcessId -eq $sessPid) {
                    $rcdMatchedPid = $true
                    break
                }
            }
        }

        if ($rcdMatchedPid) {
            $cleanLetter = if (-not [string]::IsNullOrWhiteSpace($DriveLetter)) { $DriveLetter.ToUpperInvariant().TrimEnd(':').TrimEnd('\') } else { '' }
            $expectedLinuxRoot = ''
            if (Test-IsLinuxOperatingSystem) {
                $expectedLinuxRoot = if (Get-Command Resolve-ProviderMountPoint -ErrorAction SilentlyContinue) {
                    Resolve-ProviderMountPoint -ProviderId $MountKey -AccountId $MountKey -DriveLetter $cleanLetter
                } else {
                    $homeDir = if ($env:HOME) { $env:HOME } else { [System.Environment]::GetFolderPath([System.Environment+SpecialFolder]::UserProfile) }
                    Join-Path (Join-Path $homeDir 'CloudDrives') ($MountKey -replace '[^a-zA-Z0-9_\-]', '_')
                }
            }

            $rcdMounts = $null
            $listFailed = $false
            try {
                $resp = Invoke-VirtualDriveRcRequest -Port ([int]$sess['Port']) -Method 'mount/listmounts' -Body @{} -User ([string]$sess['User']) -Pass ([string]$sess['Pass']) -TimeoutSec 2
                if ($resp -and $resp.PSObject.Properties['mountPoints']) {
                    $rcdMounts = @($resp.mountPoints)
                } else {
                    $rcdMounts = @()
                }
            } catch {
                $listFailed = $true
            }

            $recordedMounts = if ($sess.ContainsKey('Mounts') -and $sess['Mounts'] -is [System.Collections.IDictionary]) { $sess['Mounts'] } else { @{} }
            if ($listFailed) {
                if (($MountKey -and $recordedMounts.ContainsKey($MountKey)) -or
                    ($cleanLetter -and (@($recordedMounts.Values | Where-Object { [string]$_['DriveLetter'] -eq $cleanLetter }).Count -gt 0))) {
                    return @{ ProcessId = [int]$sess['Pid']; IsReadOnly = $false; RcPort = [int]$sess['Port']; OwnershipUnknown = $true; SharedDaemon = $true }
                }
            } else {
                $matchedEntry = $null
                $expectedRemote = if ($MountKey) { Resolve-VirtualDriveRemoteName -AccountId $MountKey -RemoteName $MountKey } else { '' }
                $recordedMeta = if ($MountKey -and $recordedMounts.ContainsKey($MountKey)) { $recordedMounts[$MountKey] } else { $null }
                $recordedFs = if ($recordedMeta -and $recordedMeta['Fs']) { [string]$recordedMeta['Fs'] } else { '' }
                $recordedMp = if ($recordedMeta -and $recordedMeta['MountPoint']) { [string]$recordedMeta['MountPoint'] } else { '' }

                foreach ($mp in $rcdMounts) {
                    $mpPoint = if ($mp.PSObject.Properties['MountPoint']) { ([string]$mp.MountPoint).TrimEnd('\') } else { '' }
                    $mpFs = if ($mp.PSObject.Properties['Fs']) { [string]$mp.Fs } else { '' }
                    $fsRemote = ($mpFs -split ':', 2)[0]

                    $matchesKey = $false
                    if (-not [string]::IsNullOrWhiteSpace($MountKey)) {
                        if (($recordedFs -and [string]::Equals($mpFs, $recordedFs, [System.StringComparison]::OrdinalIgnoreCase)) -or
                            ($recordedMp -and [string]::Equals($mpPoint, $recordedMp.TrimEnd('\'), [System.StringComparison]::OrdinalIgnoreCase)) -or
                            [string]::Equals($fsRemote, $MountKey, [System.StringComparison]::OrdinalIgnoreCase) -or
                            ($expectedRemote -and [string]::Equals($fsRemote, $expectedRemote, [System.StringComparison]::OrdinalIgnoreCase))) {
                            $matchesKey = $true
                        }
                    }

                    $matchesLetter = $false
                    if (-not [string]::IsNullOrWhiteSpace($cleanLetter) -and -not (Test-IsLinuxOperatingSystem)) {
                        $matchesLetter = [string]::Equals($mpPoint, "${cleanLetter}:", [System.StringComparison]::OrdinalIgnoreCase)
                    } elseif ($expectedLinuxRoot) {
                        $matchesLetter = [string]::Equals($mpPoint, $expectedLinuxRoot.TrimEnd('/'), [System.StringComparison]::Ordinal)
                    }

                    if ($MountKey -and $cleanLetter) {
                        if ($matchesKey -and $matchesLetter) { $matchedEntry = $mp; break }
                        if ($matchesKey -and -not $recordedMp) { $matchedEntry = $mp; break }
                    } elseif ($MountKey -and $matchesKey) {
                        $matchedEntry = $mp; break
                    } elseif (-not $MountKey -and $matchesLetter) {
                        $matchedEntry = $mp; break
                    }
                }

                if ($null -ne $matchedEntry) {
                    $mpPointStr = if ($matchedEntry.PSObject.Properties['MountPoint']) { [string]$matchedEntry.MountPoint } else { '' }
                    $mpFsStr = if ($matchedEntry.PSObject.Properties['Fs']) { [string]$matchedEntry.Fs } else { '' }
                    $matchedLetter = if ($mpPointStr -match '^([A-Za-z]):') { $Matches[1].ToUpperInvariant() } else { $cleanLetter }
                    $isRo = if ($recordedMeta -and $recordedMeta.ContainsKey('ReadOnly')) { [bool]$recordedMeta['ReadOnly'] } else { $false }
                    return @{
                        ProcessId = [int]$sess['Pid']
                        IsReadOnly = $isRo
                        RcPort = [int]$sess['Port']
                        OwnershipUnknown = $false
                        SharedDaemon = $true
                        Fs = $mpFsStr
                        MountPoint = $mpPointStr
                        DriveLetter = $matchedLetter
                    }
                }
            }
        }
    }

    if (Test-IsLinuxOperatingSystem) {
        $evidence = Get-LinuxRcloneMountProcessEvidence `
            -ProcessSnapshots @($snapshot.Processes) `
            -MountKey $MountKey `
            -EnumerationSucceeded ([bool]$snapshot.Known)
        if (-not [bool]$evidence.Known) {
            return @{ ProcessId = 0; IsReadOnly = $false; RcPort = 0; OwnershipUnknown = $true }
        }
        if (-not [bool]$evidence.IsActive) { return $null }
        if ([string]::IsNullOrWhiteSpace($MountKey)) {
            return @{ ProcessId = [int]$evidence.ProcessId; IsReadOnly = [bool]$evidence.IsReadOnly; RcPort = [int]$evidence.RcPort; OwnershipUnknown = $true }
        }
        return @{ ProcessId = [int]$evidence.ProcessId; IsReadOnly = [bool]$evidence.IsReadOnly; RcPort = [int]$evidence.RcPort; OwnershipUnknown = $false }
    }

    $matchedProcesses = [System.Collections.Generic.List[object]]::new()
    foreach ($process in @($snapshot.Processes)) {
        $commandLine = [string]$process.CommandLine
        $ownsMount = if ($MountKey -and $DriveLetter) {
            Test-MountProcessOwnership -CommandLine $commandLine -DriveLetter $DriveLetter -MountKey $MountKey
        } elseif ($MountKey) {
            $commandLine -match '(?i)(?:^|[\\/"\s])rclone-' + [regex]::Escape($MountKey) + '\.log(?:["\s]|$)'
        } else {
            $letter = $DriveLetter.ToUpperInvariant().TrimEnd(':').TrimEnd('\')
            $targetPattern = "(?i)\bmount\b.*\s+[`"']?${letter}:\\?[`"']?(\s+|$)"
            [bool]($commandLine -and ($commandLine -match $targetPattern))
        }
        if (-not $ownsMount) { continue }

        $rcPort = 0
        if ($commandLine -match '(?i)--rc-addr(?:=|\s+)"?[^:\s"]+:(?<port>[0-9]{1,5})') {
            $parsedPort = 0
            if ([int]::TryParse($Matches['port'], [ref]$parsedPort) -and $parsedPort -ge 1 -and $parsedPort -le 65535) {
                $rcPort = $parsedPort
            }
        }
        $matchedProcesses.Add([object]@{
            ProcessId = [int]$process.ProcessId
            IsReadOnly = ($commandLine -match '(?i)(?:^|\s)--read-only(?:\s|$)')
            RcPort = $rcPort
        })
    }

    if ($matchedProcesses.Count -gt 1) {
        return @{ ProcessId = 0; IsReadOnly = $false; RcPort = 0; OwnershipUnknown = $true }
    }
    if ($matchedProcesses.Count -eq 1) {
        return @{ ProcessId = [int]$matchedProcesses[0].ProcessId; IsReadOnly = [bool]$matchedProcesses[0].IsReadOnly; RcPort = [int]$matchedProcesses[0].RcPort; OwnershipUnknown = $false }
    }
    return $null
}

function Get-VirtualDriveStatus(
    [string]$DriveLetter = '',
    [string]$ProviderId = '',
    [string]$AccountId = ''
) {
    $mountKey = if (-not [string]::IsNullOrEmpty($AccountId)) {
        $AccountId
    } elseif (-not [string]::IsNullOrEmpty($ProviderId)) {
        $ProviderId
    } else {
        ''
    }

    $letter = ''
    if (-not [string]::IsNullOrEmpty($DriveLetter)) {
        $letter = $DriveLetter.ToUpperInvariant().TrimEnd(':').TrimEnd('\')
    } elseif (-not [string]::IsNullOrEmpty($mountKey) -and $script:ProviderDriveMapping.ContainsKey($mountKey)) {
        $letter = $script:ProviderDriveMapping[$mountKey]
    } elseif (-not [string]::IsNullOrEmpty($AccountId)) {
        try {
            $accs = @(Get-CloudAccounts)
            $matched = $accs | Where-Object { $_.Id -eq $AccountId } | Select-Object -First 1
            if ($matched -and $matched.DriveLetter) {
                $letter = $matched.DriveLetter
            } elseif ($matched -and -not [string]::IsNullOrEmpty($ProviderId)) {
                $letter = Get-PreferredDriveLetter $ProviderId
            } elseif ($matched) {
                $letter = $script:DefaultDriveLetter
            } else {
                # An unknown account must not inherit a provider's default letter;
                # that can make an unrelated primary mount look like this account.
                $letter = ''
            }
        } catch {
            $letter = $script:DefaultDriveLetter
        }
    } elseif (-not [string]::IsNullOrEmpty($ProviderId)) {
        $letter = Get-PreferredDriveLetter $ProviderId
    } else {
        $letter = $script:DefaultDriveLetter
    }

    $onLinux = Test-IsLinuxOperatingSystem
    if ($onLinux) {
        $driveRoot = if (Get-Command Resolve-ProviderMountPoint -ErrorAction SilentlyContinue) {
            Resolve-ProviderMountPoint -ProviderId $ProviderId -AccountId $AccountId -DriveLetter $DriveLetter
        } else {
            $homeDir = if ($env:HOME) { $env:HOME } else { [System.Environment]::GetFolderPath([System.Environment+SpecialFolder]::UserProfile) }
            $mountKeyForPath = if ($AccountId) { $AccountId } elseif ($ProviderId) { $ProviderId } else { $letter }
            Join-Path (Join-Path $homeDir 'CloudDrives') ($mountKeyForPath -replace '[^a-zA-Z0-9_\-]', '_')
        }
        $driveInfo = $null
    } else {
        $driveRoot = "$letter`:\"
        $driveInfo = [System.IO.DriveInfo]::GetDrives() | Where-Object { $_.Name -eq $driveRoot }
    }

    $activeProc = if ($mountKey) {
        Find-ActiveMountProcess -DriveLetter $letter -MountKey $mountKey
    } else {
        Find-ActiveMountProcess -DriveLetter $letter
    }
    $processAlive = $false
    $procId = $null
    $isReadOnly = $false

    if ($activeProc) {
        $processAlive = $true
        $procId = $activeProc.ProcessId
        $isReadOnly = $activeProc.IsReadOnly
        if (-not [string]::IsNullOrEmpty($mountKey)) {
            $script:ProviderDriveMapping[$mountKey] = $letter
        }
    } elseif (-not [string]::IsNullOrEmpty($mountKey) -and $script:ActiveMountProcesses.ContainsKey($mountKey)) {
        $p = $script:ActiveMountProcesses[$mountKey]
        if ($p -and (-not $p.HasExited)) {
            $processAlive = $true
            $procId = $p.Id
        }
    }

    if ($onLinux) {
        $ownershipUnknown = [bool]($activeProc -and $activeProc.OwnershipUnknown)
        return [ordered]@{
            IsMounted = [bool]($processAlive -and -not $ownershipUnknown)
            ProviderId = $ProviderId
            AccountId = $AccountId
            DriveLetter = $letter
            DriveRoot = $driveRoot
            VolumeLabel = $null
            Format = $null
            FreeSpace = [int64]0
            TotalSize = [int64]0
            IsReadOnly = $isReadOnly
            ProcessRunning = $processAlive
            ProcessId = $procId
            MountState = if ($ownershipUnknown) { 'Mount ownership unknown' } elseif ($processAlive) { 'Mounted' } else { 'Unmounted' }
            OwnershipKnown = (-not $ownershipUnknown)
        }
    }

    if ($driveInfo) {
        # Do not probe the filesystem root or query volume metadata here. A WinFsp
        # provider can block those calls while its remote backend is slow, and this
        # function is called from the UI refresh timer. This is a local mount signal,
        # not a remote listing/read health check.
        $volumeLabel = $null
        $format = $null
        $freeSpace = [int64]0
        $totalSize = [int64]0
        $isManagedMount = $processAlive

        return [ordered]@{
            IsMounted = [bool]$isManagedMount
            ProviderId = $ProviderId
            AccountId = $AccountId
            DriveLetter = $letter
            DriveRoot = $driveRoot
            VolumeLabel = $volumeLabel
            Format = $format
            FreeSpace = $freeSpace
            TotalSize = $totalSize
            IsReadOnly = $isReadOnly
            ProcessRunning = $processAlive
            ProcessId = $procId
            MountState = $null
        }
    }

    return [ordered]@{
        IsMounted = $false
        ProviderId = $ProviderId
        AccountId = $AccountId
        DriveLetter = $letter
        DriveRoot = $driveRoot
        VolumeLabel = $null
        Format = $null
        FreeSpace = 0
        TotalSize = 0
        IsReadOnly = $false
        ProcessRunning = $processAlive
        ProcessId = $procId
        MountState = $null
    }
}

function Format-ExplorerVolumeLabel {
    param(
        [string]$VolumeLabel = '',
        [string]$RemoteName = '',
        [int]$MaxLength = 24
    )

    $cleaned = if (-not [string]::IsNullOrWhiteSpace($VolumeLabel)) {
        [regex]::Replace($VolumeLabel, '["\r\n]', '').Trim()
    } else {
        ''
    }

    if ([string]::IsNullOrWhiteSpace($cleaned)) {
        if ($RemoteName -match '(?i)gdrive|google') { return 'Google Drive' }
        if ($RemoteName -match '(?i)terabox') { return 'TeraBox' }
        if ($RemoteName -match '(?i)vps') { return 'VPS Remote' }
        if ($RemoteName -match '(?i)proton') { return 'Proton Drive' }
        return 'NS Cloud Drive'
    }

    if ($MaxLength -lt 4 -or $cleaned.Length -le $MaxLength) {
        return $cleaned
    }

    # Windows File Explorer This PC Tiles view has a 3-line height; volume labels over ~24 chars
    # wrap with " (X:)" onto 2 lines and clip the "X free of Y" capacity line off the tile.
    $compact = [regex]::Replace($cleaned, '^Google Drive(?=\s|\()', 'GDrive')
    $compact = [regex]::Replace($compact, '^Proton Drive(?=\s|\()', 'Proton')
    $compact = [regex]::Replace($compact, '^NS Cloud Drive(?=\s|\()', 'NSDrive')
    if ($compact.Length -le $MaxLength) {
        return $compact
    }

    $parenMatch = [regex]::Match($compact, '^([^(]+?)\s*\(([^)]+)\)$')
    if ($parenMatch.Success) {
        $prefix = $parenMatch.Groups[1].Value.Trim()
        $inner = $parenMatch.Groups[2].Value.Trim()
        $words = @($inner -split '\s+' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        if ($words.Count -ge 2 -and $words[$words.Count - 1].Length -ge 1) {
            $shortInner = "$($words[0]) $($words[$words.Count - 1].Substring(0, 1))."
            $candidate = "$prefix ($shortInner)"
            if ($candidate.Length -le $MaxLength) {
                return $candidate
            }
        }
        $availInner = $MaxLength - $prefix.Length - 3
        if ($availInner -ge 4 -and $inner.Length -gt $availInner) {
            $trimInner = $inner.Substring(0, $availInner - 3).TrimEnd() + '...'
            return "$prefix ($trimInner)"
        }
    }

    return ($compact.Substring(0, $MaxLength - 3).TrimEnd() + '...')
}

function Build-RcloneMountArguments(
    [string]$RemoteName,
    [string]$DriveLetter = $script:DefaultDriveLetter,
    [string]$VolumeLabel = '',
    [string]$CacheDirectory = $script:DefaultCacheDirectory,
    [string]$ConfigPath = '',
    [string]$LogFile = '',
    [int]$CacheMaxGigabytes = 20,
    [switch]$ReadOnly = $false,
    [switch]$FixedDisk = $false,
    [int]$RcPort = 0,
    [string]$InitialBwLimit = '',
    [string]$MountPoint = '',
    [string]$VfsCacheMaxAge = '5m',
    [string]$RcUser = '',
    [string]$RcPass = ''
) {
    if ($CacheMaxGigabytes -lt 1 -or $CacheMaxGigabytes -gt 1024) {
        throw 'The VFS cache limit must be between 1 and 1024 GB.'
    }
    if ($VfsCacheMaxAge -notmatch '^[1-9][0-9]*(?:ms|s|m|h|d|w)$') {
        throw 'The VFS cache max age must be a positive rclone duration (for example 5m or 72h).'
    }

    $onLinux = Test-IsLinuxOperatingSystem
    if ([string]::IsNullOrWhiteSpace($ConfigPath)) {
        if ($onLinux) {
            $configHome = if ($env:XDG_CONFIG_HOME) { $env:XDG_CONFIG_HOME } else {
                $homeDir = if ($env:HOME) { $env:HOME } else { [System.Environment]::GetFolderPath([System.Environment+SpecialFolder]::UserProfile) }
                Join-Path $homeDir '.config'
            }
            $ConfigPath = Join-Path (Join-Path $configHome 'rclone') 'rclone.conf'
        } elseif ($env:APPDATA) {
            $ConfigPath = Join-Path (Join-Path $env:APPDATA 'rclone') 'rclone.conf'
        } else {
            throw 'The rclone configuration path is unavailable because APPDATA is not defined.'
        }
    }

    $driveRoot = ''
    if ($onLinux) {
        if (-not [string]::IsNullOrWhiteSpace($MountPoint)) {
            $driveRoot = $MountPoint
        } else {
            $homeDir = if ($env:HOME) { $env:HOME } else { [System.Environment]::GetFolderPath([System.Environment+SpecialFolder]::UserProfile) }
            $cleanRemoteName = [regex]::Replace($RemoteName, '[^a-zA-Z0-9_\-]', '_')
            $driveRoot = (Join-Path (Join-Path $homeDir 'CloudDrives') $cleanRemoteName)
        }
        if (-not (Test-Path -LiteralPath $driveRoot -PathType Container)) {
            try { [void][System.IO.Directory]::CreateDirectory($driveRoot) } catch { }
        }
    } else {
        $letter = $DriveLetter.ToUpperInvariant().TrimEnd(':').TrimEnd('\')
        $driveRoot = "$letter`:\"
    }

    $safeCache = Resolve-SafeCacheDirectory $CacheDirectory

    $volName = if ($onLinux) {
        if (-not [string]::IsNullOrEmpty($VolumeLabel)) {
            $sanitized = [regex]::Replace($VolumeLabel, '["\r\n]', '').Trim()
            if ([string]::IsNullOrWhiteSpace($sanitized)) { 'NS Cloud Drive' } else { $sanitized }
        } else {
            Format-ExplorerVolumeLabel -VolumeLabel '' -RemoteName $RemoteName
        }
    } else {
        Format-ExplorerVolumeLabel -VolumeLabel $VolumeLabel -RemoteName $RemoteName
    }

    $cleanRemote = [regex]::Replace($RemoteName, '[^a-zA-Z0-9_\-]', '_')
    $args = @(
        'mount',
        "${cleanRemote}:",
        $driveRoot
    )

    if ($ReadOnly) {
        $args += '--read-only'
    }

    if (-not $onLinux -and -not $FixedDisk) {
        $args += '--network-mode'
    }

    if ($onLinux) {
        $args += '--allow-other'
    }

    $args += @(
        '--volname', $volName,
        '--cache-dir', $safeCache,
        # Cache only writes. Full mode also writes every read/preview/stream to disk,
        # which made ordinary browsing look like pending transfer data and filled the
        # cache with files the user never selected for upload.
        '--vfs-cache-mode', 'writes',
        '--vfs-cache-max-size', "${CacheMaxGigabytes}G",
        '--vfs-cache-max-age', $VfsCacheMaxAge,
        '--vfs-cache-poll-interval', '20s',
        '--vfs-write-back', '1s',
        '--vfs-fast-fingerprint',
        '--vfs-read-chunk-size', '4M',
        '--vfs-read-chunk-size-limit', '32M',
        '--vfs-read-ahead', '16M',
        '--buffer-size', '16M',
        '--dir-cache-time', '72h',
        '--attr-timeout', '30s',
        '--links',
        '--ask-password=false',
        '--log-level', 'ERROR'
    )

    if (-not $onLinux) {
        # WinFsp request threads: 24 threads (down from 64, never below 16) for all mounts.
        # Keeps concurrent metadata, thumbnail, EXIF, and streaming requests responsive
        # while avoiding excessive thread-pool memory overhead.
        $args += @('--fuse-flag', '--ThreadCount=24')
    }

    # Provider-tuned streaming chunk size and transfer concurrency
    if ($cleanRemote -match '(?i)(?:gdrive|google)') {
        $args += @(
            '--drive-chunk-size', '32M',
            '--drive-upload-cutoff', '32M',
            '--drive-pacer-min-sleep', '10ms',
            '--tpslimit', '10',
            '--transfers', '4'
        )
    } elseif ($cleanRemote -match '(?i)terabox') {
        $args += @(
            '--transfers', '2'
        )
    } else {
        $args += @(
            '--transfers', '4'
        )
    }

    if (-not [string]::IsNullOrEmpty($InitialBwLimit) -and $InitialBwLimit -ne 'off') {
        $args += @('--bwlimit', $InitialBwLimit)
    }

    if (-not [string]::IsNullOrEmpty($ConfigPath)) {
        $args += @('--config', $ConfigPath)
    }

    if (-not [string]::IsNullOrEmpty($LogFile)) {
        $args += @('--log-file', $LogFile)
    }

    if ($RcPort -gt 0) {
        $effUser = $RcUser
        $effPass = $RcPass
        if ([string]::IsNullOrWhiteSpace($effUser) -or [string]::IsNullOrWhiteSpace($effPass)) {
            $ephemeral = New-EphemeralRcdCredentials
            $effUser = $ephemeral.User
            $effPass = $ephemeral.Pass
        }
        $args += @(
            '--rc',
            '--rc-addr', "127.0.0.1:$RcPort",
            '--rc-user', $effUser,
            '--rc-pass', $effPass
        )
    }

    if (-not $onLinux) {
        # Set WinFsp filesystem name to NTFS so Windows File Explorer displays clean volume format
        $args += @('--fuse-flag', '--FileSystemName=NTFS')
    }

    return $args
}

function Start-VirtualDriveMount(
    [Parameter(Mandatory = $true)]
    [string]$RemoteName,
    [string]$ProviderId = '',
    [string]$AccountId = '',
    [string]$DriveLetter = '',
    [string]$VolumeLabel = '',
    [string]$CacheDirectory = $script:DefaultCacheDirectory,
    [hashtable]$EnvironmentVariables = @{},
    [switch]$ReadOnly = $false,
    [int]$CacheMaxGigabytes = 20,
    [int]$TimeoutSeconds = 90,
    [string]$InitialBwLimit = '',
    [hashtable]$Progress = $null
) {
    $onLinux = Test-IsLinuxOperatingSystem
    if (-not (Test-WinFspInstalled)) {
        throw 'WinFsp is not installed or running. Cannot mount virtual drive.'
    }

    $rclonePath = Find-RcloneBinary
    if (-not $rclonePath) {
        throw 'No valid rclone executable found on this machine.'
    }

    $resolvedProvider = if (-not [string]::IsNullOrEmpty($ProviderId)) { $ProviderId } else { $RemoteName }
    $mountKey = if (-not [string]::IsNullOrEmpty($AccountId)) { $AccountId } elseif (-not [string]::IsNullOrEmpty($ProviderId)) { $ProviderId } else { $RemoteName }

    # Keep clean write-back data for the configured retention only. The default and
    # "remove after verified upload" policies use a short rclone-owned cleanup age;
    # user-selected retention is bounded before it reaches the native process.
    $vfsCacheMaxAge = '5m'
    try {
        $cacheSettings = Get-NSCloudDriveSettings
        $cachePolicy = if ($cacheSettings.PostTransferCachePolicy) { [string]$cacheSettings.PostTransferCachePolicy } else { 'RemoveAfterVerifiedUpload' }
        if ($cachePolicy -eq 'KeepCache') {
            $vfsCacheMaxAge = '45m'
        } elseif ($cachePolicy -eq 'CustomRetention') {
            $retentionMinutes = 60
            if (-not [int]::TryParse([string]$cacheSettings.PostTransferRetentionMinutes, [ref]$retentionMinutes)) { $retentionMinutes = 60 }
            $retentionMinutes = [Math]::Max(1, [Math]::Min(43200, $retentionMinutes))
            $vfsCacheMaxAge = "${retentionMinutes}m"
        }
    } catch { }

    $onLinux = Test-IsLinuxOperatingSystem
    $callerConfigType = ''
    if ($EnvironmentVariables) {
        foreach ($ek in @($EnvironmentVariables.Keys)) {
            if ([string]$ek -match '(?i)^RCLONE_CONFIG_.*_TYPE$|^RCLONE_CONFIG_TYPE$') {
                $callerConfigType = [string]$EnvironmentVariables[$ek]
                break
            }
        }
    }
    $isTestLocalOverride = ($callerConfigType -in @('alias', 'local'))

    # If TeraBox is being mounted, start the local CPX WebDAV bridge on Windows or configure direct rclone backend on Linux
    if (($RemoteName -eq 'terabox' -or $resolvedProvider -eq 'terabox') -and -not $isTestLocalOverride) {
        if ($onLinux) {
            # On Linux: configure rclone remote for TeraBox directly from stored credentials (bypasses Windows CPX bridge)
            if (Get-Command 'Get-TeraBoxRcloneEnvironment' -ErrorAction SilentlyContinue) {
                $tbEnv = Get-TeraBoxRcloneEnvironment -AccountId $AccountId -RemoteName $RemoteName
                foreach ($k in $tbEnv.Keys) {
                    $EnvironmentVariables[$k] = $tbEnv[$k]
                }
            }
        } else {
            try {
                $bridgeStatus = Start-TeraBoxBridge -AccountId $AccountId
                if ($bridgeStatus.Success) {
                    $bridgeEnv = Get-TeraBoxBridgeRcloneEnvironment -BridgePassword $bridgeStatus.Password -Port $bridgeStatus.Port -RcloneBinary $rclonePath -RemoteName $RemoteName
                    foreach ($k in $bridgeEnv.Keys) {
                        $EnvironmentVariables[$k] = $bridgeEnv[$k]
                    }
                    $remoteKey = [regex]::Replace($RemoteName.ToUpperInvariant(), '[^A-Z0-9_]', '_')
                    $sessionCookieKey = "RCLONE_CONFIG_${remoteKey}_COOKIE"
                    if ($EnvironmentVariables.ContainsKey($sessionCookieKey)) { $EnvironmentVariables.Remove($sessionCookieKey) }
                }
            } catch {
                throw "Failed to start TeraBox WebDAV bridge: $($_.Exception.Message)"
            }
        }
    }

    # Configure provider-specific rclone remote environment for external providers
    $extProvider = if ($resolvedProvider -and $resolvedProvider -ne 'gdrive' -and $resolvedProvider -ne 'terabox') {
        $resolvedProvider
    } elseif ($RemoteName -match '(?i)^(vps|proton|mega|s3)') {
        $matches[1].ToLowerInvariant()
    } else {
        $null
    }

    if ($extProvider -and -not $isTestLocalOverride) {
        try {
            $provEnv = Get-CloudProviderRcloneEnvironment -ProviderId $extProvider -AccountId $AccountId -RemoteName $RemoteName -RcloneBinary $rclonePath
            foreach ($k in $provEnv.Keys) {
                $EnvironmentVariables[$k] = $provEnv[$k]
            }
        } catch {
            throw "Failed to configure $extProvider mount: $($_.Exception.Message)"
        }
    }

    # Resolve Google Drive environment variables if omitted by caller
    if ($resolvedProvider -eq 'gdrive' -and [string]::IsNullOrEmpty($callerConfigType)) {
        if (Get-Command 'Get-GoogleDriveRcloneEnvironment' -ErrorAction SilentlyContinue) {
            try {
                $gdEnv = if ($AccountId) {
                    Get-GoogleDriveRcloneEnvironment -AccountId $AccountId -RemoteName $RemoteName
                } else {
                    Get-GoogleDriveRcloneEnvironment -RemoteName $RemoteName
                }
                if ($gdEnv) {
                    if ($null -eq $EnvironmentVariables) { $EnvironmentVariables = @{} }
                    foreach ($k in $gdEnv.Keys) { $EnvironmentVariables[$k] = $gdEnv[$k] }
                }
            } catch {
                throw "Failed to configure Google Drive mount: $($_.Exception.Message)"
            }
        }
    }

    $letter = ''
    $driveRoot = ''
    $mountPoint = ''
    if ($onLinux) {
        $driveRoot = if (Get-Command Resolve-ProviderMountPoint -ErrorAction SilentlyContinue) {
            Resolve-ProviderMountPoint -ProviderId $resolvedProvider -AccountId $AccountId -DriveLetter $DriveLetter
        } else {
            $homeDir = if ($env:HOME) { $env:HOME } else { [System.Environment]::GetFolderPath([System.Environment+SpecialFolder]::UserProfile) }
            Join-Path (Join-Path $homeDir 'CloudDrives') $mountKey
        }
        if (-not (Test-Path -LiteralPath $driveRoot -PathType Container)) {
            try { [void][System.IO.Directory]::CreateDirectory($driveRoot) } catch { }
        }
        $letter = $resolvedProvider.Substring(0, 1).ToUpperInvariant()
        $mountPoint = $driveRoot
    } else {
        $prefLetter = if (-not [string]::IsNullOrEmpty($DriveLetter)) { $DriveLetter } else { Get-PreferredDriveLetter $resolvedProvider }
        $cleanLetter = $prefLetter.ToUpperInvariant().TrimEnd(':').TrimEnd('\')
        if (-not (Test-DriveLetterAvailable $cleanLetter)) {
            if (-not [string]::IsNullOrEmpty($DriveLetter)) {
                throw "Drive letter $cleanLetter`: is already in use. Choose another letter before mounting this account."
            }
            $cleanLetter = Get-NextAvailableDriveLetter $cleanLetter
        }
        $letter = $cleanLetter
        $driveRoot = "$letter`:\"
        $mountPoint = "$letter`:"
    }

    $volName = if (-not [string]::IsNullOrEmpty($VolumeLabel)) {
        $VolumeLabel
    } elseif ($resolvedProvider -eq 'gdrive') {
        'Google Drive'
    } elseif ($resolvedProvider -eq 'terabox') {
        'TeraBox'
    } elseif ($resolvedProvider -eq 'vps') {
        'VPS Remote'
    } elseif ($resolvedProvider -eq 'proton') {
        'Proton Drive'
    } elseif ($resolvedProvider -eq 'mega') {
        'MEGA'
    } elseif ($resolvedProvider -eq 's3') {
        'S3 Storage'
    } else {
        'NS Cloud Drive'
    }

    if (-not $onLinux) {
        $volName = Format-ExplorerVolumeLabel -VolumeLabel $volName -RemoteName $RemoteName
    }

    # Clean any stale/orphaned network or subst mapping for this drive letter to prevent Explorer red X artifacts
    Clear-StaleDriveLetterMapping -DriveLetter $letter -VolumeLabel $volName

    if ([string]::IsNullOrEmpty($InitialBwLimit)) {
        try {
            if (Get-Command Get-EffectiveBandwidthLimitRate -ErrorAction SilentlyContinue) {
                $InitialBwLimit = Get-EffectiveBandwidthLimitRate
            }
        } catch { }
    }

    if ($CacheMaxGigabytes -lt 1 -or $CacheMaxGigabytes -gt 1024) {
        throw 'The VFS cache limit must be between 1 and 1024 GB.'
    }
    if ($VfsCacheMaxAge -notmatch '^[1-9][0-9]*(?:ms|s|m|h|d|w)$') {
        throw 'The VFS cache max age must be a positive rclone duration (for example 5m or 72h).'
    }

    $uniqueRemoteName = Resolve-VirtualDriveRemoteName -RemoteName $RemoteName -ProviderId $resolvedProvider -AccountId $AccountId
    $configSpec = ConvertFrom-RcloneEnvironmentToConfigSpec -RemoteName $RemoteName -ProviderId $resolvedProvider -UniqueRemoteName $uniqueRemoteName -EnvironmentVariables $EnvironmentVariables
    if ([string]::IsNullOrWhiteSpace($configSpec.Type)) {
        throw "Unable to determine rclone remote backend type for '$mountKey'."
    }

    # Ensure the single shared authenticated rclone rcd daemon is running
    $rcdSession = Ensure-VirtualDriveSharedDaemon -CacheDirectory $CacheDirectory -RclonePath $rclonePath -EnvironmentVariables $configSpec.NonConfigEnv -InitialBwLimit $InitialBwLimit
    $rcPort = [int]$rcdSession['Port']
    $rcUser = [string]$rcdSession['User']
    $rcPass = [string]$rcdSession['Pass']
    $rcdPid = [int]$rcdSession['Pid']
    $logPath = [string]$rcdSession['LogPath']

    $rcdProc = $null
    try { $rcdProc = Get-Process -Id $rcdPid -ErrorAction SilentlyContinue } catch { }

    # Create or refresh the per-account remote strictly in memory (no plaintext secrets written to disk)
    $existingRemotes = @()
    try {
        $remResp = Invoke-VirtualDriveRcRequest -Port $rcPort -Method 'config/listremotes' -Body @{} -User $rcUser -Pass $rcPass -TimeoutSec 3
        if ($remResp -and $remResp.PSObject.Properties['remotes'] -and $remResp.remotes) {
            $existingRemotes = @($remResp.remotes)
        }
    } catch { }
    if ($existingRemotes -contains $uniqueRemoteName) {
        try {
            $null = Invoke-VirtualDriveRcRequest -Port $rcPort -Method 'config/delete' -Body @{ name = $uniqueRemoteName } -User $rcUser -Pass $rcPass -TimeoutSec 3
        } catch { }
    }

    if ($configSpec.Type -eq 'drive') {
        if (-not $configSpec.Parameters.ContainsKey('pacer_min_sleep')) { $configSpec.Parameters['pacer_min_sleep'] = '10ms' }
        if (-not $configSpec.Parameters.ContainsKey('chunk_size')) { $configSpec.Parameters['chunk_size'] = '32M' }
        if (-not $configSpec.Parameters.ContainsKey('upload_cutoff')) { $configSpec.Parameters['upload_cutoff'] = '32M' }
    }

    $createPayload = @{
        name = $uniqueRemoteName
        type = [string]$configSpec.Type
        parameters = $configSpec.Parameters
        opt = @{
            noObscure = $true
            nonInteractive = $true
            noOutput = $true
        }
    }
    try {
        $null = Invoke-VirtualDriveRcRequest -Port $rcPort -Method 'config/create' -Body $createPayload -User $rcUser -Pass $rcPass -TimeoutSec 5
    } catch {
        throw "Failed to register in-memory rclone remote '$uniqueRemoteName': $($_.Exception.Message)"
    }

    if (-not [string]::IsNullOrEmpty($InitialBwLimit) -and $InitialBwLimit -ne 'off') {
        $effectiveInitialBwLimit = if ($InitialBwLimit.Contains(':')) { $InitialBwLimit } else { "${InitialBwLimit}:off" }
        try {
            $null = Invoke-VirtualDriveRcRequest -Port $rcPort -Method 'core/bwlimit' -Body @{ rate = $effectiveInitialBwLimit } -User $rcUser -Pass $rcPass -TimeoutSec 2
        } catch { }
    }

    $fsName = "${uniqueRemoteName}:"
    $mountOpt = @{
        VolumeName = $volName
        NetworkMode = $false
        AttrTimeout = 30000000000L
    }
    if ($onLinux) {
        $mountOpt['AllowOther'] = $true
    } else {
        $mountOpt['ExtraFlags'] = @('--ThreadCount=24', '--FileSystemName=NTFS')
    }

    $vfsOpt = @{
        CacheMode = 2
        DirCacheTime = 259200000000000L
        ReadAhead = 16777216L
        WriteBack = 1000000000L
        CachePollInterval = 20000000000L
        CacheMaxAge = (ConvertTo-RcloneDurationNanoseconds -Duration $vfsCacheMaxAge)
        CacheMaxSize = ([int64]$CacheMaxGigabytes * 1024L * 1024L * 1024L)
        FastFingerprint = $true
        ChunkSize = 4194304L
        ChunkSizeLimit = 33554432L
    }
    if ($ReadOnly) {
        $vfsOpt['ReadOnly'] = $true
    }

    if ($Progress) {
        $Progress.Stage = 'Waiting for provider readiness...'
    }

    $mountBody = @{
        fs = $fsName
        mountPoint = $mountPoint
        mountOpt = $mountOpt
        vfsOpt = $vfsOpt
    }

    try {
        $null = Invoke-VirtualDriveRcRequest -Port $rcPort -Method 'mount/mount' -Body $mountBody -User $rcUser -Pass $rcPass -TimeoutSec ([Math]::Max(15, [Math]::Min(60, $TimeoutSeconds)))
    } catch {
        $mountErrMsg = [string]$_.Exception.Message
        try { $null = Invoke-VirtualDriveRcRequest -Port $rcPort -Method 'config/delete' -Body @{ name = $uniqueRemoteName } -User $rcUser -Pass $rcPass -TimeoutSec 2 } catch { }
        throw "rclone rcd mount/mount failed for '$uniqueRemoteName' on '$mountPoint': $mountErrMsg"
    }

    $script:ActiveMountProcesses[$mountKey] = $rcdProc
    $script:ProviderDriveMapping[$mountKey] = $letter
    $script:MountProcess = $rcdProc

    $mountMeta = @{
        MountKey = $mountKey
        UniqueRemoteName = $uniqueRemoteName
        RemoteName = $RemoteName
        ProviderId = $resolvedProvider
        AccountId = $AccountId
        DriveLetter = $letter
        DriveRoot = $driveRoot
        MountPoint = $mountPoint
        VolumeLabel = $volName
        ReadOnly = [bool]$ReadOnly
        CacheDirectory = [string]$rcdSession['CacheDirectory']
        CacheMaxGigabytes = [int]$CacheMaxGigabytes
        InitialBwLimit = [string]$InitialBwLimit
        VfsCacheMaxAge = [string]$vfsCacheMaxAge
        Fs = $fsName
        DiskCachePath = ''
        DiskCacheMetaPath = ''
        MountedAtUtc = [DateTime]::UtcNow.ToString('o')
    }
    if (-not $rcdSession.ContainsKey('Mounts') -or $null -eq $rcdSession['Mounts']) {
        $rcdSession['Mounts'] = @{}
    }
    $rcdSession['Mounts'][$mountKey] = $mountMeta
    $rcdSession = Save-SharedRcdSessionState -Session $rcdSession

    $script:SharedRcdMountSpecs[$mountKey] = @{
        RemoteName = $RemoteName
        ProviderId = $resolvedProvider
        AccountId = $AccountId
        DriveLetter = $letter
        VolumeLabel = $volName
        CacheDirectory = $CacheDirectory
        ReadOnly = [bool]$ReadOnly
        CacheMaxGigabytes = [int]$CacheMaxGigabytes
        InitialBwLimit = [string]$InitialBwLimit
        EnvironmentVariables = if ($EnvironmentVariables) { $EnvironmentVariables.Clone() } else { @{} }
    }

    $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
    while ($stopwatch.Elapsed.TotalSeconds -lt $TimeoutSeconds) {
        if (-not (Test-SharedRcdProcessAlive -ProcessId $rcdPid)) {
            $err = ''
            if (Test-Path -LiteralPath $logPath) {
                try {
                    $err = (Get-Content -LiteralPath $logPath -Tail 20 -ErrorAction SilentlyContinue) -join "`n"
                } catch { }
            }
            $script:ActiveMountProcesses.Remove($mountKey)
            $script:ProviderDriveMapping.Remove($mountKey)
            if ($script:MountProcess -eq $rcdProc) { $script:MountProcess = $null }
            throw "rclone rcd exited prematurely: $err"
        }

        $isMounted = if ($onLinux) {
            $liveMounts = @(Get-SharedRcdMountList -Session $rcdSession)
            (@($liveMounts | Where-Object { ([string]$_.MountPoint).TrimEnd('/') -eq $mountPoint.TrimEnd('/') }).Count -gt 0)
        } else {
            ([System.IO.DriveInfo]::GetDrives().Name -contains $driveRoot)
        }

        if ($isMounted) {
            if ($Progress) {
                $Progress.Stage = "Verifying $letter`: mount"
            }
            # Bounded root probe (reduced from default 10s to 5s for fast Google Drive responsiveness)
            # Legacy check signature: Test-VirtualDriveFilesystem -DriveRoot $driveRoot -TimeoutSeconds 10
            $filesystemCheck = Test-VirtualDriveFilesystem -DriveRoot $driveRoot -TimeoutSeconds 5
            $filesystemVerified = [bool]$filesystemCheck.Success

            if (-not $filesystemCheck.Success) {
                if ($filesystemCheck.State -eq 'Timeout') {
                    # Mount process remains running; probe rclone RC port responsiveness
                    $isProcAlive = (Test-SharedRcdProcessAlive -ProcessId $rcdPid)
                    $isRcAlive = $false
                    if ($rcPort -gt 0) {
                        try {
                            $null = Invoke-VirtualDriveRcRequest -Port $rcPort -Method 'vfs/stats' -Body @{ fs = $fsName } -User $rcUser -Pass $rcPass -TimeoutSec 1
                            $isRcAlive = $true
                        } catch {
                            try {
                                $null = Invoke-VirtualDriveRcRequest -Port $rcPort -Method 'core/version' -Body @{} -User $rcUser -Pass $rcPass -TimeoutSec 1
                                $isRcAlive = $true
                            } catch { }
                        }
                    }

                    if ($isProcAlive -and ($isRcAlive -or $rcPort -le 0)) {
                        # Slow initial directory response; allow a bounded retry of 3 seconds
                        $retryCheck = Test-VirtualDriveFilesystem -DriveRoot $driveRoot -TimeoutSeconds 3
                        if ($retryCheck.Success) {
                            $filesystemCheck = $retryCheck
                            $filesystemVerified = $true
                        } else {
                            # Drive letter is present in Windows and rclone process is alive;
                            # mark FilesystemUnverified rather than throwing an unrecoverable exception
                            $filesystemVerified = $false
                        }
                    } else {
                        throw "Mount process $rcdPid remains running, but the filesystem root check timed out and rclone RC is unresponsive: $($filesystemCheck.Error)"
                    }
                } else {
                    # Newly registered WinFsp / WebDAV roots can briefly fail initial
                    # enumeration right after DriveInfo::GetDrives() sees the letter.
                    # Retry quickly before tearing down the mount.
                    for ($fsRetry = 1; $fsRetry -le 3 -and -not $filesystemCheck.Success; $fsRetry++) {
                        if (-not (Test-SharedRcdProcessAlive -ProcessId $rcdPid)) {
                            break
                        }
                        [System.Threading.Thread]::Sleep(750)
                        $retryCheck = Test-VirtualDriveFilesystem -DriveRoot $driveRoot -TimeoutSeconds 5
                        if ($retryCheck.Success) {
                            $filesystemCheck = $retryCheck
                            $filesystemVerified = $true
                            break
                        }
                        $filesystemCheck = $retryCheck
                    }

                    if (-not $filesystemCheck.Success) {
                        $retryProcAlive = (Test-SharedRcdProcessAlive -ProcessId $rcdPid)
                        $retryRcAlive = $false
                        if ($filesystemCheck.State -eq 'Timeout' -and $retryProcAlive) {
                            if ($rcPort -le 0) {
                                $retryRcAlive = $true
                            } else {
                                try {
                                    $null = Invoke-VirtualDriveRcRequest -Port $rcPort -Method 'vfs/stats' -Body @{ fs = $fsName } -User $rcUser -Pass $rcPass -TimeoutSec 1
                                    $retryRcAlive = $true
                                } catch {
                                    try {
                                        $null = Invoke-VirtualDriveRcRequest -Port $rcPort -Method 'core/version' -Body @{} -User $rcUser -Pass $rcPass -TimeoutSec 1
                                        $retryRcAlive = $true
                                    } catch { }
                                }
                            }
                        }

                        if ($filesystemCheck.State -eq 'Timeout' -and $retryProcAlive -and $retryRcAlive) {
                            $filesystemVerified = $false
                        } else {
                            $cleanup = Stop-VirtualDriveMount -ProviderId $resolvedProvider -AccountId $AccountId -DriveLetter $letter
                            if (-not $cleanup.Success -or -not $cleanup.Verified) {
                                throw "Filesystem verification failed: $($filesystemCheck.Error) Cleanup could not be verified: $($cleanup.Message)"
                            }
                            throw "Mount process started, but filesystem verification failed: $($filesystemCheck.Error)"
                        }
                    }
                }
            }

            # Asynchronously pre-warm the root directory cache using native CLR threadpool
            # (avoids PowerShell ScriptBlock TLS crash in CLR ThreadPool)
            if ($rcPort -gt 0) {
                try {
                    if (([System.Management.Automation.PSTypeName]'NSCloudDrive.VirtualDriveHelper').Type) {
                        [NSCloudDrive.VirtualDriveHelper]::PrewarmRoot($rcPort, $rcUser, $rcPass, $fsName)
                    }
                } catch { }
            }

            # Reconcile into the cache root reported by this rclone VFS; token
            # refreshes can change the {hash} directory name. RC health alone does not
            # prove remote authentication, so remote completion remains separately tracked.
            try {
                $mountedVfsStats = Get-VirtualDriveVfsStats -DriveLetter $letter -AccountId $mountKey -ProviderId $resolvedProvider
                $actualVfsPath = if ($mountedVfsStats -and $mountedVfsStats.DiskCachePath) { [string]$mountedVfsStats.DiskCachePath } else { '' }
                $actualMetaPath = if ($mountedVfsStats -and $mountedVfsStats.DiskCacheMetaPath) { [string]$mountedVfsStats.DiskCacheMetaPath } else { '' }
                if ($actualVfsPath) {
                    $rcdSession['Mounts'][$mountKey]['DiskCachePath'] = $actualVfsPath
                    $rcdSession['Mounts'][$mountKey]['DiskCacheMetaPath'] = $actualMetaPath
                    $rcdSession = Save-SharedRcdSessionState -Session $rcdSession
                }
                if ($actualVfsPath -and $actualMetaPath) {
                    $null = Sync-VirtualDriveOrphanedVfsCache -CacheDirectory $CacheDirectory -AccountId $mountKey -DriveLetter $letter `
                        -RemoteName $uniqueRemoteName -TargetVfsPath $actualVfsPath -TargetVfsMetaPath $actualMetaPath
                } elseif (Get-Command Write-NSCloudLog -ErrorAction SilentlyContinue) {
                    Write-NSCloudLog -Severity 'Warning' -AccountId $mountKey -Operation 'vfs-reconciliation' `
                        -Message 'The mounted VFS cache root could not be verified; historical staged files were preserved without copying.'
                }
            } catch {
                if (Get-Command Write-NSCloudLog -ErrorAction SilentlyContinue) {
                    try {
                        Write-NSCloudLog -Severity 'Warning' -AccountId $mountKey -Operation 'vfs-reconciliation' `
                            -Message "Non-blocking orphan cache sync failed: $($_.Exception.Message)"
                    } catch { }
                }
            }

            return [ordered]@{
                Success = $true
                ProviderId = $resolvedProvider
                AccountId = $AccountId
                DriveLetter = $letter
                DriveRoot = $driveRoot
                VolumeLabel = $volName
                ProcessId = $rcdPid
                LogPath = $logPath
                FilesystemVerified = $filesystemVerified # FilesystemVerified = $true when verified
                FilesystemUnverified = (-not $filesystemVerified)
                RcPort = $rcPort
                UniqueRemoteName = $uniqueRemoteName
                Fs = $fsName
                SharedDaemon = $true
            }
        }

        [System.Threading.Thread]::Sleep(250)
    }

    # If timeout elapsed without mount appearing
    $cleanup = Stop-VirtualDriveMount -ProviderId $resolvedProvider -AccountId $AccountId -DriveLetter $letter
    if (-not $cleanup.Success -or -not $cleanup.Verified) {
        throw "Mount operation timed out waiting for $driveRoot to appear in Windows, and cleanup could not be verified: $($cleanup.Message)"
    }
    throw "Mount operation timed out waiting for $driveRoot to appear in Windows."
}

function Stop-VirtualDriveMount(
    [string]$ProviderId = '',
    [string]$AccountId = '',
    [string]$DriveLetter = ''
) {
    $stoppedAny = $false
    $stopErrors = [System.Collections.Generic.List[string]]::new()
    $managedProcessIds = [System.Collections.Generic.List[int]]::new()

    # Determine which targets to stop
    $targets = @()
    $lettersToClean = @()
    $tbAccountsToStop = [System.Collections.Generic.List[string]]::new()
    $tbAccountSeen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $addTbAccountToStop = {
        param([string]$CandidateAccountId)
        $normId = if ($null -eq $CandidateAccountId) { '' } else { [string]$CandidateAccountId }
        if ($tbAccountSeen.Add($normId)) {
            [void]$tbAccountsToStop.Add($normId)
        }
    }
    $testIsTeraBoxMountSpec = {
        param([object]$Spec)
        if (-not ($Spec -is [System.Collections.IDictionary])) { return $false }
        $sProv = if ($Spec.Contains('ProviderId')) { ([string]$Spec['ProviderId']).ToLowerInvariant() } else { '' }
        $sRem = if ($Spec.Contains('RemoteName')) { ([string]$Spec['RemoteName']).ToLowerInvariant() } else { '' }
        $sUni = if ($Spec.Contains('UniqueRemoteName')) { ([string]$Spec['UniqueRemoteName']).ToLowerInvariant() } else { '' }
        $sFs = if ($Spec.Contains('Fs')) { ([string]$Spec['Fs']).ToLowerInvariant() } else { '' }
        return ($sProv -eq 'terabox' -or $sRem -eq 'terabox' -or $sUni -match '^terabox(_|$)' -or $sFs -match '^terabox(_|:|$)')
    }

    if (-not [string]::IsNullOrEmpty($AccountId)) {
        $targets += $AccountId
        try {
            $account = Get-CloudAccount -AccountId $AccountId
            if ($account) {
                if ([string]::IsNullOrWhiteSpace($DriveLetter) -and $account.DriveLetter) {
                    $ownedLetter = ([string]$account.DriveLetter).ToUpperInvariant().TrimEnd(':').TrimEnd('\')
                    $lettersToClean += $ownedLetter
                }
                $accProv = if ($account -is [System.Collections.IDictionary] -and $account.Contains('ProviderId')) {
                    [string]$account['ProviderId']
                } elseif ($account.PSObject.Properties['ProviderId']) {
                    [string]$account.ProviderId
                } else { '' }
                if ([string]::Equals($accProv, 'terabox', [System.StringComparison]::OrdinalIgnoreCase)) {
                    & $addTbAccountToStop $AccountId
                }
            }
        } catch { }
    } elseif (-not [string]::IsNullOrEmpty($ProviderId)) {
        $targets += $ProviderId
    } elseif (-not [string]::IsNullOrEmpty($DriveLetter)) {
        $cleanLetter = $DriveLetter.ToUpperInvariant().TrimEnd(':').TrimEnd('\')
        $lettersToClean += $cleanLetter
        foreach ($pidKey in $script:ProviderDriveMapping.Keys) {
            if ($script:ProviderDriveMapping[$pidKey] -eq $cleanLetter) {
                $targets += $pidKey
            }
        }
    } else {
        $targets = @($script:ActiveMountProcesses.Keys)
    }
    if (-not [string]::IsNullOrWhiteSpace($DriveLetter)) {
        $lettersToClean += $DriveLetter.ToUpperInvariant().TrimEnd(':').TrimEnd('\')
    }

    # The shared $script:MountProcess handle may point at any account's rclone
    # process (or the shared rcd daemon). Killing it as a fallback while
    # servicing a scoped request would terminate unrelated mounts.
    $hasScopeFilter = (-not [string]::IsNullOrEmpty($AccountId)) -or
                      (-not [string]::IsNullOrEmpty($ProviderId)) -or
                      (-not [string]::IsNullOrEmpty($DriveLetter))

    # First handle mounts hosted inside the shared rclone rcd daemon (only if that daemon is live)
    $sharedSess = Get-SharedRcdSessionState
    $sharedDaemonLive = $false
    if ($sharedSess) {
        try {
            $rcdPidCheck = [int]$sharedSess['Pid']
            $cimRcd = @(Get-CimInstance Win32_Process -Filter "Name = 'rclone.exe'" -ErrorAction SilentlyContinue | Where-Object { [int]$_.ProcessId -eq $rcdPidCheck -and $_.CommandLine -match '(?i)\brcd\b' })
            if (Test-IsLinuxOperatingSystem) {
                $sharedDaemonLive = Test-SharedRcdProcessAlive -ProcessId $rcdPidCheck
            } else {
                $sharedDaemonLive = ($cimRcd.Count -gt 0)
            }
        } catch {
            $sharedDaemonLive = $false
        }
    }

    $sharedDaemonPid = if ($sharedDaemonLive -and $sharedSess) { [int]$sharedSess['Pid'] } else { 0 }
    if ($sharedDaemonLive -and $sharedSess) {
        $rcPort = [int]$sharedSess['Port']
        $rcUser = [string]$sharedSess['User']
        $rcPass = [string]$sharedSess['Pass']
        $mountsDict = if ($sharedSess.ContainsKey('Mounts') -and $sharedSess['Mounts'] -is [System.Collections.IDictionary]) { $sharedSess['Mounts'] } else { @{} }

        if (-not $hasScopeFilter) {
            foreach ($mk in @($mountsDict.Keys)) {
                $m = $mountsDict[$mk]
                if ($m -is [System.Collections.IDictionary]) {
                    $mLetter = [string]($m['DriveLetter'])
                    if ($mLetter) { $lettersToClean += $mLetter }
                    if (& $testIsTeraBoxMountSpec $m) {
                        $tbAccId = if ($m.Contains('AccountId')) { [string]$m['AccountId'] } else { '' }
                        & $addTbAccountToStop $tbAccId
                    }
                }
                if ($script:SharedRcdMountSpecs.ContainsKey($mk)) { $script:SharedRcdMountSpecs.Remove($mk) }
            }
            if ((Stop-VirtualDriveSharedDaemonProcess -Session $sharedSess)) {
                $stoppedAny = $true
            }
        } else {
            $liveMounts = @(Get-SharedRcdMountList -Session $sharedSess)
            $keysToUnmount = [System.Collections.Generic.List[string]]::new()
            $mountPointsToUnmount = [System.Collections.Generic.List[string]]::new()
            $remotesToDelete = [System.Collections.Generic.List[string]]::new()

            foreach ($mk in @($mountsDict.Keys)) {
                $m = $mountsDict[$mk]
                $mLetter = ([string]$m['DriveLetter']).ToUpperInvariant().TrimEnd(':').TrimEnd('\')
                $mProv = [string]$m['ProviderId']
                $mAcc = [string]$m['AccountId']
                $matches = $false
                if ($AccountId) {
                    $matches = [string]::Equals($mk, $AccountId, [System.StringComparison]::OrdinalIgnoreCase) -or
                               [string]::Equals($mAcc, $AccountId, [System.StringComparison]::OrdinalIgnoreCase)
                } elseif ($ProviderId) {
                    $matches = [string]::Equals($mk, $ProviderId, [System.StringComparison]::OrdinalIgnoreCase) -or
                               ([string]::IsNullOrEmpty($mAcc) -and [string]::Equals($mProv, $ProviderId, [System.StringComparison]::OrdinalIgnoreCase))
                } elseif ($DriveLetter) {
                    $cleanDl = $DriveLetter.ToUpperInvariant().TrimEnd(':').TrimEnd('\')
                    $matches = [string]::Equals($mLetter, $cleanDl, [System.StringComparison]::OrdinalIgnoreCase)
                }
                if ($matches) {
                    [void]$keysToUnmount.Add([string]$mk)
                    if ($m['MountPoint']) { [void]$mountPointsToUnmount.Add([string]$m['MountPoint']) }
                    if ($m['UniqueRemoteName']) { [void]$remotesToDelete.Add([string]$m['UniqueRemoteName']) }
                    if ($mLetter) { $lettersToClean += $mLetter }
                    if (& $testIsTeraBoxMountSpec $m) {
                        $tbAccId = if (-not [string]::IsNullOrEmpty($mAcc)) { $mAcc } else { $AccountId }
                        & $addTbAccountToStop $tbAccId
                    }
                }
            }

            foreach ($lm in $liveMounts) {
                $lmMp = if ($lm.PSObject.Properties['MountPoint']) { [string]$lm.MountPoint } else { '' }
                $lmFs = if ($lm.PSObject.Properties['Fs']) { [string]$lm.Fs } else { '' }
                $lmRemote = ($lmFs -split ':', 2)[0]
                $lmMatch = $false
                if ($AccountId) {
                    $expRemote = Resolve-VirtualDriveRemoteName -AccountId $AccountId -ProviderId $ProviderId
                    $lmMatch = [string]::Equals($lmRemote, $AccountId, [System.StringComparison]::OrdinalIgnoreCase) -or
                               [string]::Equals($lmRemote, $expRemote, [System.StringComparison]::OrdinalIgnoreCase)
                } elseif ($DriveLetter) {
                    $cleanDl = $DriveLetter.ToUpperInvariant().TrimEnd(':').TrimEnd('\')
                    $lmMatch = [string]::Equals($lmMp.TrimEnd('\'), "${cleanDl}:", [System.StringComparison]::OrdinalIgnoreCase)
                } elseif ($ProviderId) {
                    $lmMatch = [string]::Equals($lmRemote, $ProviderId, [System.StringComparison]::OrdinalIgnoreCase)
                }
                if ($lmMatch -and $lmMp -and -not $mountPointsToUnmount.Contains($lmMp)) {
                    [void]$mountPointsToUnmount.Add($lmMp)
                    if ($lmRemote -and -not $remotesToDelete.Contains($lmRemote)) { [void]$remotesToDelete.Add($lmRemote) }
                }
                if ($lmMatch -and $lmRemote -match '(?i)^terabox(_|$)') {
                    if ($lmRemote -ieq 'terabox') {
                        & $addTbAccountToStop $AccountId
                    } elseif (-not [string]::IsNullOrEmpty($AccountId)) {
                        & $addTbAccountToStop $AccountId
                    } elseif ($lmRemote -match '(?i)^terabox_(.+)$') {
                        & $addTbAccountToStop $Matches[1]
                    }
                }
            }

            foreach ($mpTarget in $mountPointsToUnmount) {
                try {
                    $null = Invoke-VirtualDriveRcRequest -Port $rcPort -Method 'mount/unmount' -Body @{ mountPoint = $mpTarget } -User $rcUser -Pass $rcPass -TimeoutSec 5
                    $stoppedAny = $true
                } catch {
                    $stopErrors.Add((Format-SanitizedDiagnosticMessage ([string]$_.Exception.Message)))
                }
            }
            foreach ($remName in $remotesToDelete) {
                try { $null = Invoke-VirtualDriveRcRequest -Port $rcPort -Method 'config/delete' -Body @{ name = $remName } -User $rcUser -Pass $rcPass -TimeoutSec 2 } catch { }
            }
            foreach ($k in $keysToUnmount) {
                if ($mountsDict.ContainsKey($k)) { $mountsDict.Remove($k) }
                if ($script:SharedRcdMountSpecs.ContainsKey($k)) { $script:SharedRcdMountSpecs.Remove($k) }
                if ($script:ActiveMountProcesses.ContainsKey($k)) { $script:ActiveMountProcesses.Remove($k) }
                if ($script:ProviderDriveMapping.ContainsKey($k)) { $script:ProviderDriveMapping.Remove($k) }
            }

            $remainingSharedMounts = @(Get-SharedRcdMountList -Session $sharedSess)
            if ($remainingSharedMounts.Count -eq 0 -and $mountsDict.Count -eq 0) {
                Stop-VirtualDriveSharedDaemonProcess -Session $sharedSess | Out-Null
            } else {
                $sharedSess['Mounts'] = $mountsDict
                $null = Save-SharedRcdSessionState -Session $sharedSess
            }
        }
    } else {
        # If shared rcd already exited, still check persisted Mounts so orphaned TeraBox bridges are stopped
        $persistedSess = Get-SharedRcdSessionState -IncludeStopped
        if ($persistedSess -and $persistedSess.ContainsKey('Mounts') -and $persistedSess['Mounts'] -is [System.Collections.IDictionary]) {
            $pMounts = $persistedSess['Mounts']
            foreach ($mk in @($pMounts.Keys)) {
                $m = $pMounts[$mk]
                if (-not (& $testIsTeraBoxMountSpec $m)) { continue }
                $mAcc = if ($m.Contains('AccountId')) { [string]$m['AccountId'] } else { '' }
                $mProv = if ($m.Contains('ProviderId')) { [string]$m['ProviderId'] } else { '' }
                $mLetter = if ($m.Contains('DriveLetter')) { ([string]$m['DriveLetter']).ToUpperInvariant().TrimEnd(':').TrimEnd('\') } else { '' }
                if (-not $hasScopeFilter) {
                    & $addTbAccountToStop $mAcc
                } elseif ($AccountId -and ([string]::Equals($mk, $AccountId, [System.StringComparison]::OrdinalIgnoreCase) -or [string]::Equals($mAcc, $AccountId, [System.StringComparison]::OrdinalIgnoreCase))) {
                    & $addTbAccountToStop $(if (-not [string]::IsNullOrEmpty($mAcc)) { $mAcc } else { $AccountId })
                } elseif ($ProviderId -and ([string]::Equals($mk, $ProviderId, [System.StringComparison]::OrdinalIgnoreCase) -or ([string]::IsNullOrEmpty($mAcc) -and [string]::Equals($mProv, $ProviderId, [System.StringComparison]::OrdinalIgnoreCase)))) {
                    & $addTbAccountToStop $mAcc
                } elseif ($DriveLetter -and [string]::Equals($mLetter, $DriveLetter.ToUpperInvariant().TrimEnd(':').TrimEnd('\'), [System.StringComparison]::OrdinalIgnoreCase)) {
                    & $addTbAccountToStop $mAcc
                }
            }
        }
    }

    foreach ($target in $targets) {
        if ($script:ProviderDriveMapping.ContainsKey($target)) {
            $lettersToClean += $script:ProviderDriveMapping[$target]
        }
        if ($script:ActiveMountProcesses.ContainsKey($target)) {
            $p = $script:ActiveMountProcesses[$target]
            $isSharedDaemonHandle = ($p -and $sharedDaemonPid -gt 0 -and [int]$p.Id -eq $sharedDaemonPid)
            if ($p -and (-not $p.HasExited) -and (-not $isSharedDaemonHandle)) {
                try {
                    $managedProcessIds.Add([int]$p.Id)
                    $p.Kill()
                    if ($p.WaitForExit(5000)) { $stoppedAny = $true }
                    else { $stopErrors.Add("Mount process $($p.Id) did not exit within 5 seconds.") }
                } catch { $stopErrors.Add((Format-SanitizedDiagnosticMessage ([string]$_.Exception.Message))) }
            }
            $script:ActiveMountProcesses.Remove($target)
        }
        if ($script:ProviderDriveMapping.ContainsKey($target)) {
            $script:ProviderDriveMapping.Remove($target)
        }
        if ($script:SharedRcdMountSpecs.ContainsKey($target)) {
            $script:SharedRcdMountSpecs.Remove($target)
        }
    }

    if (-not $hasScopeFilter -and $targets.Count -eq 0 -and $script:MountProcess -and (-not $script:MountProcess.HasExited)) {
        $isSharedMountHandle = ($sharedDaemonPid -gt 0 -and [int]$script:MountProcess.Id -eq $sharedDaemonPid)
        if (-not $isSharedMountHandle) {
            try {
                $script:MountProcess.Kill()
                $script:MountProcess.WaitForExit(5000) | Out-Null
                $stoppedAny = $true
            } catch { }
        }
        $script:MountProcess = $null
    }

    # Clean any stale network redirector or subst mappings for affected drive letters
    foreach ($cl in ($lettersToClean | Select-Object -Unique)) {
        Clear-StaleDriveLetterMapping -DriveLetter $cl
    }

    $onLinux = Test-IsLinuxOperatingSystem

    if ([string]::Equals($ProviderId, 'terabox', [System.StringComparison]::OrdinalIgnoreCase) -or
        $AccountId -match '(?i)terabox' -or
        ($targets -contains 'terabox')) {
        & $addTbAccountToStop $AccountId
    }

    # If stopping TeraBox on Windows, also gracefully terminate matching TeraBox bridge tenants
    if (-not $onLinux -and $tbAccountsToStop.Count -gt 0) {
        foreach ($tbAccId in $tbAccountsToStop) {
            try { [void](Stop-TeraBoxBridge -AccountId $tbAccId) } catch { }
        }
    }

    if ($onLinux) {
        try {
            $fuseUnmountCmd = Get-Command 'fusermount3', 'fusermount' -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($AccountId -or $ProviderId) {
                $provKey = if ($ProviderId) { $ProviderId } else { 'gdrive' }
                if (Get-Command Resolve-ProviderMountPoint -ErrorAction SilentlyContinue) {
                    $mountPointToUnmount = Resolve-ProviderMountPoint -ProviderId $provKey -AccountId $AccountId
                    if ($mountPointToUnmount -and (Test-Path -LiteralPath $mountPointToUnmount)) {
                        if ($fuseUnmountCmd) {
                            & $fuseUnmountCmd.Source -u -z $mountPointToUnmount 2>$null
                        }
                    }
                }
            }
        } catch { }

        return [ordered]@{
            Success = $true
            Verified = $true
            Stopped = $stoppedAny
            Message = if ($stoppedAny) { 'Virtual drive unmounted and verified.' } else { 'No matching virtual drive mount remained.' }
        }
    }

    # Clean up any matching orphaned rclone processes on Windows. Ownership is decided by
    # the per-account cache/log path segment rclone was started with: account
    # mounts embed their AccountId, legacy provider mounts do not. A scoped
    # request must never terminate a process owned by a different account, and
    # a provider-wide request must not terminate any account-owned process.
    try {
        $savedAccountIds = @()
        try { $savedAccountIds = @((Get-CloudAccounts) | ForEach-Object { [string]$_.Id }) } catch { }
        $orphans = Get-CimInstance Win32_Process -Filter "Name = 'rclone.exe'" -ErrorAction SilentlyContinue | Where-Object { $_.CommandLine -match '\bmount\b' }
        foreach ($proc in $orphans) {
            if ([string]::IsNullOrEmpty($proc.CommandLine)) { continue }
            $ownerAccountId = ''
            foreach ($accId in $savedAccountIds) {
                if (-not [string]::IsNullOrEmpty($accId) -and $proc.CommandLine.Contains($accId)) { $ownerAccountId = $accId; break }
            }

            if (-not [string]::IsNullOrEmpty($ownerAccountId)) {
                # Account-owned process: only a request scoped to this exact
                # account (and, when a letter is known, that letter) may stop it.
                if ([string]::Equals($ownerAccountId, [string]$AccountId, [System.StringComparison]::OrdinalIgnoreCase)) {
                    if ((-not [string]::IsNullOrEmpty($DriveLetter)) -or $lettersToClean.Count -gt 0) {
                        $ownedLetter = if (-not [string]::IsNullOrEmpty($DriveLetter)) {
                            $DriveLetter.ToUpperInvariant().TrimEnd(':').TrimEnd('\')
                        } else { [string]$lettersToClean[0] }
                        $targetPattern = "(?i)\bmount\b.*\s+[`"']?${ownedLetter}:\\?[`"']?(\s+|$)"
                        if ($proc.CommandLine -match $targetPattern) {
                            try { Stop-Process -Id $proc.ProcessId -Force -ErrorAction Stop; $stoppedAny = $true } catch { $stopErrors.Add((Format-SanitizedDiagnosticMessage ([string]$_.Exception.Message))) }
                        }
                    } else {
                        try { Stop-Process -Id $proc.ProcessId -Force -ErrorAction Stop; $stoppedAny = $true } catch { $stopErrors.Add((Format-SanitizedDiagnosticMessage ([string]$_.Exception.Message))) }
                    }
                } elseif (-not $hasScopeFilter -and $proc.CommandLine -match '(?i)NSCloudDrive[\\/]+logs[\\/]+rclone-') {
                    try { Stop-Process -Id $proc.ProcessId -Force -ErrorAction Stop; $stoppedAny = $true } catch { $stopErrors.Add((Format-SanitizedDiagnosticMessage ([string]$_.Exception.Message))) }
                }
                continue
            }

            # Legacy (no account) mount process. Only legacy scopes reach here:
            # a request carrying an AccountId must never stop unowned mounts.
            if ([string]::IsNullOrEmpty($AccountId)) {
                $shouldStop = $false
                if ((-not [string]::IsNullOrEmpty($DriveLetter)) -and (-not [string]::IsNullOrEmpty($ProviderId))) {
                    $ownedLetter = $DriveLetter.ToUpperInvariant().TrimEnd(':').TrimEnd('\')
                    $targetPattern = "(?i)\bmount\b.*\s+[`"']?${ownedLetter}:\\?[`"']?(\s+|$)"
                    $shouldStop = ($proc.CommandLine -match $targetPattern -and $proc.CommandLine -match "(?i)\b${ProviderId}:")
                } elseif ([string]::IsNullOrEmpty($DriveLetter) -and (-not [string]::IsNullOrEmpty($ProviderId))) {
                    $shouldStop = ($proc.CommandLine -match "(?i)\b${ProviderId}:")
                } elseif ([string]::IsNullOrEmpty($DriveLetter) -and [string]::IsNullOrEmpty($ProviderId)) {
                    $shouldStop = $true
                }
                if ($shouldStop) {
                    try { Stop-Process -Id $proc.ProcessId -Force -ErrorAction Stop; $stoppedAny = $true } catch { $stopErrors.Add((Format-SanitizedDiagnosticMessage ([string]$_.Exception.Message))) }
                }
            } elseif (-not $hasScopeFilter) {
                # Unscoped shutdown is limited to this application's legacy
                # rclone processes. Never terminate unrelated rclone mounts.
                $appLogPattern = '(?i)NSCloudDrive[\\/]+logs[\\/]+rclone-'
                if ($proc.CommandLine -match $appLogPattern -or $managedProcessIds.Contains([int]$proc.ProcessId)) {
                    try { Stop-Process -Id $proc.ProcessId -Force -ErrorAction Stop; $stoppedAny = $true } catch { $stopErrors.Add((Format-SanitizedDiagnosticMessage ([string]$_.Exception.Message))) }
                }
            }
        }
    } catch {
        $stopErrors.Add((Format-SanitizedDiagnosticMessage ([string]$_.Exception.Message)))
    }

    foreach ($cl in ($lettersToClean | Select-Object -Unique)) {
        Clear-StaleDriveLetterMapping -DriveLetter $cl
    }

    $cleanLetters = @($lettersToClean | Select-Object -Unique)
    $deadline = [DateTime]::UtcNow.AddSeconds(10)
    $remainingProcesses = @()
    $remainingDrives = @()
    do {
        $remainingProcesses = @()
        $remainingDrives = @()
        try {
            $processes = @(Get-CimInstance Win32_Process -Filter "Name = 'rclone.exe'" -ErrorAction Stop |
                Where-Object { $_.CommandLine -match '\bmount\b' })
            foreach ($proc in $processes) {
                $commandLine = [string]$proc.CommandLine
                $ownedByAccount = ''
                foreach ($accId in $savedAccountIds) {
                    if (-not [string]::IsNullOrEmpty($accId) -and $commandLine.Contains($accId)) {
                        $ownedByAccount = $accId
                        break
                    }
                }
                $matchesRequest = $false
                if (-not [string]::IsNullOrEmpty($AccountId)) {
                    $matchesRequest = [string]::Equals($ownedByAccount, $AccountId, [System.StringComparison]::OrdinalIgnoreCase)
                } elseif (-not [string]::IsNullOrEmpty($ProviderId)) {
                    if ([string]::IsNullOrEmpty($ownedByAccount) -and $commandLine -match "(?i)\b${ProviderId}:") {
                        if (-not [string]::IsNullOrEmpty($DriveLetter)) {
                            $cleanLetter = $DriveLetter.ToUpperInvariant().TrimEnd(':').TrimEnd('\')
                            $targetPattern = "(?i)\bmount\b.*\s+[`"']?${cleanLetter}:\\?[`"']?(\s+|$)"
                            $matchesRequest = $commandLine -match $targetPattern
                        } else {
                            $matchesRequest = $true
                        }
                    }
                } elseif ($commandLine -match '(?i)NSCloudDrive[\\/]+logs[\\/]+rclone-') {
                    $matchesRequest = $true
                }
                if ($matchesRequest) { $remainingProcesses += $proc }
            }
        } catch {
            $stopErrors.Add((Format-SanitizedDiagnosticMessage ([string]$_.Exception.Message)))
            break
        }

        foreach ($cl in $cleanLetters) {
            $root = "$cl`:\"
            if ([System.IO.DriveInfo]::GetDrives().Name -contains $root) {
                $remainingDrives += $root
            }
        }

        if ($remainingProcesses.Count -eq 0 -and $remainingDrives.Count -eq 0) {
            return [ordered]@{
                Success = $true
                Verified = $true
                Stopped = $stoppedAny
                Message = if ($stoppedAny) { 'Virtual drive unmounted and verified.' } else { 'No matching virtual drive mount remained.' }
            }
        }
        if ([DateTime]::UtcNow -ge $deadline) { break }
        [System.Threading.Thread]::Sleep(250)
    } while ($true)

    $details = [System.Collections.Generic.List[string]]::new()
    if ($remainingProcesses.Count -gt 0) { $details.Add("$($remainingProcesses.Count) matching rclone mount process(es) are still running.") }
    if ($remainingDrives.Count -gt 0) { $details.Add("Drive $([string]::Join(', ', $remainingDrives)) is still present in Windows.") }
    foreach ($errorText in $stopErrors) {
        if ($errorText) { $details.Add($errorText) }
    }
    return [ordered]@{
        Success = $false
        Verified = $false
        Stopped = $stoppedAny
        Message = [string]::Join(' ', $details.ToArray())
    }
}

function Get-CacheUsageStatistics([string]$CacheDirectory = $script:DefaultCacheDirectory) {
    $usedBytes = [int64]0
    if (Test-Path -LiteralPath $CacheDirectory) {
        try {
            $files = Get-ChildItem -LiteralPath $CacheDirectory -Recurse -File -ErrorAction SilentlyContinue
            foreach ($f in $files) {
                $usedBytes += [int64]$f.Length
            }
        } catch { }
    }

    # Cache limits are applied per mount, not once to the shared parent folder.
    # Report the sum of account limits that use this base directory so the UI does
    # not display a fictitious 20 GiB global quota.
    $targetGigabytes = 0L
    try {
        $settings = Get-NSCloudDriveSettings
        $basePath = ConvertTo-NormalizedFullPath -Path $CacheDirectory
        $globalLimit = ConvertTo-AccountCacheMaxGigabytes -Value $settings.CacheMaxGigabytes
        if ($globalLimit -le 0) { $globalLimit = 20 }
        $matchingAccounts = 0
        foreach ($account in @($settings.Accounts)) {
            $accountBase = if ($account.CacheDirectory) { [string]$account.CacheDirectory } else { [string]$settings.CacheDirectory }
            if ((ConvertTo-NormalizedFullPath -Path $accountBase) -ne $basePath) { continue }
            $accountLimit = ConvertTo-AccountCacheMaxGigabytes -Value $account.CacheMaxGigabytes
            if ($accountLimit -le 0) { $accountLimit = $globalLimit }
            $targetGigabytes += [int64]$accountLimit
            $matchingAccounts++
        }
        if ($matchingAccounts -eq 0 -or $targetGigabytes -le 0) {
            $targetGigabytes = [int64]$globalLimit
        }
    } catch { $targetGigabytes = 20L }
    $targetMaxBytes = [int64]($targetGigabytes * 1024L * 1024L * 1024L)
    $volumeFreeBytes = [int64]0
    try {
        $root = [System.IO.Path]::GetPathRoot($CacheDirectory)
        $dInfo = [System.IO.DriveInfo]::new($root)
        if ($dInfo.IsReady) {
            $volumeFreeBytes = [int64]$dInfo.AvailableFreeSpace
        }
    } catch { }

    return [ordered]@{
        CacheDirectory = $CacheDirectory
        UsedBytes = $usedBytes
        UsedFormatted = "$([Math]::Round($usedBytes / 1GB, 2)) GiB"
        TargetMaxBytes = $targetMaxBytes
        TargetMaxFormatted = "$(([Math]::Round($targetMaxBytes / 1GB, 2)).ToString('F2', [System.Globalization.CultureInfo]::InvariantCulture)) GiB"
        VolumeFreeBytes = $volumeFreeBytes
        VolumeFreeFormatted = "$([Math]::Round($volumeFreeBytes / 1GB, 2)) GiB"
    }
}

function Test-VirtualDriveWriteSupported([string]$DriveLetter = '') {
    $status = Get-VirtualDriveStatus -DriveLetter $DriveLetter
    if (-not $status.IsMounted) { return $false }
    if ($status.IsReadOnly) { return $false }
    return $true
}

function Get-MountLogContent([string]$MountKey, [int]$Tail = 50) {
    $logDir = Join-Path $env:LOCALAPPDATA 'NSCloudDrive\logs'
    $logPath = Join-Path $logDir "rclone-$MountKey.log"
    if (Test-Path -LiteralPath $logPath) {
        try {
            return (Get-Content -LiteralPath $logPath -Tail $Tail -ErrorAction SilentlyContinue)
        } catch { }
    }
    return @()
}

function Get-VirtualDriveVfsStats {
    [CmdletBinding()]
    param(
        [string]$DriveLetter = '',
        [string]$AccountId = '',
        [string]$ProviderId = ''
    )

    $letter = if ($DriveLetter) {
        $DriveLetter.ToUpperInvariant().TrimEnd(':').TrimEnd('\')
    } else {
        $st = Get-VirtualDriveStatus -AccountId $AccountId -ProviderId $ProviderId
        if ($st -and $st.DriveLetter) { $st.DriveLetter } else { '' }
    }

    $rcCtx = Resolve-VirtualDriveRcContext -DriveLetter $letter -AccountId $AccountId -ProviderId $ProviderId
    $rcPort = [int]$rcCtx['RcPort']
    $rcUser = [string]$rcCtx['RcUser']
    $rcPass = [string]$rcCtx['RcPass']
    $fsParam = [string]$rcCtx['Fs']
    $isSharedDaemon = [bool]$rcCtx['SharedDaemon']

    if ((-not $letter -and -not $fsParam) -or [bool]$rcCtx['OwnershipUnknown'] -or $rcPort -le 0) {
        return [ordered]@{
            IsActive = $false
            DriveLetter = $letter
            RcPort = $rcPort
            UploadsInProgress = 0
            UploadsQueued = 0
            BytesTransferred = 0L
            TotalBytes = 0L
            TransferSpeed = 0.0
            SmoothedSpeed = 0.0
            OverallEta = $null
            SmoothedEta = $null
            Errors = 0
            LastError = $null
            Transferring = @()
            QueuedItems = @()
            AllTransfers = @()
            CacheBytesUsed = 0L
            DiskCachePath = ''
            DiskCacheMetaPath = ''
            State = 'Remote state unknown'
        }
    }

    $fsBody = if (-not [string]::IsNullOrWhiteSpace($fsParam)) { @{ fs = $fsParam } } else { @{} }
    $remoteToken = if (-not [string]::IsNullOrWhiteSpace($fsParam)) { ($fsParam -split ':', 2)[0] } else { '' }

    try {
        $vfsResp = Invoke-VirtualDriveRcRequest -Port $rcPort -Method 'vfs/stats' -Body $fsBody -User $rcUser -Pass $rcPass -TimeoutSec 2
        $coreResp = Invoke-VirtualDriveRcRequest -Port $rcPort -Method 'core/stats' -Body @{} -User $rcUser -Pass $rcPass -TimeoutSec 2

        $uploadsInProg = 0
        $uploadsQueued = 0
        $cacheBytes = 0L
        $diskCachePath = ''
        $diskCacheMetaPath = ''
        if ($vfsResp -and $vfsResp.PSObject.Properties['diskCache'] -and $vfsResp.diskCache) {
            $dc = $vfsResp.diskCache
            if ($dc.PSObject.Properties['uploadsInProgress']) { $uploadsInProg = [int]$dc.uploadsInProgress }
            if ($dc.PSObject.Properties['uploadsQueued']) { $uploadsQueued = [int]$dc.uploadsQueued }
            if ($dc.PSObject.Properties['bytesUsed']) { $cacheBytes = [int64]$dc.bytesUsed }
            if ($dc.PSObject.Properties['path'] -and $dc.path) { $diskCachePath = [string]$dc.path }
            if ($dc.PSObject.Properties['pathMeta'] -and $dc.pathMeta) { $diskCacheMetaPath = [string]$dc.pathMeta }
        }

        $bTrans = 0L
        $speed = 0.0
        $errCount = 0
        $lastErr = $null
        $transferring = @()

        $totalBytes = 0L
        $overallEta = $null
        $hasOtherRemoteTransfers = $false
        $matchedSpeedSum = 0.0
        $matchedBytesSum = 0L
        $matchedTotalSum = 0L

        if ($coreResp) {
            if ($coreResp.PSObject.Properties['bytes']) { $bTrans = [int64]$coreResp.bytes }
            if ($coreResp.PSObject.Properties['totalBytes']) { $totalBytes = [int64]$coreResp.totalBytes }
            if ($coreResp.PSObject.Properties['speed']) { $speed = [double]$coreResp.speed }
            if ($coreResp.PSObject.Properties['errors']) { $errCount = [int]$coreResp.errors }
            if ($coreResp.PSObject.Properties['eta'] -and $null -ne $coreResp.eta) { $overallEta = [int]$coreResp.eta }
            if ($coreResp.PSObject.Properties['lastError'] -and $coreResp.lastError) { $lastErr = [string]$coreResp.lastError }
            if ($coreResp.PSObject.Properties['transferring'] -and $coreResp.transferring) {
                foreach ($t in $coreResp.transferring) {
                    $srcFs = if ($t.PSObject.Properties['srcFs']) { [string]$t.srcFs } else { '' }
                    $dstFs = if ($t.PSObject.Properties['dstFs']) { [string]$t.dstFs } else { '' }

                    if ($isSharedDaemon -and $remoteToken -and ($srcFs -or $dstFs)) {
                        $remotePrefix = "${remoteToken}:"
                        $matchesThisRemote = $srcFs.StartsWith($remotePrefix, [System.StringComparison]::OrdinalIgnoreCase) -or
                                             $dstFs.StartsWith($remotePrefix, [System.StringComparison]::OrdinalIgnoreCase)
                        if (-not $matchesThisRemote) {
                            $hasOtherRemoteTransfers = $true
                            continue
                        }
                    }

                    $rawName = if ($t.PSObject.Properties['name']) { [string]$t.name } else { '' }
                    $baseName = if ($rawName) { [System.IO.Path]::GetFileName($rawName) } else { '' }
                    $itemSize = if ($t.PSObject.Properties['size']) { [int64]$t.size } else { 0L }
                    $itemBytes = if ($t.PSObject.Properties['bytes']) { [int64]$t.bytes } else { 0L }
                    $itemPct = if ($t.PSObject.Properties['percentage']) { [double]$t.percentage } else { 0.0 }
                    $itemSpd = if ($t.PSObject.Properties['speed']) { [double]$t.speed } else { 0.0 }
                    $itemKey = "$letter`:$rawName"

                    $matchedSpeedSum += $itemSpd
                    $matchedBytesSum += $itemBytes
                    $matchedTotalSum += $itemSize

                    $prevItemSpd = if ($script:VfsItemSmoothedSpeeds.ContainsKey($itemKey)) { [double]$script:VfsItemSmoothedSpeeds[$itemKey] } else { 0.0 }
                    $smoothedItemSpd = if ($prevItemSpd -gt 0 -and $itemSpd -gt 0) {
                        (0.25 * $itemSpd) + (0.75 * $prevItemSpd)
                    } elseif ($itemSpd -gt 0) {
                        $itemSpd
                    } else {
                        0.0
                    }
                    $script:VfsItemSmoothedSpeeds[$itemKey] = $smoothedItemSpd

                    $itemRemaining = [Math]::Max(0L, $itemSize - $itemBytes)
                    $itemEta = if ($itemRemaining -eq 0L) {
                        0
                    } elseif ($smoothedItemSpd -ge 256.0) {
                        [Math]::Min(2592000, [int][Math]::Round($itemRemaining / $smoothedItemSpd))
                    } elseif ($t.PSObject.Properties['eta'] -and $null -ne $t.eta) {
                        [int]$t.eta
                    } else {
                        $null
                    }

                    # Direction is a property of this specific rclone transfer, never of
                    # the mount-wide upload counters. Read-through cache hydration is a
                    # cloud-to-local read; it is not an upload and it is not a user
                    # download either, so it gets its own label.
                    $srcIsCloudFs = $srcFs -match '(?i)(?:gdrive|terabox|vps|proton|mega|s3)'
                    $dstIsCloudFs = $dstFs -match '(?i)(?:gdrive|terabox|vps|proton|mega|s3)'
                    $srcIsLocalFs = $srcFs -and -not $srcIsCloudFs
                    $dstIsLocalFs = $dstFs -and -not $dstIsCloudFs

                    $direction = 'Unknown'
                    $isUpload = $false
                    $isHydration = $false
                    if ($dstIsCloudFs -and -not $srcIsCloudFs) {
                        $direction = 'Upload'
                        $isUpload = $true
                    } elseif ($srcIsCloudFs -and -not $dstIsCloudFs) {
                        $direction = 'VfsCacheHydration'
                        $isHydration = $true
                    } elseif ($srcIsCloudFs -and $dstIsCloudFs) {
                        $direction = 'CloudToCloud'
                    } elseif ($srcIsLocalFs -and $dstIsLocalFs) {
                        $direction = 'Local'
                    } elseif ($uploadsInProg -gt 0 -or $uploadsQueued -gt 0) {
                        $direction = 'Upload'
                        $isUpload = $true
                    } else {
                        $direction = 'VfsCacheHydration'
                        $isHydration = $true
                    }

                    $transferState = switch ($direction) {
                        'Upload' { 'Uploading to cloud' }
                        'VfsCacheHydration' { 'Hydrating VFS read cache' }
                        'CloudToCloud' { 'Cloud-to-cloud transfer' }
                        'Local' { 'Local file activity' }
                        default { 'VFS activity (direction unknown)' }
                    }

                    $transferring += [ordered]@{
                        TransferId = "$letter`:$baseName"
                        Name = $baseName
                        RelativePath = $rawName
                        Size = $itemSize
                        Bytes = $itemBytes
                        Percentage = $itemPct
                        Speed = $itemSpd
                        SmoothedSpeed = $smoothedItemSpd
                        Eta = $itemEta
                        State = $transferState
                        Drive = $letter
                        SrcFs = $srcFs
                        DstFs = $dstFs
                        IsUpload = $isUpload
                        IsHydration = $isHydration
                        Direction = $direction
                        # No per-file cancel or pause API exists in rclone. Hydration and
                        # unknown activity must never expose controls that only throttle
                        # or stall the whole mount.
                        CanCancel = $false
                        CanPause = $false
                    }
                }
            }
        }

        if ($isSharedDaemon -and $hasOtherRemoteTransfers) {
            $speed = $matchedSpeedSum
            $bTrans = $matchedBytesSum
            $totalBytes = $matchedTotalSum
        }

        # Query vfs/queue only when vfs/stats confirms queued/active uploads exist.
        # Avoids an extra loopback RPC per poll and reduces racing unmount calls.
        $queuedItems = @()
        if ($vfsResp -and ($uploadsQueued -gt 0 -or $uploadsInProg -gt 0)) {
            try {
                $qResp = Invoke-VirtualDriveRcRequest -Port $rcPort -Method 'vfs/queue' -Body $fsBody -User $rcUser -Pass $rcPass -TimeoutSec 2
                if ($qResp -and $qResp.PSObject.Properties['queue'] -and $qResp.queue) {
                    foreach ($qi in $qResp.queue) {
                        $qName = if ($qi.PSObject.Properties['name']) { [string]$qi.name } else { '' }
                        $qSize = if ($qi.PSObject.Properties['size']) { [int64]$qi.size } else { 0L }
                        $qId = if ($qi.PSObject.Properties['id']) { [int]$qi.id } else { 0 }
                        $qExpiry = if ($qi.PSObject.Properties['expiry']) { [string]$qi.expiry } else { '' }
                        $shortName = if ($qName) { [System.IO.Path]::GetFileName($qName) } else { '' }
                        $queuedItems += [ordered]@{
                            TransferId = "$letter`:$shortName"
                            QueueId = $qId
                            Name = $shortName
                            RelativePath = $qName
                            Size = $qSize
                            Bytes = 0L
                            Percentage = 0.0
                            Speed = 0.0
                            SmoothedSpeed = 0.0
                            Eta = $null
                            State = 'Queued for cloud upload'
                            Drive = $letter
                            Expiry = $qExpiry
                            IsUpload = $true
                            Direction = 'Upload'
                        }
                    }
                }
            } catch { }
        }

        # Smooth speed using Exponential Moving Average (alpha = 0.25)
        $prevSpeed = if ($script:VfsSmoothedSpeeds.ContainsKey($letter)) { [double]$script:VfsSmoothedSpeeds[$letter] } else { 0.0 }
        $smoothedSpeed = if ($prevSpeed -gt 0 -and $speed -gt 0) {
            (0.25 * $speed) + (0.75 * $prevSpeed)
        } elseif ($speed -gt 0) {
            $speed
        } else {
            0.0
        }
        $script:VfsSmoothedSpeeds[$letter] = $smoothedSpeed

        # Jitter-free bounded ETA
        $remainingBytes = [Math]::Max(0L, $totalBytes - $bTrans)
        $smoothedEta = if ($remainingBytes -eq 0L) {
            0
        } elseif ($smoothedSpeed -ge 256.0) {
            [Math]::Min(2592000, [int][Math]::Round($remainingBytes / $smoothedSpeed))
        } else {
            $overallEta
        }

        $state = if ($errCount -gt 0 -and $uploadsInProg -eq 0 -and $uploadsQueued -eq 0) {
            'Failed'
        } elseif ($uploadsInProg -gt 0) {
            'Uploading to provider'
        } elseif ($uploadsQueued -gt 0) {
            'Locally cached or queued'
        } else {
            'Remotely confirmed'
        }

        return [ordered]@{
            IsActive = $true
            DriveLetter = $letter
            RcPort = $rcPort
            UploadsInProgress = $uploadsInProg
            UploadsQueued = $uploadsQueued
            BytesTransferred = $bTrans
            TotalBytes = $totalBytes
            TransferSpeed = $speed
            SmoothedSpeed = $smoothedSpeed
            OverallEta = $overallEta
            SmoothedEta = $smoothedEta
            Errors = $errCount
            LastError = $lastErr
            Transferring = $transferring
            QueuedItems = $queuedItems
            AllTransfers = (@($transferring) + @($queuedItems))
            CacheBytesUsed = $cacheBytes
            DiskCachePath = $diskCachePath
            DiskCacheMetaPath = $diskCacheMetaPath
            State = $state
        }
    } catch {
        return [ordered]@{
            IsActive = $false
            DriveLetter = $letter
            RcPort = $rcPort
            UploadsInProgress = 0
            UploadsQueued = 0
            BytesTransferred = 0L
            TotalBytes = 0L
            TransferSpeed = 0.0
            SmoothedSpeed = 0.0
            OverallEta = $null
            SmoothedEta = $null
            Errors = 0
            LastError = $null
            Transferring = @()
            QueuedItems = @()
            AllTransfers = @()
            CacheBytesUsed = 0L
            DiskCachePath = ''
            DiskCacheMetaPath = ''
            State = 'Remote state unknown'
        }
    }
}

function Set-VirtualDriveBandwidthLimit {
    [CmdletBinding()]
    param(
        [string]$DriveLetter = '',
        [string]$Rate = 'off'
    )

    $rcCtx = Resolve-VirtualDriveRcContext -DriveLetter $DriveLetter
    $rcPort = [int]$rcCtx['RcPort']
    if ($rcPort -le 0) { return $false }

    $effectiveRate = if ([string]::IsNullOrWhiteSpace($Rate) -or $Rate -eq 'off') {
        'off'
    } elseif ($Rate.Contains(':')) {
        $Rate
    } else {
        # Never throttle file reads/downloads (Rx) or local WebDAV traffic when limiting upload rate (Tx)
        "${Rate}:off"
    }

    try {
        $null = Invoke-VirtualDriveRcRequest -Port $rcPort -Method 'core/bwlimit' -Body @{ rate = $effectiveRate } -User ([string]$rcCtx['RcUser']) -Pass ([string]$rcCtx['RcPass']) -TimeoutSec 2
        return $true
    } catch {
        return $false
    }
}

function Get-VirtualDriveBandwidthLimit {
    [CmdletBinding()]
    param(
        [string]$DriveLetter = ''
    )

    $rcCtx = Resolve-VirtualDriveRcContext -DriveLetter $DriveLetter
    $rcPort = [int]$rcCtx['RcPort']
    if ($rcPort -le 0) { return $null }

    try {
        return (Invoke-VirtualDriveRcRequest -Port $rcPort -Method 'core/bwlimit' -Body @{} -User ([string]$rcCtx['RcUser']) -Pass ([string]$rcCtx['RcPass']) -TimeoutSec 1)
    } catch {
        return $null
    }
}

function Set-AllVirtualDrivesBandwidthLimit {
    [CmdletBinding()]
    param(
        [string]$Rate = 'off'
    )
    $results = @{}
    $appliedPorts = [System.Collections.Generic.HashSet[int]]::new()
    try {
        $accounts = @(Get-CloudAccounts)
        foreach ($acc in $accounts) {
            $letter = [string]$acc.DriveLetter
            if ($letter) {
                $rcCtx = Resolve-VirtualDriveRcContext -DriveLetter $letter -AccountId ([string]$acc.Id) -ProviderId ([string]$acc.ProviderId)
                $rcPort = [int]$rcCtx['RcPort']
                if ($rcPort -gt 0 -and $appliedPorts.Contains($rcPort)) {
                    $results[$letter] = $true
                    continue
                }
                $ok = Set-VirtualDriveBandwidthLimit -DriveLetter $letter -Rate $Rate
                if ($ok -and $rcPort -gt 0) { [void]$appliedPorts.Add($rcPort) }
                $results[$letter] = $ok
            }
        }
    } catch { }
    return $results
}

function Reset-VirtualDriveStats {
    [CmdletBinding()]
    param(
        [string]$DriveLetter = ''
    )

    $rcCtx = Resolve-VirtualDriveRcContext -DriveLetter $DriveLetter
    $rcPort = [int]$rcCtx['RcPort']
    if ($rcPort -le 0) { return $false }

    try {
        $null = Invoke-VirtualDriveRcRequest -Port $rcPort -Method 'core/stats-reset' -Body @{} -User ([string]$rcCtx['RcUser']) -Pass ([string]$rcCtx['RcPass']) -TimeoutSec 2
        return $true
    } catch {
        return $false
    }
}

function Get-VirtualDriveActiveErrors {
    [CmdletBinding()]
    param(
        [string]$DriveLetter = '',
        [string]$AccountId = '',
        [string]$ProviderId = ''
    )

    $stats = Get-VirtualDriveVfsStats -DriveLetter $DriveLetter -AccountId $AccountId -ProviderId $ProviderId
    $errors = [System.Collections.Generic.List[string]]::new()

    if ($stats.LastError) {
        $errors.Add($stats.LastError)
    }

    $mountKey = if ($AccountId) { $AccountId } elseif ($ProviderId) { $ProviderId } else { '' }
    $logDir = if (Get-Command 'Get-NSCloudDriveDataRoot' -ErrorAction SilentlyContinue) {
        Join-Path (Get-NSCloudDriveDataRoot) 'logs'
    } elseif ($env:LOCALAPPDATA) {
        Join-Path $env:LOCALAPPDATA 'NSCloudDrive\logs'
    } else { '' }
    if ($logDir) {
        $candidateLogs = [System.Collections.Generic.List[string]]::new()
        if ($mountKey) { [void]$candidateLogs.Add((Join-Path $logDir "rclone-$mountKey.log")) }
        [void]$candidateLogs.Add((Join-Path $logDir 'rclone-rcd.log'))
        foreach ($logPath in $candidateLogs) {
            if (Test-Path -LiteralPath $logPath) {
                try {
                    $lines = Get-Content -LiteralPath $logPath -Tail 25 -ErrorAction SilentlyContinue
                    foreach ($line in $lines) {
                        if ($line -match '(?i)ERROR\s*:\s*(.+)$') {
                            $errText = $matches[1].Trim()
                            if (-not $errors.Contains($errText)) {
                                $errors.Add($errText)
                            }
                        }
                    }
                } catch { }
            }
        }
    }

    return @($errors)
}

function Invoke-VirtualDriveCacheRefresh(
    [int]$RcPort,
    [string]$Dir = '',
    [switch]$Recursive = $false,
    [string]$Fs = '',
    [string]$RcUser = '',
    [string]$RcPass = ''
) {
    if ($RcPort -le 0) { return $false }
    try {
        $body = @{
            recursive = ([bool]$Recursive)
            _async = $true
        }
        if (-not [string]::IsNullOrEmpty($Dir)) { $body['dir'] = $Dir }
        if (-not [string]::IsNullOrEmpty($Fs)) { $body['fs'] = $Fs }
        $null = Invoke-VirtualDriveRcRequest -Port $RcPort -Method 'vfs/refresh' -Body $body -User $RcUser -Pass $RcPass -TimeoutSec 6
        return $true
    } catch {
        return $false
    }
}

function Stop-VirtualDriveTransfer {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$DriveLetter,
        [string]$FileName = ''
    )

    $letter = $DriveLetter.ToUpperInvariant().TrimEnd(':').TrimEnd('\')

    $status = Get-VirtualDriveStatus -DriveLetter $letter
    if (-not $status.IsMounted) {
        return [ordered]@{
            Success = $false
            State = 'Failed'
            DriveLetter = $letter
            Error = "Drive ${letter}: is not mounted."
        }
    }

    $rcCtx = Resolve-VirtualDriveRcContext -DriveLetter $letter
    $rcPort = [int]$rcCtx['RcPort']
    if ($rcPort -le 0) {
        return [ordered]@{
            Success = $false
            State = 'Failed'
            DriveLetter = $letter
            Error = 'No valid RC port available for virtual drive'
        }
    }

    $fsBody = if (-not [string]::IsNullOrWhiteSpace($rcCtx['Fs'])) { @{ fs = [string]$rcCtx['Fs'] } } else { @{} }

    try {
        # 1. Temporarily throttle bandwidth to freeze upload packet flow
        Set-VirtualDriveBandwidthLimit -DriveLetter $letter -Rate '1B' | Out-Null

        # 2. Check and suspend items in the VFS upload queue
        try {
            $qResp = Invoke-VirtualDriveRcRequest -Port $rcPort -Method 'vfs/queue' -Body $fsBody -User ([string]$rcCtx['RcUser']) -Pass ([string]$rcCtx['RcPass']) -TimeoutSec 2
            if ($qResp -and $qResp.PSObject.Properties['queue'] -and $qResp.queue) {
                foreach ($item in $qResp.queue) {
                    $itemName = if ($item.PSObject.Properties['name']) { [string]$item.name } else { '' }
                    if ([string]::IsNullOrEmpty($FileName) -or $itemName -like "*$FileName*") {
                        if ($item.PSObject.Properties['id']) {
                            # Set expiry 1000 days in future to freeze the item from being uploaded
                            $body = @{ id = [int]$item.id; expiry = 86400000.0 }
                            if ($fsBody.ContainsKey('fs')) { $body['fs'] = $fsBody['fs'] }
                            try { $null = Invoke-VirtualDriveRcRequest -Port $rcPort -Method 'vfs/queue-set-expiry' -Body $body -User ([string]$rcCtx['RcUser']) -Pass ([string]$rcCtx['RcPass']) -TimeoutSec 2 } catch { }
                        }
                    }
                }
            }
        } catch { }

        # 3. Reset VFS and core transfer statistics
        Reset-VirtualDriveStats -DriveLetter $letter | Out-Null

        # 4. Release bandwidth limit back to normal
        Set-VirtualDriveBandwidthLimit -DriveLetter $letter -Rate 'off' | Out-Null

        return [ordered]@{
            Success = $true
            State = 'Cancelled'
            DriveLetter = $letter
            CancelledAt = [DateTime]::UtcNow
        }
    } catch {
        # Restore bandwidth on error
        try { Set-VirtualDriveBandwidthLimit -DriveLetter $letter -Rate 'off' | Out-Null } catch { }
        return [ordered]@{
            Success = $false
            State = 'Failed'
            DriveLetter = $letter
            Error = $_.Exception.Message
        }
    }
}

function Test-VirtualDriveSharedDaemonHealth {
    [CmdletBinding()]
    param()

    $lastSess = Get-SharedRcdSessionState -IncludeStopped
    if (-not $lastSess) {
        return [ordered]@{
            HasConfiguredMounts = $false
            Healthy = $true
            ProcessAlive = $false
            RcResponsive = $false
            DaemonProcessId = 0
            RcPort = 0
            MissingMounts = @()
            ActiveMounts = @()
        }
    }

    $mountsDict = if ($lastSess.ContainsKey('Mounts') -and $lastSess['Mounts'] -is [System.Collections.IDictionary]) { $lastSess['Mounts'] } else { @{} }
    $expectedKeys = @($mountsDict.Keys)
    $pidVal = [int]$lastSess['Pid']
    $portVal = [int]$lastSess['Port']
    $userVal = [string]$lastSess['User']
    $passVal = [string]$lastSess['Pass']

    $procAlive = Test-SharedRcdProcessAlive -ProcessId $pidVal
    $rcOk = $false
    $liveMountPoints = @()
    $liveFsSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $liveMpSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)

    if ($procAlive -and $portVal -gt 0) {
        try {
            $null = Invoke-VirtualDriveRcRequest -Port $portVal -Method 'core/version' -Body @{} -User $userVal -Pass $passVal -TimeoutSec 2
            $rcOk = $true
            $liveMountPoints = @(Get-SharedRcdMountList -Session $lastSess)
            foreach ($mp in $liveMountPoints) {
                if ($mp.PSObject.Properties['Fs'] -and $mp.Fs) { [void]$liveFsSet.Add([string]$mp.Fs) }
                if ($mp.PSObject.Properties['MountPoint'] -and $mp.MountPoint) { [void]$liveMpSet.Add(([string]$mp.MountPoint).TrimEnd('\', '/')) }
            }
        } catch { }
    }

    $missing = [System.Collections.Generic.List[string]]::new()
    $active = [System.Collections.Generic.List[string]]::new()
    foreach ($mk in $expectedKeys) {
        $m = $mountsDict[$mk]
        $mFs = [string]$m['Fs']
        $mMp = ([string]$m['MountPoint']).TrimEnd('\', '/')
        if ($rcOk -and (($mFs -and $liveFsSet.Contains($mFs)) -or ($mMp -and $liveMpSet.Contains($mMp)))) {
            [void]$active.Add([string]$mk)
        } else {
            [void]$missing.Add([string]$mk)
        }
    }

    $isHealthy = ($expectedKeys.Count -eq 0) -or ($procAlive -and $rcOk -and $missing.Count -eq 0)
    return [ordered]@{
        HasConfiguredMounts = ($expectedKeys.Count -gt 0)
        Healthy = $isHealthy
        ProcessAlive = $procAlive
        RcResponsive = $rcOk
        DaemonProcessId = $pidVal
        RcPort = $portVal
        MissingMounts = @($missing.ToArray())
        ActiveMounts = @($active.ToArray())
    }
}

function Restore-VirtualDriveSharedDaemonMounts {
    [CmdletBinding()]
    param(
        [int]$TimeoutSeconds = 90
    )

    $lastSess = Get-SharedRcdSessionState -IncludeStopped
    $mountsDict = if ($lastSess -and $lastSess.ContainsKey('Mounts') -and $lastSess['Mounts'] -is [System.Collections.IDictionary]) { $lastSess['Mounts'] } else { @{} }

    if ($mountsDict.Count -eq 0 -and $script:SharedRcdMountSpecs.Count -eq 0) {
        return [ordered]@{
            Success = $true
            RecoveredCount = 0
            FailedCount = 0
            RestoredMounts = @()
            FailedMounts = @()
            DaemonProcessId = 0
            RcPort = 0
        }
    }

    $health = Test-VirtualDriveSharedDaemonHealth
    if ($health.Healthy) {
        return [ordered]@{
            Success = $true
            RecoveredCount = 0
            FailedCount = 0
            RestoredMounts = @()
            FailedMounts = @()
            DaemonProcessId = [int]$health.DaemonProcessId
            RcPort = [int]$health.RcPort
        }
    }

    # If the shared rcd PID exists but RC is dead, terminate the wedged process before restarting
    if ($health.ProcessAlive -and -not $health.RcResponsive -and $health.DaemonProcessId -gt 0) {
        try { Stop-Process -Id ([int]$health.DaemonProcessId) -Force -ErrorAction SilentlyContinue } catch { }
        Clear-SharedRcdSessionState
    } elseif (-not $health.ProcessAlive) {
        Clear-SharedRcdSessionState
    }

    $keysToRestore = if ($health.MissingMounts.Count -gt 0) { @($health.MissingMounts) } else { @($mountsDict.Keys) }
    $restored = [System.Collections.Generic.List[string]]::new()
    $failed = [System.Collections.Generic.List[object]]::new()
    $lastDaemonPid = 0
    $lastRcPort = 0

    foreach ($mk in $keysToRestore) {
        $spec = if ($script:SharedRcdMountSpecs.ContainsKey($mk)) { $script:SharedRcdMountSpecs[$mk] } elseif ($mountsDict.ContainsKey($mk)) { $mountsDict[$mk] } else { $null }
        if (-not $spec) { continue }

        $remName = if ($spec['RemoteName']) { [string]$spec['RemoteName'] } else { $mk }
        $provId = [string]$spec['ProviderId']
        $accId = [string]$spec['AccountId']
        $dl = [string]$spec['DriveLetter']
        $vol = [string]$spec['VolumeLabel']
        $cacheDir = if ($spec['CacheDirectory']) { [string]$spec['CacheDirectory'] } else { $script:DefaultCacheDirectory }
        $ro = [bool]$spec['ReadOnly']
        $maxGb = if ($spec['CacheMaxGigabytes']) { [int]$spec['CacheMaxGigabytes'] } else { 20 }
        $bw = [string]$spec['InitialBwLimit']
        $envVars = if ($spec.ContainsKey('EnvironmentVariables') -and $spec['EnvironmentVariables'] -is [System.Collections.IDictionary]) {
            $spec['EnvironmentVariables'].Clone()
        } else { @{} }

        if ($envVars.Count -eq 0) {
            if ($provId -eq 'gdrive' -and (Get-Command 'Get-GoogleDriveRcloneEnvironment' -ErrorAction SilentlyContinue)) {
                try {
                    $envVars = if ($accId) { Get-GoogleDriveRcloneEnvironment -AccountId $accId -RemoteName $remName } else { Get-GoogleDriveRcloneEnvironment -RemoteName $remName }
                } catch { }
            }
        }

        try {
            $res = Start-VirtualDriveMount -RemoteName $remName -ProviderId $provId -AccountId $accId -DriveLetter $dl -VolumeLabel $vol `
                -CacheDirectory $cacheDir -EnvironmentVariables $envVars -ReadOnly:$ro -CacheMaxGigabytes $maxGb `
                -TimeoutSeconds $TimeoutSeconds -InitialBwLimit $bw
            [void]$restored.Add([string]$mk)
            $lastDaemonPid = [int]$res.ProcessId
            $lastRcPort = [int]$res.RcPort
        } catch {
            [void]$failed.Add([ordered]@{ MountKey = $mk; Error = [string]$_.Exception.Message })
        }
    }

    if ($lastDaemonPid -le 0) {
        $currSess = Get-SharedRcdSessionState
        if ($currSess) {
            $lastDaemonPid = [int]$currSess['Pid']
            $lastRcPort = [int]$currSess['Port']
        }
    }

    return [ordered]@{
        Success = ($failed.Count -eq 0)
        RecoveredCount = $restored.Count
        FailedCount = $failed.Count
        RestoredMounts = @($restored.ToArray())
        FailedMounts = @($failed.ToArray())
        DaemonProcessId = $lastDaemonPid
        RcPort = $lastRcPort
    }
}

function ConvertFrom-ExtendedLengthPath {
    [CmdletBinding()]
    param([AllowNull()][string]$Path)

    if ([string]::IsNullOrWhiteSpace($Path)) { return '' }
    $value = $Path.Trim()
    # rclone reports its cache roots as Win32 extended-length paths (\\?\D:\...).
    # .NET Framework path APIs throw "Illegal characters in path" for that prefix.
    if ($value.StartsWith('\\?\UNC\', [System.StringComparison]::OrdinalIgnoreCase)) {
        $value = '\\' + $value.Substring(8)
    } elseif ($value.StartsWith('\\?\', [System.StringComparison]::Ordinal)) {
        $value = $value.Substring(4)
    } elseif ($value.StartsWith('//?/UNC/', [System.StringComparison]::OrdinalIgnoreCase)) {
        $value = '//' + $value.Substring(8)
    } elseif ($value.StartsWith('//?/', [System.StringComparison]::Ordinal)) {
        $value = $value.Substring(4)
    }
    return $value
}

function ConvertTo-NormalizedFullPath {
    [CmdletBinding()]
    param([AllowNull()][string]$Path)

    $clean = ConvertFrom-ExtendedLengthPath -Path $Path
    if ([string]::IsNullOrWhiteSpace($clean)) { return '' }
    try {
        return ([System.IO.Path]::GetFullPath($clean)).TrimEnd('\', '/')
    } catch {
        # A single malformed path must never abort cache reconciliation; fall back
        # to the already-normalized value so containment checks stay conservative.
        return $clean.TrimEnd('\', '/')
    }
}

function Sync-VirtualDriveOrphanedVfsCache {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $false)]
        [string]$CacheDirectory = $script:DefaultCacheDirectory,
        [Parameter(Mandatory = $false)]
        [string]$AccountId = '',
        [Parameter(Mandatory = $false)]
        [string]$DriveLetter = '',
        [Parameter(Mandatory = $false)]
        [string]$TargetVfsName = '',
        [Parameter(Mandatory = $false)]
        [string]$TargetVfsPath = '',
        [Parameter(Mandatory = $false)]
        [string]$TargetVfsMetaPath = '',
        [Parameter(Mandatory = $false)]
        [string]$RemoteName = '',
        # rclone builds its VFS upload queue once at mount startup, so copying a file
        # into the live cache root afterwards is never uploaded by the running process.
        # The durable transfer queue adopts orphan-root staged files instead; keep this
        # off unless a caller explicitly needs a byte-for-byte copy into the live root.
        [Parameter(Mandatory = $false)]
        [switch]$CopyIntoActiveCache
    )

    $isCaseSensitiveFileSystem = ([Environment]::OSVersion.Platform -eq [System.PlatformID]::Unix)
    $pathComparison = if ($isCaseSensitiveFileSystem) { [System.StringComparison]::Ordinal } else { [System.StringComparison]::OrdinalIgnoreCase }
    $pathComparer = if ($isCaseSensitiveFileSystem) { [System.StringComparer]::Ordinal } else { [System.StringComparer]::OrdinalIgnoreCase }

    $results = [System.Collections.Generic.List[PSObject]]::new()
    if ([string]::IsNullOrWhiteSpace($CacheDirectory)) {
        $CacheDirectory = $script:DefaultCacheDirectory
    }
    if (-not (Test-Path -LiteralPath $CacheDirectory -PathType Container)) {
        return @($results.ToArray())
    }

    $sharedVfsRoot = Join-Path $CacheDirectory 'vfs'
    $sharedMetaRoot = Join-Path $CacheDirectory 'vfsMeta'
    $hasSharedVfs = Test-Path -LiteralPath $sharedVfsRoot -PathType Container

    # Discover candidate accounts across both legacy (<Cache>\<account>\vfs) and shared rcd (<Cache>\vfs\<remote>) layouts
    $accountEntries = [System.Collections.Generic.Dictionary[string, object]]::new($pathComparer)

    if (-not [string]::IsNullOrEmpty($AccountId)) {
        $specificDir = Join-Path $CacheDirectory $AccountId
        $legacyDir = if (Test-Path -LiteralPath (Join-Path $specificDir 'vfs') -PathType Container) { $specificDir } else { '' }
        $accountEntries[$AccountId] = [pscustomobject]@{
            Id = $AccountId
            LegacyPath = $legacyDir
            TempRoot = if ($legacyDir) { $legacyDir } else { $CacheDirectory }
            RemoteKeys = @(([string]$AccountId), ([string]$RemoteName) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique)
        }
    } else {
        try {
            $subDirs = @(Get-ChildItem -LiteralPath $CacheDirectory -Directory -Force -ErrorAction SilentlyContinue)
            foreach ($sd in $subDirs) {
                if ($sd.Name -in @('vfs', 'vfsMeta')) { continue }
                if (Test-Path -LiteralPath (Join-Path $sd.FullName 'vfs') -PathType Container) {
                    $accountEntries[$sd.Name] = [pscustomobject]@{
                        Id = $sd.Name
                        LegacyPath = $sd.FullName
                        TempRoot = $sd.FullName
                        RemoteKeys = @($sd.Name)
                    }
                }
            }
        } catch { }

        if ($hasSharedVfs) {
            try {
                foreach ($rvDir in @(Get-ChildItem -LiteralPath $sharedVfsRoot -Directory -Force -ErrorAction SilentlyContinue)) {
                    $baseRemote = $rvDir.Name -replace '\{[^\}]*\}$', ''
                    if ([string]::IsNullOrWhiteSpace($baseRemote)) { continue }
                    if (-not $accountEntries.ContainsKey($baseRemote)) {
                        $accountEntries[$baseRemote] = [pscustomobject]@{
                            Id = $baseRemote
                            LegacyPath = ''
                            TempRoot = $CacheDirectory
                            RemoteKeys = @($baseRemote)
                        }
                    }
                }
            } catch { }
        }
    }

    foreach ($acc in $accountEntries.Values) {
        $accId = [string]$acc.Id
        $accTempRoot = [string]$acc.TempRoot
        $legacyAccPath = [string]$acc.LegacyPath
        $vfsBase = if ($legacyAccPath) { Join-Path $legacyAccPath 'vfs' } else { '' }
        $metaBase = if ($legacyAccPath) { Join-Path $legacyAccPath 'vfsMeta' } else { '' }

        $candidateRemoteKeys = [System.Collections.Generic.HashSet[string]]::new($pathComparer)
        foreach ($rk in @($acc.RemoteKeys)) {
            if (-not [string]::IsNullOrWhiteSpace([string]$rk)) { [void]$candidateRemoteKeys.Add([string]$rk) }
        }
        if ($accId -match '^(gdrive|terabox|vps|proton|mega|s3)_(.+)$') {
            [void]$candidateRemoteKeys.Add($accId)
        } elseif (-not [string]::IsNullOrWhiteSpace($RemoteName)) {
            [void]$candidateRemoteKeys.Add((Resolve-VirtualDriveRemoteName -RemoteName $RemoteName -AccountId $accId))
        }

        # Step 1: Discover the active VFS cache path
        $activeVfs = ''
        $activeMeta = ''

        if (-not [string]::IsNullOrWhiteSpace($TargetVfsPath)) {
            $candidateVfsPath = ConvertTo-NormalizedFullPath -Path $TargetVfsPath
            $candidateMetaPath = if ($TargetVfsMetaPath) { ConvertTo-NormalizedFullPath -Path $TargetVfsMetaPath } else { '' }
            $inLegacy = $false
            if ($vfsBase -and $metaBase) {
                $vfsRootPrefix = (ConvertTo-NormalizedFullPath -Path $vfsBase) + [System.IO.Path]::DirectorySeparatorChar
                $metaRootPrefix = (ConvertTo-NormalizedFullPath -Path $metaBase) + [System.IO.Path]::DirectorySeparatorChar
                $inLegacy = $candidateVfsPath.StartsWith($vfsRootPrefix, $pathComparison) -and $candidateMetaPath.StartsWith($metaRootPrefix, $pathComparison)
            }
            $inShared = $false
            $sharedVfsPrefix = (ConvertTo-NormalizedFullPath -Path $sharedVfsRoot) + [System.IO.Path]::DirectorySeparatorChar
            $sharedMetaPrefix = (ConvertTo-NormalizedFullPath -Path $sharedMetaRoot) + [System.IO.Path]::DirectorySeparatorChar
            if ($candidateVfsPath.StartsWith($sharedVfsPrefix, $pathComparison) -and $candidateMetaPath.StartsWith($sharedMetaPrefix, $pathComparison)) {
                $relShared = $candidateVfsPath.Substring($sharedVfsPrefix.Length)
                $sharedLeaf = @($relShared -split '[\\/]' | Where-Object { $_ -ne '' })[0]
                $sharedRemoteBase = if ($sharedLeaf) { $sharedLeaf -replace '\{[^\}]*\}$', '' } else { '' }
                if ($sharedRemoteBase -and ($candidateRemoteKeys.Contains($sharedRemoteBase) -or $sharedRemoteBase -eq $accId)) {
                    $inShared = $true
                    [void]$candidateRemoteKeys.Add($sharedRemoteBase)
                }
            }
            if (-not $inLegacy -and -not $inShared) {
                throw 'The runtime-reported VFS paths are outside the selected account cache roots; refusing to copy staged data.'
            }
            $activeVfs = $candidateVfsPath
            $activeMeta = $candidateMetaPath
        } elseif (-not [string]::IsNullOrWhiteSpace($TargetVfsName)) {
            $targetBase = if ($vfsBase) { $vfsBase } else { $sharedVfsRoot }
            $targetMetaBase = if ($metaBase) { $metaBase } else { $sharedMetaRoot }
            $activeVfs = (Join-Path $targetBase $TargetVfsName).TrimEnd('\', '/')
            $activeMeta = (Join-Path $targetMetaBase $TargetVfsName).TrimEnd('\', '/')
        }

        # Attempt A: Query Get-VirtualDriveVfsStats using DriveLetter or AccountId
        if ([string]::IsNullOrEmpty($activeVfs)) {
            $candidateLetter = if (-not [string]::IsNullOrEmpty($DriveLetter)) {
                $DriveLetter
            } elseif ((Get-Variable -Name 'ProviderDriveMapping' -Scope Script -ErrorAction SilentlyContinue) -and $script:ProviderDriveMapping.ContainsKey($accId)) {
                [string]$script:ProviderDriveMapping[$accId]
            } else {
                ''
            }

            if (-not [string]::IsNullOrEmpty($candidateLetter)) {
                try {
                    $vfsStats = Get-VirtualDriveVfsStats -DriveLetter $candidateLetter -AccountId $accId
                    if ($vfsStats -and $vfsStats.PSObject.Properties['IsActive'] -and $vfsStats.IsActive -eq $true) {
                        if ($vfsStats.PSObject.Properties['DiskCachePath'] -and $vfsStats.DiskCachePath) {
                            $rawPath = ConvertFrom-ExtendedLengthPath -Path ([string]$vfsStats.DiskCachePath)
                            if (($vfsBase -and $rawPath.StartsWith($vfsBase, $pathComparison)) -or $rawPath.StartsWith($sharedVfsRoot, $pathComparison)) {
                                $activeVfs = $rawPath.TrimEnd('\', '/')
                            }
                        }
                        if ($vfsStats.PSObject.Properties['DiskCacheMetaPath'] -and $vfsStats.DiskCacheMetaPath) {
                            $rawMeta = ConvertFrom-ExtendedLengthPath -Path ([string]$vfsStats.DiskCacheMetaPath)
                            if (($metaBase -and $rawMeta.StartsWith($metaBase, $pathComparison)) -or $rawMeta.StartsWith($sharedMetaRoot, $pathComparison)) {
                                $activeMeta = $rawMeta.TrimEnd('\', '/')
                            }
                        }
                    }
                } catch { }
            }
        }

        # Attempt B: Fallback to the newest {hash} or matching remote directory across shared and legacy roots
        if ([string]::IsNullOrEmpty($activeVfs)) {
            $candidateDirs = [System.Collections.Generic.List[System.IO.DirectoryInfo]]::new()
            if ($hasSharedVfs) {
                foreach ($d in @(Get-ChildItem -LiteralPath $sharedVfsRoot -Directory -Force -ErrorAction SilentlyContinue)) {
                    $dBase = $d.Name -replace '\{[^\}]*\}$', ''
                    if ($candidateRemoteKeys.Contains($dBase)) { $candidateDirs.Add($d) }
                }
            }
            if ($vfsBase -and (Test-Path -LiteralPath $vfsBase -PathType Container)) {
                foreach ($d in @(Get-ChildItem -LiteralPath $vfsBase -Directory -Force -ErrorAction SilentlyContinue)) {
                    $candidateDirs.Add($d)
                }
            }

            $hashDirs = @($candidateDirs | Where-Object { $_.Name -match '\{[^\}]+\}$' } | Sort-Object -Property LastWriteTimeUtc -Descending)
            if ($hashDirs.Count -gt 0) {
                $activeVfs = $hashDirs[0].FullName.TrimEnd('\', '/')
            } elseif ($candidateDirs.Count -gt 0) {
                $sortedCands = @($candidateDirs | Sort-Object -Property LastWriteTimeUtc -Descending)
                $activeVfs = $sortedCands[0].FullName.TrimEnd('\', '/')
            }
        }

        if ([string]::IsNullOrEmpty($activeVfs)) {
            continue
        }

        if ([string]::IsNullOrEmpty($activeMeta)) {
            $activeLeaf = Split-Path -Path $activeVfs -Leaf
            $activeParent = Split-Path -Path $activeVfs -Parent
            $activeParentParent = Split-Path -Path $activeParent -Parent
            $activeMeta = Join-Path (Join-Path $activeParentParent 'vfsMeta') $activeLeaf
        }

        # Step 2: Enumerate all other orphaned / historical directories for this account across both layouts
        $orphanPairs = [System.Collections.Generic.List[object]]::new()
        $normActiveVfs = ConvertTo-NormalizedFullPath -Path $activeVfs

        if ($vfsBase -and (Test-Path -LiteralPath $vfsBase -PathType Container)) {
            foreach ($d in @(Get-ChildItem -LiteralPath $vfsBase -Directory -Force -ErrorAction SilentlyContinue)) {
                $normDir = ConvertTo-NormalizedFullPath -Path $d.FullName
                if (-not $normDir.Equals($normActiveVfs, $pathComparison)) {
                    $orphanPairs.Add([pscustomobject]@{ Dir = $d; MetaDir = (Join-Path $metaBase $d.Name) })
                }
            }
        }
        if ($hasSharedVfs) {
            foreach ($d in @(Get-ChildItem -LiteralPath $sharedVfsRoot -Directory -Force -ErrorAction SilentlyContinue)) {
                $dBase = $d.Name -replace '\{[^\}]*\}$', ''
                if (-not $candidateRemoteKeys.Contains($dBase)) { continue }
                $normDir = ConvertTo-NormalizedFullPath -Path $d.FullName
                if (-not $normDir.Equals($normActiveVfs, $pathComparison)) {
                    $orphanPairs.Add([pscustomobject]@{ Dir = $d; MetaDir = (Join-Path $sharedMetaRoot $d.Name) })
                }
            }
        }

        if ($orphanPairs.Count -eq 0) {
            $results.Add([pscustomobject]@{
                AccountId             = $accId
                ActiveVfsPath         = $activeVfs
                MigratedFiles         = 0
                MigratedBytes         = 0L
                PreservedFiles        = 0
                DuplicateFilesRemoved = 0
                CleanedDirectories    = 0
            })
            continue
        }

        # Ensure active target directories exist
        if (-not (Test-Path -LiteralPath $activeVfs -PathType Container)) {
            New-Item -ItemType Directory -Path $activeVfs -Force | Out-Null
        }
        if (-not (Test-Path -LiteralPath $activeMeta -PathType Container)) {
            New-Item -ItemType Directory -Path $activeMeta -Force | Out-Null
        }

        $migratedCount = 0
        $migratedBytes = 0L
        $duplicateCount = 0
        $preservedCount = 0
        $cleanedDirs = 0

        # Process orphan directories from oldest to newest so newest files win
        $sortedOrphans = @($orphanPairs | Sort-Object -Property { $_.Dir.LastWriteTimeUtc })

        # Pre-scan paths before copying. Any path with multiple historical copies or
        # an existing active copy is ambiguous and must stay outside the mounted root.
        $orphanPathCounts = [System.Collections.Generic.Dictionary[string, int]]::new($pathComparer)
        foreach ($scanPair in $sortedOrphans) {
            $scanOrphan = $scanPair.Dir
            $scanPrefix = $scanOrphan.FullName.TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar
            foreach ($scanFile in @(Get-ChildItem -LiteralPath $scanOrphan.FullName -Recurse -File -Force -ErrorAction SilentlyContinue)) {
                if ($scanFile.Name -like '*.tmp' -or $scanFile.Name -like '*.partial' -or $scanFile.Name -like '*.lock' -or
                    $scanFile.Name -like '*.rclone-tmp' -or $scanFile.Name -like '*~' -or $scanFile.Name -like '.write_test_*') { continue }
                $scanRelPath = if ($scanFile.FullName.StartsWith($scanPrefix, $pathComparison)) {
                    $scanFile.FullName.Substring($scanPrefix.Length)
                } else { $scanFile.Name }
                $scanRelPath = $scanRelPath.Replace('\', '/')
                if ($orphanPathCounts.ContainsKey($scanRelPath)) { $orphanPathCounts[$scanRelPath]++ }
                else { $orphanPathCounts[$scanRelPath] = 1 }
            }
        }

        foreach ($orphanPair in $sortedOrphans) {
            $orphanDir = $orphanPair.Dir
            $orphanVfsDir = $orphanDir.FullName.TrimEnd('\', '/')
            $orphanMetaDir = [string]$orphanPair.MetaDir

            $orphanFiles = @(Get-ChildItem -LiteralPath $orphanVfsDir -Recurse -File -Force -ErrorAction SilentlyContinue)
            $orphanVfsPrefix = $orphanVfsDir.TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar

            foreach ($of in $orphanFiles) {
                # Skip temporary / lock / partial files
                if ($of.Name -like '*.tmp' -or
                    $of.Name -like '*.partial' -or
                    $of.Name -like '*.lock' -or
                    $of.Name -like '*.rclone-tmp' -or
                    $of.Name -like '*~' -or
                    $of.Name -like '.write_test_*') {
                    continue
                }

                $relPath = if ($of.FullName.StartsWith($orphanVfsPrefix, $pathComparison)) {
                    $of.FullName.Substring($orphanVfsPrefix.Length)
                } else {
                    $of.Name
                }
                $relPath = $relPath.Replace('\', '/')

                $targetVfsFile = Join-Path $activeVfs $relPath
                $targetMetaFile = Join-Path $activeMeta $relPath
                $sourceMetaFile = Join-Path $orphanMetaDir $relPath

                $targetExists = Test-Path -LiteralPath $targetVfsFile -PathType Leaf
                $hasMultipleOrphanCopies = ($orphanPathCounts.ContainsKey($relPath) -and $orphanPathCounts[$relPath] -gt 1)

                if ($targetExists -and -not (Test-Path -LiteralPath $targetMetaFile -PathType Leaf) -and
                    -not $hasMultipleOrphanCopies -and (Test-Path -LiteralPath $sourceMetaFile -PathType Leaf)) {
                    # Recover a previous interruption between atomic data placement and
                    # metadata placement only when the active bytes still match the source.
                    try {
                        $sourceHash = (Get-FileHash -LiteralPath $of.FullName -Algorithm SHA256 -ErrorAction Stop).Hash
                        $targetHash = (Get-FileHash -LiteralPath $targetVfsFile -Algorithm SHA256 -ErrorAction Stop).Hash
                        if ([int64](Get-Item -LiteralPath $of.FullName).Length -eq [int64](Get-Item -LiteralPath $targetVfsFile).Length -and $sourceHash -eq $targetHash) {
                            $metaTemp = Join-Path $accTempRoot ('.nscd-meta-' + [Guid]::NewGuid().ToString('N') + '.tmp')
                            Copy-Item -LiteralPath $sourceMetaFile -Destination $metaTemp -ErrorAction Stop
                            $sourceMetaHash = (Get-FileHash -LiteralPath $sourceMetaFile -Algorithm SHA256 -ErrorAction Stop).Hash
                            $tempMetaHash = (Get-FileHash -LiteralPath $metaTemp -Algorithm SHA256 -ErrorAction Stop).Hash
                            if ($sourceMetaHash -ne $tempMetaHash) { throw 'Metadata copy integrity check failed.' }
                            [System.IO.File]::Move($metaTemp, $targetMetaFile)
                        }
                    } catch {
                        if (Get-Command Write-NSCloudLog -ErrorAction SilentlyContinue) {
                            try { Write-NSCloudLog -Severity 'Warning' -AccountId $accId -Operation 'vfs-reconciliation' -Message "Unable to safely repair interrupted metadata copy for $relPath." } catch { }
                        }
                    }
                }

                if ($targetExists -or $hasMultipleOrphanCopies) {
                    # A same-path cache entry is not proof of identical content. Never
                    # select one version for automatic upload; retain every copy for review.
                    $duplicateCount++
                } elseif (-not $CopyIntoActiveCache) {
                    # Default path: rclone resolves its upload queue once at mount
                    # startup, so a file placed in the live cache root now would never
                    # be transmitted by this mount. Preserve the staged bytes untouched
                    # and let the durable transfer queue own the upload instead.
                    $preservedCount++
                } else {
                    # Copy into the active cache but retain the source until remote completion
                    # is confirmed. Startup recovery must never delete staged user data.
                    try {
                        if (Get-Command 'Test-FileInUse' -ErrorAction SilentlyContinue) {
                            if (Test-FileInUse -FilePath $of.FullName) {
                                $preservedCount++
                                continue
                            }
                        }
                        $targetDir = [System.IO.Path]::GetDirectoryName($targetVfsFile)
                        if ($targetDir -and -not (Test-Path -LiteralPath $targetDir -PathType Container)) {
                            New-Item -ItemType Directory -Path $targetDir -Force | Out-Null
                        }

                        $dataTemp = Join-Path $accTempRoot ('.nscd-data-' + [Guid]::NewGuid().ToString('N') + '.tmp')
                        Copy-Item -LiteralPath $of.FullName -Destination $dataTemp -ErrorAction Stop
                        if ([int64](Get-Item -LiteralPath $dataTemp).Length -ne [int64]$of.Length) {
                            throw 'Staged file copy size verification failed.'
                        }
                        $sourceHash = (Get-FileHash -LiteralPath $of.FullName -Algorithm SHA256 -ErrorAction Stop).Hash
                        $tempHash = (Get-FileHash -LiteralPath $dataTemp -Algorithm SHA256 -ErrorAction Stop).Hash
                        if ($sourceHash -ne $tempHash) { throw 'Staged file copy content verification failed.' }
                        [System.IO.File]::Move($dataTemp, $targetVfsFile)
                        $migratedCount++
                        $migratedBytes += [int64]$of.Length

                        # Copy metadata only when the target has none; never overwrite evidence.
                        if (Test-Path -LiteralPath $sourceMetaFile -PathType Leaf) {
                            $targetMetaDir = [System.IO.Path]::GetDirectoryName($targetMetaFile)
                            if ($targetMetaDir -and -not (Test-Path -LiteralPath $targetMetaDir -PathType Container)) {
                                New-Item -ItemType Directory -Path $targetMetaDir -Force | Out-Null
                            }
                            if (-not (Test-Path -LiteralPath $targetMetaFile -PathType Leaf)) {
                                $metaTemp = Join-Path $accTempRoot ('.nscd-meta-' + [Guid]::NewGuid().ToString('N') + '.tmp')
                                Copy-Item -LiteralPath $sourceMetaFile -Destination $metaTemp -ErrorAction Stop
                                $sourceMetaHash = (Get-FileHash -LiteralPath $sourceMetaFile -Algorithm SHA256 -ErrorAction Stop).Hash
                                $tempMetaHash = (Get-FileHash -LiteralPath $metaTemp -Algorithm SHA256 -ErrorAction Stop).Hash
                                if ($sourceMetaHash -ne $tempMetaHash) { throw 'Metadata copy integrity check failed.' }
                                [System.IO.File]::Move($metaTemp, $targetMetaFile)
                            }
                        }
                    } catch {
                        if (Get-Command Write-NSCloudLog -ErrorAction SilentlyContinue) {
                            try {
                                Write-NSCloudLog -Severity 'Warning' -AccountId $accId -Operation 'vfs-reconciliation' `
                                    -Message "Failed to migrate orphan file $($of.FullName) to active VFS: $($_.Exception.Message)"
                            } catch { }
                        }
                    }
                }
            }

            # Keep the historical VFS and metadata directories as recovery copies.
        }

        # If files were migrated and the mount is active, trigger rclone cache refresh
        $activeLetter = if (-not [string]::IsNullOrEmpty($DriveLetter)) {
            $DriveLetter
        } elseif ((Get-Variable -Name 'ProviderDriveMapping' -Scope Script -ErrorAction SilentlyContinue) -and $script:ProviderDriveMapping.ContainsKey($accId)) {
            [string]$script:ProviderDriveMapping[$accId]
        } else {
            ''
        }

        if ($migratedCount -gt 0 -and -not [string]::IsNullOrEmpty($activeLetter)) {
            $rcCtx = Resolve-VirtualDriveRcContext -DriveLetter $activeLetter -AccountId $accId
            $rcPort = [int]$rcCtx['RcPort']
            if ($rcPort -gt 0) {
                try {
                    $null = Invoke-VirtualDriveCacheRefresh -RcPort $rcPort -Recursive -Fs ([string]$rcCtx['Fs']) -RcUser ([string]$rcCtx['RcUser']) -RcPass ([string]$rcCtx['RcPass'])
                } catch { }
            }
        }

        if ($migratedCount -gt 0 -or $duplicateCount -gt 0 -or $preservedCount -gt 0) {
            $logMsg = "Scanned orphaned VFS cache for account '$accId': copied $migratedCount staged file(s) ($migratedBytes bytes), preserved $preservedCount staged file(s) for durable-queue adoption, retained $duplicateCount same-path copy/copies, and left all historical cache folders in place."
            if (Get-Command Write-NSCloudLog -ErrorAction SilentlyContinue) {
                try {
                    Write-NSCloudLog -Severity 'Info' -AccountId $accId -Operation 'vfs-reconciliation' -Message $logMsg
                } catch { }
            }
        }

        $results.Add([pscustomobject]@{
            AccountId             = $accId
            ActiveVfsPath         = $activeVfs
            MigratedFiles         = $migratedCount
            MigratedBytes         = $migratedBytes
            PreservedFiles        = $preservedCount
            DuplicateFilesRemoved = 0
            DuplicatePathsRetained = $duplicateCount
            CleanedDirectories    = $cleanedDirs
        })
    }

    return @($results.ToArray())
}

function Get-VirtualDrivePendingUploads {
    [CmdletBinding()]
    param(
        [string]$CacheDirectory = $script:DefaultCacheDirectory,
        [string[]]$MountCacheDirectories = @(),
        [string[]]$ActiveCachePaths = @(),
        [switch]$ActiveCacheOwnershipKnown
    )

    $isCaseSensitiveFileSystem = ([Environment]::OSVersion.Platform -eq [System.PlatformID]::Unix)
    $pathComparison = if ($isCaseSensitiveFileSystem) { [System.StringComparison]::Ordinal } else { [System.StringComparison]::OrdinalIgnoreCase }
    $pathComparer = if ($isCaseSensitiveFileSystem) { [System.StringComparer]::Ordinal } else { [System.StringComparer]::OrdinalIgnoreCase }
    $pendingMap = [System.Collections.Generic.Dictionary[string, PSObject]]::new($pathComparer)
    if (-not (Test-Path -LiteralPath $CacheDirectory)) {
        return @()
    }

    $knownAccountIds = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    try {
        foreach ($ka in @(Get-CloudAccounts)) {
            if ($ka.Id) { [void]$knownAccountIds.Add([string]$ka.Id) }
        }
    } catch { }

    # Discover candidate directories that contain a 'vfs' folder:
    # 1. $CacheDirectory\vfs (shared rcd global cache dir or legacy flat structure)
    # 2. $CacheDirectory\<account>\vfs
    # 3. Explicit $MountCacheDirectories if provided
    $targets = [System.Collections.Generic.List[string]]::new()
    $rootVfs = Join-Path $CacheDirectory 'vfs'
    $normRootVfs = ConvertTo-NormalizedFullPath -Path $rootVfs
    if (Test-Path -LiteralPath $rootVfs -PathType Container) {
        $targets.Add($rootVfs)
    }

    try {
        $subDirs = @(Get-ChildItem -LiteralPath $CacheDirectory -Directory -Force -ErrorAction SilentlyContinue)
        if ($subDirs.Count -gt 0) {
            foreach ($sd in $subDirs) {
                $subVfs = Join-Path $sd.FullName 'vfs'
                if (Test-Path -LiteralPath $subVfs -PathType Container) {
                    $targets.Add($subVfs)
                }
            }
        }
    } catch { }

    if ($MountCacheDirectories) {
        foreach ($mDir in $MountCacheDirectories) {
            if (-not $mDir) { continue }
            $mVfs = Join-Path $mDir 'vfs'
            if (Test-Path -LiteralPath $mVfs -PathType Container) {
                if (-not $targets.Contains($mVfs)) { $targets.Add($mVfs) }
            } elseif (Test-Path -LiteralPath $mDir -PathType Container) {
                if (-not $targets.Contains($mDir)) { $targets.Add($mDir) }
            }
        }
    }

    foreach ($vfsDir in $targets) {
        try {
            $canonicalVfsDir = try { (Get-Item -LiteralPath $vfsDir -Force -ErrorAction Stop).FullName } catch { $vfsDir }
            $files = @(Get-ChildItem -LiteralPath $canonicalVfsDir -Recurse -File -Force -ErrorAction SilentlyContinue)
            if ($files.Count -eq 0) { continue }

            $vfsPrefix = $canonicalVfsDir.TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar
            $canonicalRootVfs = try { if (Test-Path -LiteralPath $rootVfs -PathType Container) { (Get-Item -LiteralPath $rootVfs -Force -ErrorAction Stop).FullName } else { $normRootVfs } } catch { $normRootVfs }
            $isSharedGlobalVfsDir = [string]::Equals((ConvertTo-NormalizedFullPath -Path $canonicalVfsDir), (ConvertTo-NormalizedFullPath -Path $canonicalRootVfs), $pathComparison)

            foreach ($f in $files) {
                # Ignore temporary / lock / partial files
                if ($f.Name -like '*.tmp' -or
                    $f.Name -like '*.partial' -or
                    $f.Name -like '*.lock' -or
                    $f.Name -like '*.rclone-tmp' -or
                    $f.Name -like '*~' -or
                    $f.Name -like '.write_test_*') {
                    continue
                }

                # Derive matching vfsMeta path (replacing only the root vfs segment)
                $relFromVfsDir = if ($f.FullName.StartsWith($vfsPrefix, $pathComparison)) {
                    $f.FullName.Substring($vfsPrefix.Length)
                } else {
                    $f.Name
                }
                $vfsParentDir = [System.IO.Path]::GetDirectoryName($canonicalVfsDir.TrimEnd('\', '/'))
                $metaPath = Join-Path (Join-Path $vfsParentDir 'vfsMeta') $relFromVfsDir
                $isDirty = $false
                $hasMeta = $false

                if (Test-Path -LiteralPath $metaPath -PathType Leaf) {
                    $hasMeta = $true
                    try {
                        $metaContent = Get-Content -LiteralPath $metaPath -Raw -ErrorAction Stop
                        $metaJson = $metaContent | ConvertFrom-Json
                        if ($metaJson -and $metaJson.PSObject.Properties['Dirty'] -and $metaJson.Dirty -eq $true) {
                            $isDirty = $true
                        }
                    } catch {
                        # If vfsMeta fails to read or parse, do not treat as dirty
                        $isDirty = $false
                    }
                } else {
                    # In rclone VFS mode 'writes', rclone creates a matching .vfsMeta file immediately upon local
                    # file creation or modification with 'Dirty': true. Files without vfsMeta are read-ahead cache
                    # files or remote download streams. They must NEVER be treated as dirty pending uploads.
                    $isDirty = $false
                }

                # Only include truly dirty staged files (not clean read/synced cache)
                if ($isDirty) {
                    $accId = ''
                    $provId = ''
                    $relToVfs = $relFromVfsDir
                    $firstSlash = $relToVfs.IndexOfAny(@([char]'/', [char]'\'))
                    $firstSeg = if ($firstSlash -gt 0) { $relToVfs.Substring(0, $firstSlash) } else { '' }
                    $firstSegBase = if ($firstSeg) { $firstSeg -replace '\{[^\}]*\}$', '' } else { '' }

                    if ($isSharedGlobalVfsDir) {
                        # Shared global --cache-dir layout: <CacheDir>\vfs\<remoteName>{hash}\<relPath>
                        if ($firstSegBase -match '^(gdrive|terabox|vps|proton|mega|s3)(?:_(.+))?$') {
                            $provId = $Matches[1]
                            $suffixId = if ($Matches[2]) { [string]$Matches[2] } else { '' }
                            if ($knownAccountIds.Contains($firstSegBase)) {
                                $accId = $firstSegBase
                            } elseif ($suffixId -and $knownAccountIds.Contains($suffixId)) {
                                $accId = $suffixId
                            } else {
                                $accId = $firstSegBase
                            }
                        } elseif ($firstSegBase) {
                            $accId = $firstSegBase
                        }
                    } else {
                        # Legacy per-account layout: <CacheDir>\<accountId>\vfs\<remote>{hash}\<relPath>
                        $parentDir = [System.IO.Path]::GetDirectoryName($vfsDir)
                        if ($parentDir) {
                            $parentName = [System.IO.Path]::GetFileName($parentDir)
                            if ($parentName -match '^(gdrive|terabox|vps|proton|mega|s3)(?:_(.+))?$') {
                                $provId = $Matches[1]
                                $accId = $parentName
                            } else {
                                $accId = $parentName
                                if ($parentName -match 'gdrive') { $provId = 'gdrive' }
                                elseif ($parentName -match 'terabox') { $provId = 'terabox' }
                                elseif ($parentName -match 'vps') { $provId = 'vps' }
                                elseif ($parentName -match 'proton') { $provId = 'proton' }
                                elseif ($parentName -match 'mega') { $provId = 'mega' }
                                elseif ($parentName -match 's3') { $provId = 's3' }
                            }
                        }
                    }

                    $logicalRelPath = $relToVfs
                    if ($firstSlash -gt 0) {
                        $isRemoteCacheRoot = $isSharedGlobalVfsDir -or
                            ($provId -and $firstSeg -eq $provId) -or
                            ($firstSeg -match '^(?:gdrive|terabox|vps|proton|mega|s3)(?:_[^\{/\\]+)?\{[^\}]+\}$')
                        if ($isRemoteCacheRoot) {
                            $logicalRelPath = $relToVfs.Substring($firstSlash + 1)
                        }
                    }
                    $logicalRelPath = $logicalRelPath.Replace('\', '/')

                    $outsideActiveCache = $false
                    if ($ActiveCachePaths -and $ActiveCachePaths.Count -gt 0) {
                        $fileIsInActiveRoot = $false
                        foreach ($activeCachePath in $ActiveCachePaths) {
                            if (-not $activeCachePath) { continue }
                            $normalizedActiveRoot = ConvertTo-NormalizedFullPath -Path $activeCachePath
                            if (-not $normalizedActiveRoot) { continue }
                            if (Test-Path -LiteralPath $normalizedActiveRoot -PathType Container) {
                                try { $normalizedActiveRoot = (Get-Item -LiteralPath $normalizedActiveRoot -Force -ErrorAction Stop).FullName.TrimEnd('\', '/') } catch { }
                            }
                            $normalizedActivePath = $normalizedActiveRoot + [System.IO.Path]::DirectorySeparatorChar
                            $normalizedFilePath = ConvertTo-NormalizedFullPath -Path $f.FullName
                            if ($normalizedFilePath.StartsWith($normalizedActivePath, $pathComparison)) {
                                $fileIsInActiveRoot = $true
                                break
                            }
                        }
                        $outsideActiveCache = -not $fileIsInActiveRoot
                    } elseif ($ActiveCacheOwnershipKnown) {
                        # A known-empty inventory means no live mount owns these dirty
                        # staged files, so restart recovery may adopt them safely.
                        $outsideActiveCache = $true
                    }

                    # Deduplicate across multiple hash folders for the same account & file path
                    $dedupeKey = "$accId|$logicalRelPath"
                    $shouldReplace = $false
                    if (-not $pendingMap.ContainsKey($dedupeKey)) {
                        $shouldReplace = $true
                    } else {
                        $existing = $pendingMap[$dedupeKey]
                        $existing.DuplicateCopies = [int]$existing.DuplicateCopies + 1
                        $existing.HasStagedPathConflict = $true
                        $existing.State = 'Needs review: multiple dirty staged copies share this path'
                        # Retain newest / most complete version
                        if ($f.Length -gt $existing.Length) {
                            $shouldReplace = $true
                        } elseif ($f.Length -eq $existing.Length) {
                            if ($f.LastWriteTimeUtc -gt $existing.LastWriteTimeUtc) {
                                $shouldReplace = $true
                            } elseif ($f.LastWriteTimeUtc -eq $existing.LastWriteTimeUtc) {
                                if ($hasMeta -and -not $existing.HasMeta) {
                                    $shouldReplace = $true
                                } elseif ($existing.Path -match '\{[^\}]+\}' -and $f.FullName -notmatch '\{[^\}]+\}') {
                                    # Prefer static canonical path over lingering hash directory
                                    $shouldReplace = $true
                                }
                            }
                        }
                    }

                    if ($shouldReplace) {
                        $pendingMap[$dedupeKey] = [pscustomobject]@{
                            Path = $f.FullName
                            Name = $f.Name
                            RelativePath = $logicalRelPath
                            Length = [int64]$f.Length
                            LastWriteTimeUtc = $f.LastWriteTimeUtc
                            AccountId = $accId
                            ProviderId = $provId
                            IsDirty = $true
                            HasMeta = $hasMeta
                            HasStagedPathConflict = [bool]$pendingMap.ContainsKey($dedupeKey)
                            IsOutsideActiveCache = $outsideActiveCache
                            State = if ($pendingMap.ContainsKey($dedupeKey)) { 'Needs review: multiple dirty staged copies share this path' } elseif ($outsideActiveCache) { 'Needs review: staged file is outside the active rclone cache root' } else { 'UploadPending' }
                            DuplicateCopies = if ($pendingMap.ContainsKey($dedupeKey)) { [int]$pendingMap[$dedupeKey].DuplicateCopies } else { 1 }
                        }
                    }
                }
            }
        } catch { }
    }

    if ($pendingMap.Count -eq 0) {
        return @()
    }
    return @($pendingMap.Values)
}

function Invoke-VirtualDriveKeepAlive {
    [CmdletBinding()]
    param(
        [switch]$Synchronous = $false
    )

    $results = [System.Collections.Generic.List[object]]::new()
    $sharedSess = Get-SharedRcdSessionState
    $sharedMounts = if ($sharedSess -and $sharedSess.ContainsKey('Mounts') -and $sharedSess['Mounts'] -is [System.Collections.IDictionary]) { $sharedSess['Mounts'] } else { @{} }

    $keysToPing = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    if ($script:ActiveMountProcesses) {
        foreach ($k in @($script:ActiveMountProcesses.Keys)) { [void]$keysToPing.Add([string]$k) }
    }
    foreach ($k in @($sharedMounts.Keys)) { [void]$keysToPing.Add([string]$k) }

    if ($keysToPing.Count -eq 0) {
        return @($results.ToArray())
    }

    foreach ($key in $keysToPing) {
        try {
            $letter = ''
            $fsName = ''
            $rcPort = 0
            $rcUser = ''
            $rcPass = ''

            if ($sharedMounts.ContainsKey($key) -and $sharedSess) {
                $m = $sharedMounts[$key]
                $letter = [string]$m['DriveLetter']
                $fsName = [string]$m['Fs']
                $rcPort = [int]$sharedSess['Port']
                $rcUser = [string]$sharedSess['User']
                $rcPass = [string]$sharedSess['Pass']
            } elseif ($script:ActiveMountProcesses.ContainsKey($key)) {
                $proc = $script:ActiveMountProcesses[$key]
                if ($null -eq $proc -or $proc.HasExited) { continue }
                if ($script:ProviderDriveMapping.ContainsKey($key)) {
                    $letter = [string]$script:ProviderDriveMapping[$key]
                }
                if (-not [string]::IsNullOrEmpty($letter)) {
                    $rcCtx = Resolve-VirtualDriveRcContext -DriveLetter $letter -AccountId $key
                    $rcPort = [int]$rcCtx['RcPort']
                    $rcUser = [string]$rcCtx['RcUser']
                    $rcPass = [string]$rcCtx['RcPass']
                    $fsName = [string]$rcCtx['Fs']
                }
            }

            $driveRoot = if (-not [string]::IsNullOrEmpty($letter)) {
                "$($letter.ToUpperInvariant().TrimEnd(':').TrimEnd('\'))`:\"
            } else { '' }

            $success = $false
            $method = if ($rcPort -gt 0) { 'RC' } else { 'DriveStat' }

            if ($rcPort -gt 0) {
                if ($Synchronous) {
                    if (([System.Management.Automation.PSTypeName]'NSCloudDrive.VirtualDriveKeepAliveHelper').Type) {
                        $success = [NSCloudDrive.VirtualDriveKeepAliveHelper]::PingRc($rcPort, 2000, $rcUser, $rcPass, $fsName)
                    } else {
                        try {
                            $body = if ($fsName) { @{ fs = $fsName } } else { @{} }
                            $null = Invoke-VirtualDriveRcRequest -Port $rcPort -Method 'vfs/stats' -Body $body -User $rcUser -Pass $rcPass -TimeoutSec 2
                            $success = $true
                        } catch {
                            try {
                                $null = Invoke-VirtualDriveRcRequest -Port $rcPort -Method 'core/version' -Body @{} -User $rcUser -Pass $rcPass -TimeoutSec 2
                                $success = $true
                            } catch { }
                        }
                    }
                } else {
                    if (([System.Management.Automation.PSTypeName]'NSCloudDrive.VirtualDriveKeepAliveHelper').Type) {
                        [NSCloudDrive.VirtualDriveKeepAliveHelper]::PingRcAsync($rcPort, 2000, $rcUser, $rcPass, $fsName)
                    } else {
                        [NSCloudDrive.VirtualDriveHelper]::PrewarmRoot($rcPort, $rcUser, $rcPass, $fsName)
                    }
                    $success = $true
                }
            } elseif (-not [string]::IsNullOrEmpty($driveRoot)) {
                if ($Synchronous) {
                    if (([System.Management.Automation.PSTypeName]'NSCloudDrive.VirtualDriveKeepAliveHelper').Type) {
                        $success = [NSCloudDrive.VirtualDriveKeepAliveHelper]::PingDriveRoot($driveRoot)
                    } else {
                        $success = [System.IO.Directory]::Exists($driveRoot)
                    }
                } else {
                    if (([System.Management.Automation.PSTypeName]'NSCloudDrive.VirtualDriveKeepAliveHelper').Type) {
                        [NSCloudDrive.VirtualDriveKeepAliveHelper]::PingDriveRootAsync($driveRoot)
                    } else {
                        try {
                            $null = [System.IO.Directory]::Exists($driveRoot)
                        } catch { }
                    }
                    $success = $true
                }
            }

            $results.Add([pscustomobject]@{
                MountKey        = $key
                DriveLetter     = $letter
                DriveRoot       = $driveRoot
                RcPort          = $rcPort
                KeepAliveMethod = $method
                Success         = $success
            })
        } catch { }
    }

    return @($results.ToArray())
}
