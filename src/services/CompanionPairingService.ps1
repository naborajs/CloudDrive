Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Desktop companion & QR pairing configuration helper (Windows + Linux).
# Defaults CompanionEnabled = $false; blocks OS system, .ssh, and credential dirs.

function Test-CompanionPathStringForbidden {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$CandidatePath)

    $normPosix = $CandidatePath.Replace('\', '/').ToLowerInvariant().TrimEnd('/')
    $normWin = $CandidatePath.Replace('/', '\').ToLowerInvariant().TrimEnd('\')

    if ([string]::IsNullOrEmpty($normPosix) -or $normPosix -eq '/') { return $true }
    if ($normWin -match '^[a-z]:$') { return $true }

    foreach ($pfx in @('/etc', '/proc', '/sys', '/dev', '/boot', '/root')) {
        if ($normPosix -eq $pfx -or $normPosix.StartsWith("$pfx/")) { return $true }
    }

    $winPrefixes = [System.Collections.Generic.List[string]]::new()
    foreach ($p in @('c:\windows', 'c:\program files', 'c:\program files (x86)', 'c:\programdata')) {
        [void]$winPrefixes.Add($p)
    }
    foreach ($envName in @('SystemRoot', 'WINDIR', 'ProgramFiles', 'ProgramFiles(x86)', 'ProgramData')) {
        $val = [Environment]::GetEnvironmentVariable($envName)
        if (-not [string]::IsNullOrWhiteSpace($val)) {
            [void]$winPrefixes.Add($val.Replace('/', '\').ToLowerInvariant().TrimEnd('\'))
        }
    }
    foreach ($pfx in $winPrefixes) {
        if ($normWin -eq $pfx -or $normWin.StartsWith("$pfx\")) { return $true }
    }
    if ($normWin -match '^[a-z]:\\(windows|program files|program files \(x86\)|programdata)(\\|$)') { return $true }

    $parts = @($normPosix.Split('/') | Where-Object { -not [string]::IsNullOrEmpty($_) })
    if ($parts -contains '.ssh') { return $true }
    $hasApp = ($parts -contains 'nsclouddrive') -or ($parts -contains 'ns-clouddrive')
    if ($hasApp -and (($parts -contains 'credentials') -or ($parts -contains 'config') -or ($parts -contains 'state'))) {
        return $true
    }
    return $false
}

function Resolve-CompanionRealPath {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$Path)

    $current = [System.IO.Path]::GetFullPath($Path)
    for ($depth = 0; $depth -lt 16; $depth++) {
        $item = Get-Item -LiteralPath $current -Force -ErrorAction SilentlyContinue
        if (-not $item) { break }
        $target = $null
        if ($item.PSObject.Properties['LinkTarget'] -and -not [string]::IsNullOrWhiteSpace([string]$item.LinkTarget)) {
            $target = [string]$item.LinkTarget
        } elseif (($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0 -and $item.PSObject.Properties['Target'] -and $item.Target) {
            $tArr = @($item.Target)
            if ($tArr.Count -gt 0 -and -not [string]::IsNullOrWhiteSpace([string]$tArr[0])) {
                $target = [string]$tArr[0]
            }
        }
        if ([string]::IsNullOrWhiteSpace($target)) { break }
        if (-not [System.IO.Path]::IsPathRooted($target)) {
            $parent = Split-Path -Parent $current
            $current = [System.IO.Path]::GetFullPath((Join-Path $parent $target))
        } else {
            $current = [System.IO.Path]::GetFullPath($target)
        }
    }

    # Walk parent segments too in case an ancestor is a junction or symlink.
    $segments = New-Object 'System.Collections.Generic.List[string]'
    $walk = $current
    while (-not [string]::IsNullOrWhiteSpace($walk)) {
        $parent = Split-Path -Parent $walk
        if ($parent -eq $walk -or [string]::IsNullOrWhiteSpace($parent)) { break }
        $leaf = Split-Path -Leaf $walk
        $item = Get-Item -LiteralPath $walk -Force -ErrorAction SilentlyContinue
        if ($item -and ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
            $t = $null
            if ($item.PSObject.Properties['LinkTarget'] -and -not [string]::IsNullOrWhiteSpace([string]$item.LinkTarget)) {
                $t = [string]$item.LinkTarget
            } elseif ($item.PSObject.Properties['Target'] -and $item.Target) {
                $tArr = @($item.Target)
                if ($tArr.Count -gt 0) { $t = [string]$tArr[0] }
            }
            if (-not [string]::IsNullOrWhiteSpace($t)) {
                $resolvedBase = if ([System.IO.Path]::IsPathRooted($t)) { $t } else { Join-Path $parent $t }
                $rebuilt = [System.IO.Path]::GetFullPath($resolvedBase)
                for ($i = $segments.Count - 1; $i -ge 0; $i--) {
                    $rebuilt = Join-Path $rebuilt $segments[$i]
                }
                return [System.IO.Path]::GetFullPath($rebuilt)
            }
        }
        [void]$segments.Add($leaf)
        $walk = $parent
    }
    return $current
}

function Test-CompanionAllowedFolderSafe {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$FolderPath)

    if ([string]::IsNullOrWhiteSpace($FolderPath)) { return $false }
    if (Test-CompanionPathStringForbidden -CandidatePath $FolderPath) { return $false }

    try {
        if (-not (Test-Path -LiteralPath $FolderPath -PathType Container)) { return $false }
        $full = [System.IO.Path]::GetFullPath($FolderPath)
        if (Test-CompanionPathStringForbidden -CandidatePath $full) { return $false }
        $resolved = Resolve-CompanionRealPath -Path $full
        if (Test-CompanionPathStringForbidden -CandidatePath $resolved) { return $false }
    } catch {
        return $false
    }

    return $true
}

function Get-TailscaleIpv4Address {
    [CmdletBinding()]
    param()

    try {
        $ifaces = [System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()
        foreach ($nic in $ifaces) {
            if ($nic.OperationalStatus -ne [System.Net.NetworkInformation.OperationalStatus]::Up) { continue }
            $props = $nic.GetIPProperties()
            foreach ($ua in $props.UnicastAddresses) {
                $addr = $ua.Address
                if ($addr.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetwork) {
                    $bytes = $addr.GetAddressBytes()
                    # Tailscale CGNAT range: 100.64.0.0/10
                    if ($bytes[0] -eq 100 -and $bytes[1] -ge 64 -and $bytes[1] -le 127) {
                        return $addr.ToString()
                    }
                }
            }
        }
    } catch { }
    return ''
}

function Get-CompanionDataDirectory {
    [CmdletBinding()]
    param([string]$Override = '')

    if (-not [string]::IsNullOrWhiteSpace($Override)) { return $Override }
    $linuxVar = Get-Variable -Name 'IsLinux' -ValueOnly -ErrorAction SilentlyContinue
    $onLinux = if ($null -ne $linuxVar) { [bool]$linuxVar } elseif ([System.Environment]::OSVersion.Platform -eq [System.PlatformID]::Unix) { $true } else { $false }
    if ($onLinux) {
        $homeDir = if ($env:HOME) { $env:HOME } else { [System.Environment]::GetFolderPath([System.Environment+SpecialFolder]::UserProfile) }
        $dataHome = if ($env:XDG_DATA_HOME) { $env:XDG_DATA_HOME } else { Join-Path $homeDir '.local/share' }
        return (Join-Path $dataHome 'nsclouddrive')
    }
    $localApp = if ($env:LOCALAPPDATA) { $env:LOCALAPPDATA } else { [System.Environment]::GetFolderPath([System.Environment+SpecialFolder]::LocalApplicationData) }
    return (Join-Path $localApp 'NSCloudDrive')
}

function Get-CompanionPairedDevices {
    [CmdletBinding()]
    param([string]$DataDirectoryOverride = '')

    $dataDir = Get-CompanionDataDirectory -Override $DataDirectoryOverride
    $devPath = Join-Path (Join-Path $dataDir 'state') 'paired-devices.json'
    if (-not (Test-Path -LiteralPath $devPath -PathType Leaf)) { return @() }
    try {
        $parsed = (Get-Content -LiteralPath $devPath -Raw -Encoding UTF8 -ErrorAction Stop) | ConvertFrom-Json
        $out = @()
        if ($parsed) {
            foreach ($prop in $parsed.PSObject.Properties) {
                $d = $prop.Value
                if ($d -and $d.PSObject.Properties['id']) {
                    $out += [ordered]@{
                        Id = [string]$d.id
                        Name = if ($d.PSObject.Properties['name']) { [string]$d.name } else { 'Mobile Device' }
                        Mode = if ($d.PSObject.Properties['mode']) { [string]$d.mode } else { 'pc-bridge' }
                        PairedAt = if ($d.PSObject.Properties['pairedAt']) { [string]$d.pairedAt } else { '' }
                        LastSeenAt = if ($d.PSObject.Properties['lastSeenAt']) { [string]$d.lastSeenAt } else { '' }
                    }
                }
            }
        }
        return $out
    } catch {
        return @()
    }
}

function Remove-CompanionPairedDevice {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$DeviceId,
        [string]$DataDirectoryOverride = ''
    )

    $dataDir = Get-CompanionDataDirectory -Override $DataDirectoryOverride
    $devPath = Join-Path (Join-Path $dataDir 'state') 'paired-devices.json'
    if (-not (Test-Path -LiteralPath $devPath -PathType Leaf)) { return $false }
    try {
        $parsed = (Get-Content -LiteralPath $devPath -Raw -Encoding UTF8 -ErrorAction Stop) | ConvertFrom-Json
        $next = [ordered]@{}
        $removed = $false
        foreach ($prop in $parsed.PSObject.Properties) {
            if ([string]$prop.Name -eq $DeviceId) {
                $removed = $true
            } else {
                $next[[string]$prop.Name] = $prop.Value
            }
        }
        if ($removed) {
            $tmp = "$devPath." + [Guid]::NewGuid().ToString('N') + '.tmp'
            [System.IO.File]::WriteAllText($tmp, ($next | ConvertTo-Json -Depth 6), [System.Text.UTF8Encoding]::new($false))
            if (Test-Path -LiteralPath $devPath -PathType Leaf) {
                $bak = "$devPath." + [Guid]::NewGuid().ToString('N') + '.bak'
                try { [System.IO.File]::Replace($tmp, $devPath, $bak) } finally {
                    if (Test-Path -LiteralPath $bak -PathType Leaf) { Remove-Item -LiteralPath $bak -Force -ErrorAction SilentlyContinue }
                }
            } else {
                Move-Item -LiteralPath $tmp -Destination $devPath -Force
            }
            if ([System.Environment]::OSVersion.Platform -eq [System.PlatformID]::Unix) {
                try { & chmod 600 $devPath 2>$null | Out-Null } catch { }
            }
        }
        return $removed
    } catch {
        return $false
    }
}

function New-CompanionPairingPreview {
    [CmdletBinding()]
    param(
        [int]$Port = 0,
        [string]$TunnelUrl = '',
        [string[]]$AllowedFolders = @()
    )

    $safeFolders = @($AllowedFolders | Where-Object { Test-CompanionAllowedFolderSafe -FolderPath $_ })
    $endpoints = @()
    $tsIp = Get-TailscaleIpv4Address
    if ($Port -gt 0) {
        if (-not [string]::IsNullOrWhiteSpace($tsIp)) {
            $endpoints += "http://${tsIp}:${Port}"
        }
        $endpoints += "http://127.0.0.1:${Port}"
    }
    if (-not [string]::IsNullOrWhiteSpace($TunnelUrl) -and $TunnelUrl -match '^https?://') {
        $endpoints += $TunnelUrl.TrimEnd('/')
    }
    # Rejection sampling for unbiased 6-digit PIN in [0, 999999].
    $limit = [uint32]4294000000
    $pinBytes = New-Object byte[] 4
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try {
        do {
            $rng.GetBytes($pinBytes)
            $rawVal = [BitConverter]::ToUInt32($pinBytes, 0)
        } while ($rawVal -ge $limit)
    } finally {
        $rng.Dispose()
    }
    $pinNum = ($rawVal % [uint32]1000000).ToString('D6')
    # Unambiguous 24-letter uppercase 8-character pairing code (ABCD-EFGH), rejection-sampled to avoid modulo bias
    $alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ'
    $codeChars = New-Object char[] 8
    $oneByte = New-Object byte[] 1
    $rng2 = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try {
        for ($i = 0; $i -lt 8; $i++) {
            do {
                $rng2.GetBytes($oneByte)
            } while ($oneByte[0] -ge 240)
            $codeChars[$i] = $alphabet[$oneByte[0] % $alphabet.Length]
        }
    } finally {
        $rng2.Dispose()
    }
    $codeStr = (-join $codeChars[0..3]) + '-' + (-join $codeChars[4..7])
    return [ordered]@{
        PairingId = [Guid]::NewGuid().ToString('D')
        Pin = $pinNum
        PairingCode = $codeStr
        ExpiresAtUtc = [DateTime]::UtcNow.AddMinutes(2).ToString('o')
        Endpoints = $endpoints
        AllowedFolders = $safeFolders
        TailscaleIp = $tsIp
    }
}
