Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Privacy-first anonymous usage telemetry helper for NS Cloud Drive.
# Sends ONLY:
#   - hash:     64-char lowercase SHA-256 of a random local install UUID (raw UUID never sent)
#   - version:  app semantic version string
#   - platform: "windows" | "linux" | "unknown"
# Respects AnonymousTelemetry setting, NSCD_NO_TELEMETRY=1, and DO_NOT_TRACK=1.
# Never collects emails, usernames, hostnames, filenames, cloud accounts, or tokens.

$script:UsageTelemetryEndpoint = 'https://api.naborajs.me/functions/v1/clouddrive-ping'
$script:UsageTelemetryMinIntervalHours = 24
$script:UsageTelemetryDefaultVersion = '2.2.3'

function Get-UsageTelemetryStatePath {
    [CmdletBinding()]
    param([string]$StateDirectoryOverride = '')

    if (-not [string]::IsNullOrWhiteSpace($StateDirectoryOverride)) {
        return (Join-Path $StateDirectoryOverride 'telemetry-state.json')
    }

    $linuxVar = Get-Variable -Name 'IsLinux' -ValueOnly -ErrorAction SilentlyContinue
    $onLinux = if ($null -ne $linuxVar) { [bool]$linuxVar } elseif ([System.Environment]::OSVersion.Platform -eq [System.PlatformID]::Unix) { $true } else { $false }

    if ($onLinux) {
        $homeDir = if ($env:HOME) { $env:HOME } else { [System.Environment]::GetFolderPath([System.Environment+SpecialFolder]::UserProfile) }
        $dataHome = if ($env:XDG_DATA_HOME) { $env:XDG_DATA_HOME } else { Join-Path $homeDir '.local/share' }
        return (Join-Path (Join-Path $dataHome 'nsclouddrive') 'telemetry-state.json')
    }

    $localApp = if ($env:LOCALAPPDATA) { $env:LOCALAPPDATA } else { Join-Path ([System.Environment]::GetFolderPath([System.Environment+SpecialFolder]::LocalApplicationData)) '' }
    return (Join-Path (Join-Path (Join-Path $localApp 'NSCloudDrive') 'state') 'telemetry-state.json')
}

function Get-UsageTelemetryPlatform {
    $linuxVar = Get-Variable -Name 'IsLinux' -ValueOnly -ErrorAction SilentlyContinue
    if ($null -ne $linuxVar -and [bool]$linuxVar) { return 'linux' }
    if ([System.Environment]::OSVersion.Platform -eq [System.PlatformID]::Unix) { return 'linux' }
    if ([System.Environment]::OSVersion.Platform -eq [System.PlatformID]::Win32NT) { return 'windows' }
    return 'unknown'
}

function Test-UsageTelemetryEnabled {
    [CmdletBinding()]
    param([object]$Settings = $null)

    foreach ($envName in @('NSCD_NO_TELEMETRY', 'DO_NOT_TRACK')) {
        $val = [Environment]::GetEnvironmentVariable($envName)
        if (-not [string]::IsNullOrWhiteSpace($val)) {
            $norm = $val.Trim().ToLowerInvariant()
            if ($norm -eq '1' -or $norm -eq 'true' -or $norm -eq 'yes') {
                return $false
            }
        }
    }

    if ($null -ne $Settings) {
        if ($Settings -is [System.Collections.IDictionary]) {
            if ($Settings.Contains('AnonymousTelemetry') -and $null -ne $Settings['AnonymousTelemetry']) {
                return [bool]$Settings['AnonymousTelemetry']
            }
        } elseif ($Settings.PSObject -and $Settings.PSObject.Properties['AnonymousTelemetry'] -and $null -ne $Settings.PSObject.Properties['AnonymousTelemetry'].Value) {
            return [bool]$Settings.PSObject.Properties['AnonymousTelemetry'].Value
        }
    } elseif (Get-Command 'Get-NSCloudDriveSettings' -ErrorAction SilentlyContinue) {
        try {
            $loaded = Get-NSCloudDriveSettings
            if ($null -ne $loaded -and $loaded -is [System.Collections.IDictionary] -and $loaded.Contains('AnonymousTelemetry') -and $null -ne $loaded['AnonymousTelemetry']) {
                return [bool]$loaded['AnonymousTelemetry']
            }
        } catch {
            # Fail closed if settings exist but cannot be read/parsed.
            return $false
        }
    }

    return $true
}

function ConvertTo-Sha256HexLower {
    param([Parameter(Mandatory = $true)][string]$InputText)

    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($InputText)
        $hash = $sha.ComputeHash($bytes)
        return ([BitConverter]::ToString($hash).Replace('-', '').ToLowerInvariant())
    } finally {
        $sha.Dispose()
    }
}

function New-UsageTelemetryPayload {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$InstallId,
        [string]$Version = '',
        [string]$Platform = ''
    )

    $ver = if ([string]::IsNullOrWhiteSpace($Version)) { $script:UsageTelemetryDefaultVersion } else { $Version.Trim() }
    if ($ver -notmatch '^[0-9A-Za-z._-]{1,24}$') { $ver = 'unknown' }

    $plat = if ([string]::IsNullOrWhiteSpace($Platform)) { Get-UsageTelemetryPlatform } else { $Platform.Trim().ToLowerInvariant() }
    if ($plat -notin @('windows', 'linux', 'unknown')) { $plat = 'unknown' }

    $hash = ConvertTo-Sha256HexLower -InputText ("nscd-install:" + $InstallId.Trim())
    return [ordered]@{
        hash = $hash
        version = $ver
        platform = $plat
    }
}

function Invoke-UsageTelemetryPing {
    [CmdletBinding()]
    param(
        [object]$Settings = $null,
        [string]$Version = '',
        [string]$Platform = '',
        [string]$Endpoint = '',
        [string]$StateDirectoryOverride = '',
        [switch]$Force,
        [scriptblock]$Transport = $null
    )

    if (-not (Test-UsageTelemetryEnabled -Settings $Settings)) {
        return [ordered]@{ Sent = $false; Reason = 'disabled' }
    }

    $statePath = Get-UsageTelemetryStatePath -StateDirectoryOverride $StateDirectoryOverride
    $stateDir = Split-Path -Parent $statePath
    $installId = ''
    $lastPingUtc = [DateTime]::MinValue

    try {
        if (Test-Path -LiteralPath $statePath -PathType Leaf) {
            $raw = Get-Content -LiteralPath $statePath -Raw -ErrorAction Stop
            $st = $raw | ConvertFrom-Json
            if ($st.PSObject.Properties['InstallId'] -and -not [string]::IsNullOrWhiteSpace([string]$st.InstallId)) {
                $installId = [string]$st.InstallId
            }
            if ($st.PSObject.Properties['LastPingUtc'] -and -not [string]::IsNullOrWhiteSpace([string]$st.LastPingUtc)) {
                $parsed = [DateTime]::MinValue
                if ([DateTime]::TryParse([string]$st.LastPingUtc, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::AdjustToUniversal -bor [System.Globalization.DateTimeStyles]::AssumeUniversal, [ref]$parsed)) {
                    $lastPingUtc = $parsed
                }
            }
        }
    } catch { }

    if ([string]::IsNullOrWhiteSpace($installId)) {
        $installId = [Guid]::NewGuid().ToString('D')
    }

    if ((-not $Force) -and $lastPingUtc -gt [DateTime]::MinValue) {
        if (([DateTime]::UtcNow - $lastPingUtc).TotalHours -lt $script:UsageTelemetryMinIntervalHours) {
            return [ordered]@{ Sent = $false; Reason = 'cooldown' }
        }
    }

    $payload = New-UsageTelemetryPayload -InstallId $installId -Version $Version -Platform $Platform
    $jsonBody = $payload | ConvertTo-Json -Compress
    $targetUrl = if ([string]::IsNullOrWhiteSpace($Endpoint)) { $script:UsageTelemetryEndpoint } else { $Endpoint }

    $sentOk = $false
    $lastReason = 'network_error'
    for ($attempt = 1; $attempt -le 2; $attempt++) {
        try {
            if ($null -ne $Transport) {
                $resp = & $Transport $targetUrl $jsonBody
                $sentOk = ($resp -eq $true)
                if (-not $sentOk) { $lastReason = 'rejected' }
            } else {
                $null = Invoke-RestMethod -Uri $targetUrl -Method Post -ContentType 'application/json' -Body $jsonBody -TimeoutSec 6 -ErrorAction Stop
                $sentOk = $true
            }
            if ($sentOk) { break }
        } catch {
            $lastReason = 'network_error'
        }
        if ($attempt -lt 2) { Start-Sleep -Milliseconds 350 }
    }

    if (-not $sentOk) {
        return [ordered]@{ Sent = $false; Reason = $lastReason }
    }

    try {
        if (-not (Test-Path -LiteralPath $stateDir)) {
            [void](New-Item -ItemType Directory -Path $stateDir -Force)
        }
        $nextState = [ordered]@{
            InstallId = $installId
            LastPingUtc = [DateTime]::UtcNow.ToString('o')
        }
        $tmpPath = "$statePath.tmp"
        [System.IO.File]::WriteAllText($tmpPath, ($nextState | ConvertTo-Json -Compress), [System.Text.UTF8Encoding]::new($false))
        if (Test-Path -LiteralPath $statePath -PathType Leaf) {
            Remove-Item -LiteralPath $statePath -Force -ErrorAction SilentlyContinue
        }
        Move-Item -LiteralPath $tmpPath -Destination $statePath -Force
    } catch { }

    return [ordered]@{
        Sent = $true
        Reason = 'ok'
        Payload = $payload
    }
}
