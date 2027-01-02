Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Privacy-safe GitHub Releases update checker and SHA-256 verified Windows updater.
# Never modifies user config, credentials, state, tools, or cloud cache directories.
# Enforces HTTPS-only requests to trusted GitHub hosts and mandatory SHA-256 verification.

$script:UpdateRepoOwner = 'naborajs'
$script:UpdateRepoName = 'CloudDrive'
$script:UpdateRepoHtmlUrl = 'https://github.com/naborajs/CloudDrive'
$script:UpdateLatestApiUrl = 'https://api.github.com/repos/naborajs/CloudDrive/releases/latest'
$script:UpdateDefaultVersion = '2.2.13'
$script:UpdateCheckMinIntervalHours = 4
$script:UpdateAllowedHosts = @(
    'api.github.com',
    'github.com',
    'objects.githubusercontent.com',
    'release-assets.githubusercontent.com'
)

function Get-UpdateStatePath {
    [CmdletBinding()]
    param([string]$StateDirectoryOverride = '')

    if (-not [string]::IsNullOrWhiteSpace($StateDirectoryOverride)) {
        return (Join-Path $StateDirectoryOverride 'update-state.json')
    }

    $linuxVar = Get-Variable -Name 'IsLinux' -ValueOnly -ErrorAction SilentlyContinue
    $onLinux = if ($null -ne $linuxVar) { [bool]$linuxVar } elseif ([System.Environment]::OSVersion.Platform -eq [System.PlatformID]::Unix) { $true } else { $false }

    if ($onLinux) {
        $homeDir = if ($env:HOME) { $env:HOME } else { [System.Environment]::GetFolderPath([System.Environment+SpecialFolder]::UserProfile) }
        $dataHome = if ($env:XDG_DATA_HOME) { $env:XDG_DATA_HOME } else { Join-Path $homeDir '.local/share' }
        return (Join-Path (Join-Path $dataHome 'nsclouddrive') 'update-state.json')
    }

    $localApp = if ($env:LOCALAPPDATA) { $env:LOCALAPPDATA } else { [System.Environment]::GetFolderPath([System.Environment+SpecialFolder]::LocalApplicationData) }
    return (Join-Path (Join-Path (Join-Path $localApp 'NSCloudDrive') 'state') 'update-state.json')
}

function Get-UpdatePlatform {
    $linuxVar = Get-Variable -Name 'IsLinux' -ValueOnly -ErrorAction SilentlyContinue
    if ($null -ne $linuxVar -and [bool]$linuxVar) { return 'linux' }
    if ([System.Environment]::OSVersion.Platform -eq [System.PlatformID]::Unix) { return 'linux' }
    if ([System.Environment]::OSVersion.Platform -eq [System.PlatformID]::Win32NT) { return 'windows' }
    return 'unknown'
}

function Get-NSCloudDriveCurrentVersion {
    [CmdletBinding()]
    param([string]$InstallDirectory = '')

    $baseDir = $InstallDirectory
    if ([string]::IsNullOrWhiteSpace($baseDir)) {
        $baseDir = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
    }
    try {
        $exePath = Join-Path $baseDir 'NSCloudDrive.exe'
        if (Test-Path -LiteralPath $exePath -PathType Leaf) {
            $vi = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($exePath)
            if ($vi -and -not [string]::IsNullOrWhiteSpace($vi.ProductVersion)) {
                $pv = $vi.ProductVersion.Trim().TrimStart('v', 'V')
                if ($pv -match '^[0-9]+\.[0-9]+') {
                    return $pv
                }
            }
            if ($vi -and -not [string]::IsNullOrWhiteSpace($vi.FileVersion)) {
                $fv = $vi.FileVersion.Trim().TrimStart('v', 'V')
                if ($fv -match '^[0-9]+\.[0-9]+') {
                    return $fv
                }
            }
        }
    } catch { }

    return $script:UpdateDefaultVersion
}

function ConvertTo-NormalizedSemVer {
    param([string]$VersionText)

    if ([string]::IsNullOrWhiteSpace($VersionText)) { return $null }
    $clean = $VersionText.Trim().TrimStart('v', 'V')
    if ($clean -notmatch '^([0-9]+)\.([0-9]+)(?:\.([0-9]+))?(?:\.([0-9]+))?(?:-([0-9A-Za-z.-]+))?(?:\+[0-9A-Za-z.-]+)?$') {
        return $null
    }
    return [ordered]@{
        Major = [int]$Matches[1]
        Minor = [int]$Matches[2]
        Patch = if ($Matches[3]) { [int]$Matches[3] } else { 0 }
        Revision = if ($Matches[4]) { [int]$Matches[4] } else { 0 }
        PreRelease = if ($Matches[5]) { [string]$Matches[5] } else { '' }
        Normalized = "$($Matches[1]).$($Matches[2]).$(if ($Matches[3]) { $Matches[3] } else { '0' })" + $(if ($Matches[5]) { "-$($Matches[5])" } else { '' })
    }
}

function Compare-AppVersions {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$CandidateVersion,
        [Parameter(Mandatory = $true)][string]$CurrentVersion
    )

    $a = ConvertTo-NormalizedSemVer -VersionText $CandidateVersion
    $b = ConvertTo-NormalizedSemVer -VersionText $CurrentVersion
    if ($null -eq $a -or $null -eq $b) { return 0 }

    foreach ($part in @('Major', 'Minor', 'Patch', 'Revision')) {
        if ([int]$a[$part] -gt [int]$b[$part]) { return 1 }
        if ([int]$a[$part] -lt [int]$b[$part]) { return -1 }
    }

    # Stable release outranks prerelease with the same numeric version.
    if ([string]::IsNullOrEmpty($a.PreRelease) -and -not [string]::IsNullOrEmpty($b.PreRelease)) { return 1 }
    if (-not [string]::IsNullOrEmpty($a.PreRelease) -and [string]::IsNullOrEmpty($b.PreRelease)) { return -1 }
    if ($a.PreRelease -ne $b.PreRelease) {
        return [string]::Compare($a.PreRelease, $b.PreRelease, [System.StringComparison]::OrdinalIgnoreCase)
    }
    return 0
}

function Test-TrustedUpdateUrl {
    [CmdletBinding()]
    param([string]$Url)

    if ([string]::IsNullOrWhiteSpace($Url)) { return $false }
    $uri = $null
    if (-not [System.Uri]::TryCreate($Url.Trim(), [System.UriKind]::Absolute, [ref]$uri)) {
        return $false
    }
    if ($uri.Scheme -ne 'https') { return $false }
    $hostLower = $uri.Host.ToLowerInvariant()
    if ($hostLower -notin $script:UpdateAllowedHosts) { return $false }
    return $true
}

function Test-UpdateCheckEnabled {
    [CmdletBinding()]
    param([object]$Settings = $null)

    $envVal = [Environment]::GetEnvironmentVariable('NSCD_NO_UPDATE_CHECK')
    if (-not [string]::IsNullOrWhiteSpace($envVal)) {
        $norm = $envVal.Trim().ToLowerInvariant()
        if ($norm -eq '1' -or $norm -eq 'true' -or $norm -eq 'yes') {
            return $false
        }
    }

    if ($null -ne $Settings) {
        if ($Settings -is [System.Collections.IDictionary]) {
            if ($Settings.Contains('AutoCheckUpdates') -and $null -ne $Settings['AutoCheckUpdates']) {
                return [bool]$Settings['AutoCheckUpdates']
            }
        } elseif ($Settings.PSObject -and $Settings.PSObject.Properties['AutoCheckUpdates'] -and $null -ne $Settings.PSObject.Properties['AutoCheckUpdates'].Value) {
            return [bool]$Settings.PSObject.Properties['AutoCheckUpdates'].Value
        }
    } elseif (Get-Command 'Get-NSCloudDriveSettings' -ErrorAction SilentlyContinue) {
        try {
            $loaded = Get-NSCloudDriveSettings
            if ($null -ne $loaded -and $loaded -is [System.Collections.IDictionary] -and $loaded.Contains('AutoCheckUpdates') -and $null -ne $loaded['AutoCheckUpdates']) {
                return [bool]$loaded['AutoCheckUpdates']
            }
        } catch {
            # Fail closed if settings exist but cannot be read/parsed.
            return $false
        }
    }

    return $true
}

function Save-UpdateStateFile {
    param(
        [Parameter(Mandatory = $true)][string]$StatePath,
        [Parameter(Mandatory = $true)][System.Collections.IDictionary]$State
    )

    $stateDir = Split-Path -Parent $StatePath
    if (-not (Test-Path -LiteralPath $stateDir)) {
        [void](New-Item -ItemType Directory -Path $stateDir -Force)
    }
    $suffix = [Guid]::NewGuid().ToString('N')
    $tmpPath = "$StatePath.$suffix.tmp"
    $backupPath = "$StatePath.$suffix.bak"
    try {
        $json = $State | ConvertTo-Json -Depth 4 -Compress
        [System.IO.File]::WriteAllText($tmpPath, $json, [System.Text.UTF8Encoding]::new($false))
        if (Test-Path -LiteralPath $StatePath -PathType Leaf) {
            [System.IO.File]::Replace($tmpPath, $StatePath, $backupPath)
        } else {
            Move-Item -LiteralPath $tmpPath -Destination $StatePath -Force
        }
    } finally {
        if (Test-Path -LiteralPath $tmpPath -PathType Leaf) {
            Remove-Item -LiteralPath $tmpPath -Force -ErrorAction SilentlyContinue
        }
        if (Test-Path -LiteralPath $backupPath -PathType Leaf) {
            Remove-Item -LiteralPath $backupPath -Force -ErrorAction SilentlyContinue
        }
    }
}

function Write-UpdateProgressEvent {
    param(
        [string]$ProgressFile = '',
        [string]$Stage = 'connecting',
        [string]$Message = '',
        [string]$HostName = '',
        [int]$Attempt = 0,
        [int]$MaxRetries = 3,
        [int]$HttpStatus = 0,
        [int64]$BytesRead = 0,
        [int64]$TotalBytes = -1,
        [int]$Percent = -1,
        [double]$SpeedBytesPerSec = 0,
        [int]$EtaSec = -1,
        [int]$EntriesDone = 0,
        [int]$EntriesTotal = 0,
        [string]$Sha256Prefix = '',
        [double]$ElapsedSec = 0,
        [System.Collections.Generic.List[string]]$EventLog = $null,
        [string]$EventLine = ''
    )

    if ($null -ne $EventLog -and -not [string]::IsNullOrWhiteSpace($EventLine)) {
        $stamp = [DateTime]::Now.ToString('HH:mm:ss')
        [void]$EventLog.Add("$stamp  $EventLine")
        while ($EventLog.Count -gt 20) {
            $EventLog.RemoveAt(0)
        }
    }

    if ([string]::IsNullOrWhiteSpace($ProgressFile)) { return }
    try {
        $eventsArr = if ($null -ne $EventLog) { @($EventLog.ToArray()) } else { @() }
        $pObj = [ordered]@{
            Stage = $Stage
            Message = $Message
            Host = $HostName
            Attempt = $Attempt
            MaxRetries = $MaxRetries
            HttpStatus = $HttpStatus
            BytesRead = $BytesRead
            TotalBytes = $TotalBytes
            Percent = $Percent
            SpeedBytesPerSec = [Math]::Round($SpeedBytesPerSec, 0)
            EtaSec = $EtaSec
            EntriesDone = $EntriesDone
            EntriesTotal = $EntriesTotal
            Sha256Prefix = $Sha256Prefix
            ElapsedSec = [Math]::Round($ElapsedSec, 1)
            UpdatedUtc = [DateTime]::UtcNow.ToString('o')
            Events = $eventsArr
        }
        $json = $pObj | ConvertTo-Json -Depth 3 -Compress
        $tmp = $ProgressFile + '.tmp'
        [System.IO.File]::WriteAllText($tmp, $json, [System.Text.UTF8Encoding]::new($false))
        if ([System.IO.File]::Exists($ProgressFile)) {
            try { [System.IO.File]::Replace($tmp, $ProgressFile, $null) }
            catch { [System.IO.File]::Copy($tmp, $ProgressFile, $true); Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
        } else {
            [System.IO.File]::Move($tmp, $ProgressFile)
        }
    } catch { }
}

function Test-UpdateCancelled {
    param([string]$CancelFile = '')
    if ([string]::IsNullOrWhiteSpace($CancelFile)) { return $false }
    try { return (Test-Path -LiteralPath $CancelFile -PathType Leaf) } catch { return $false }
}

function Invoke-TrustedHttpsGet {
    param(
        [Parameter(Mandatory = $true)][string]$Url,
        [string]$Accept = '',
        [string]$UserAgent = 'NSCloudDrive/2.2.13',
        [int]$TimeoutSec = 15,
        [string]$OutFile = '',
        [string]$ProgressFile = '',
        [string]$StageName = 'package_download',
        [string]$CancelFile = '',
        [System.Collections.Generic.List[string]]$EventLog = $null,
        [DateTime]$StartedAtUtc = ([DateTime]::UtcNow),
        [int]$MaxRetries = 3
    )

    # Ensure TLS 1.2 is enabled even when invoked directly outside the compiled launcher.
    try {
        [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.ServicePointManager]::SecurityProtocol -bor [System.Net.SecurityProtocolType]::Tls12
    } catch { }

    $lastErr = $null
    $lastHttpStatus = 0
    for ($attempt = 1; $attempt -le [Math]::Max(1, $MaxRetries); $attempt++) {
        if (Test-UpdateCancelled -CancelFile $CancelFile) { throw 'cancelled' }
        $currentUrl = $Url
        $shouldRetry = $false
        for ($hop = 0; $hop -le 5; $hop++) {
            if (Test-UpdateCancelled -CancelFile $CancelFile) { throw 'cancelled' }
            if (-not (Test-TrustedUpdateUrl -Url $currentUrl)) {
                throw 'untrusted_redirect_url'
            }
            $hostName = ''
            try { $hostName = ([System.Uri]$currentUrl).Host } catch { }
            $elapsedNow = ([DateTime]::UtcNow - $StartedAtUtc).TotalSeconds
            if (-not [string]::IsNullOrWhiteSpace($ProgressFile)) {
                $stageLabel = if ($StageName -eq 'checksum_download') { 'checksum' } else { 'package' }
                Write-UpdateProgressEvent -ProgressFile $ProgressFile -Stage 'connecting' `
                    -Message "Connecting to $hostName ($stageLabel, attempt $attempt/$MaxRetries)..." `
                    -HostName $hostName -Attempt $attempt -MaxRetries $MaxRetries -ElapsedSec $elapsedNow `
                    -EventLog $EventLog -EventLine "Connecting to $hostName ($stageLabel, attempt $attempt/$MaxRetries)"
            }
            $req = [System.Net.HttpWebRequest]::Create($currentUrl)
            $req.Method = 'GET'
            $req.AllowAutoRedirect = $false
            $req.KeepAlive = $false
            $req.UserAgent = $UserAgent
            if (-not [string]::IsNullOrWhiteSpace($Accept)) { $req.Accept = $Accept }
            $req.Timeout = ($TimeoutSec * 1000)
            $req.ReadWriteTimeout = ($TimeoutSec * 1000)

            $resp = $null
            try {
                $resp = [System.Net.HttpWebResponse]$req.GetResponse()
                $code = [int]$resp.StatusCode
                $lastHttpStatus = $code
                if ($code -in @(301, 302, 303, 307, 308)) {
                    $loc = [string]$resp.Headers['Location']
                    if ([string]::IsNullOrWhiteSpace($loc)) { throw 'invalid_redirect' }
                    $resolved = [System.Uri]::new([System.Uri]$currentUrl, $loc).AbsoluteUri
                    $nextHost = ''
                    try { $nextHost = ([System.Uri]$resolved).Host } catch { }
                    if (-not [string]::IsNullOrWhiteSpace($ProgressFile)) {
                        Write-UpdateProgressEvent -ProgressFile $ProgressFile -Stage 'connecting' `
                            -Message "Redirected (HTTP $code) to $nextHost..." `
                            -HostName $nextHost -Attempt $attempt -MaxRetries $MaxRetries -HttpStatus $code `
                            -ElapsedSec ([DateTime]::UtcNow - $StartedAtUtc).TotalSeconds `
                            -EventLog $EventLog -EventLine "HTTP $code redirect -> $nextHost"
                    }
                    $resp.Close()
                    $resp = $null
                    $currentUrl = $resolved
                    continue
                }
                if ($code -in @(429, 500, 502, 503, 504) -and $attempt -lt $MaxRetries) {
                    $shouldRetry = $true
                    $lastErr = [System.InvalidOperationException]::new("http_$code from $hostName")
                    break
                }
                if ($code -lt 200 -or $code -ge 300) {
                    throw "http_$code"
                }
                if (-not [string]::IsNullOrWhiteSpace($OutFile)) {
                    $totalBytes = [int64]$resp.ContentLength
                    $bytesReadTotal = [int64]0
                    $sw = [System.Diagnostics.Stopwatch]::StartNew()
                    $lastWriteMs = [int64]-250
                    $sizeDesc = if ($totalBytes -gt 0) { "$([Math]::Round($totalBytes / 1MB, 2)) MB" } else { 'size pending' }
                    if (-not [string]::IsNullOrWhiteSpace($ProgressFile)) {
                        Write-UpdateProgressEvent -ProgressFile $ProgressFile -Stage $StageName `
                            -Message "Connected to $hostName (HTTP $code, $sizeDesc)..." `
                            -HostName $hostName -Attempt $attempt -MaxRetries $MaxRetries -HttpStatus $code `
                            -BytesRead 0 -TotalBytes $totalBytes -Percent $(if ($totalBytes -gt 0) { 0 } else { -1 }) `
                            -ElapsedSec ([DateTime]::UtcNow - $StartedAtUtc).TotalSeconds `
                            -EventLog $EventLog -EventLine "Connected to $hostName (HTTP $code, $sizeDesc)"
                    }
                    $buf = New-Object byte[] 65536
                    $inStream = $resp.GetResponseStream()
                    $fs = [System.IO.File]::Open($OutFile, [System.IO.FileMode]::Create, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
                    try {
                        while ($true) {
                            if (Test-UpdateCancelled -CancelFile $CancelFile) { throw 'cancelled' }
                            $n = $inStream.Read($buf, 0, $buf.Length)
                            if ($n -le 0) { break }
                            $fs.Write($buf, 0, $n)
                            $bytesReadTotal += $n
                            $elMs = $sw.ElapsedMilliseconds
                            if (-not [string]::IsNullOrWhiteSpace($ProgressFile) -and (($elMs - $lastWriteMs) -ge 200 -or ($totalBytes -gt 0 -and $bytesReadTotal -ge $totalBytes))) {
                                $lastWriteMs = $elMs
                                $pct = if ($totalBytes -gt 0) { [Math]::Min(100, [int][Math]::Floor(($bytesReadTotal * 100.0) / $totalBytes)) } else { -1 }
                                $speed = if ($sw.Elapsed.TotalSeconds -gt 0.05) { $bytesReadTotal / $sw.Elapsed.TotalSeconds } else { 0 }
                                $eta = if ($totalBytes -gt 0 -and $speed -gt 1) { [int][Math]::Max(0, [Math]::Round(($totalBytes - $bytesReadTotal) / $speed)) } else { -1 }
                                $mbRead = [Math]::Round($bytesReadTotal / 1MB, 2)
                                $speedMb = [Math]::Round($speed / 1MB, 2)
                                $msgText = if ($StageName -eq 'checksum_download') {
                                    "Downloading checksum sidecar ($bytesReadTotal B) from $hostName..."
                                } elseif ($totalBytes -gt 0 -and $pct -ge 0) {
                                    $mbTot = [Math]::Round($totalBytes / 1MB, 2)
                                    $etaTxt = if ($eta -ge 0) { " | ETA ${eta}s" } else { '' }
                                    "Downloading package: $mbRead / $mbTot MB ($pct%) | $speedMb MB/s$etaTxt"
                                } else {
                                    "Downloading package: $mbRead MB | $speedMb MB/s"
                                }
                                $doneLine = if ($totalBytes -gt 0 -and $bytesReadTotal -ge $totalBytes) {
                                    "Downloaded $mbRead MB from $hostName in $([Math]::Round($sw.Elapsed.TotalSeconds, 1))s ($speedMb MB/s)"
                                } else { '' }
                                Write-UpdateProgressEvent -ProgressFile $ProgressFile -Stage $StageName `
                                    -Message $msgText -HostName $hostName -Attempt $attempt -MaxRetries $MaxRetries -HttpStatus $code `
                                    -BytesRead $bytesReadTotal -TotalBytes $totalBytes -Percent $pct `
                                    -SpeedBytesPerSec $speed -EtaSec $eta `
                                    -ElapsedSec ([DateTime]::UtcNow - $StartedAtUtc).TotalSeconds `
                                    -EventLog $EventLog -EventLine $doneLine
                            }
                        }
                        if ($totalBytes -gt 0 -and $bytesReadTotal -ne $totalBytes) {
                            throw 'incomplete_download'
                        }
                    } finally {
                        $fs.Dispose()
                        if ($null -ne $inStream) { $inStream.Dispose() }
                    }
                    return $OutFile
                }
                $sr = [System.IO.StreamReader]::new($resp.GetResponseStream(), [System.Text.Encoding]::UTF8)
                try {
                    return $sr.ReadToEnd()
                } finally {
                    $sr.Dispose()
                }
            } catch [System.Net.WebException] {
                if ($_.Exception.Response) {
                    $errResp = [System.Net.HttpWebResponse]$_.Exception.Response
                    $code = [int]$errResp.StatusCode
                    $lastHttpStatus = $code
                    if ($code -in @(301, 302, 303, 307, 308)) {
                        $loc = [string]$errResp.Headers['Location']
                        $resolved = if (-not [string]::IsNullOrWhiteSpace($loc)) { [System.Uri]::new([System.Uri]$currentUrl, $loc).AbsoluteUri } else { '' }
                        $errResp.Close()
                        if ([string]::IsNullOrWhiteSpace($resolved)) { throw 'invalid_redirect' }
                        $currentUrl = $resolved
                        continue
                    }
                    $errResp.Close()
                    if ($code -in @(429, 500, 502, 503, 504) -and $attempt -lt $MaxRetries) {
                        $lastErr = $_.Exception
                        $shouldRetry = $true
                        break
                    }
                    throw
                }
                $lastErr = $_.Exception
                if ($attempt -lt $MaxRetries) {
                    $shouldRetry = $true
                    break
                }
                throw
            } catch {
                $lastErr = $_.Exception
                if ($_.Exception.Message -eq 'cancelled' -or $_.Exception.Message -eq 'untrusted_redirect_url' -or $_.Exception.Message -eq 'invalid_redirect' -or $_.Exception.Message -match '^http_') {
                    throw
                }
                if ($attempt -lt $MaxRetries) {
                    $shouldRetry = $true
                    break
                }
                throw
            } finally {
                if ($null -ne $resp) { try { $resp.Close() } catch { } }
            }
        }
        if ($shouldRetry -and $attempt -lt $MaxRetries) {
            $delayMs = 400 * $attempt * $attempt
            if (-not [string]::IsNullOrWhiteSpace($ProgressFile)) {
                $errBrief = if ($lastErr) { $lastErr.Message } else { "HTTP $lastHttpStatus" }
                Write-UpdateProgressEvent -ProgressFile $ProgressFile -Stage 'retrying' `
                    -Message "Retrying connection (attempt $($attempt + 1)/$MaxRetries) after: $errBrief" `
                    -Attempt $attempt -MaxRetries $MaxRetries -HttpStatus $lastHttpStatus `
                    -ElapsedSec ([DateTime]::UtcNow - $StartedAtUtc).TotalSeconds `
                    -EventLog $EventLog -EventLine "Retry scheduled in ${delayMs}ms ($errBrief)"
            }
            Start-Sleep -Milliseconds $delayMs
            continue
        }
        break
    }
    if ($null -ne $lastErr) { throw $lastErr }
    throw 'too_many_redirects'
}

function Get-CachedUpdateStatus {
    [CmdletBinding()]
    param(
        [string]$CurrentVersion = '',
        [string]$StateDirectoryOverride = ''
    )

    $curVer = if ([string]::IsNullOrWhiteSpace($CurrentVersion)) { Get-NSCloudDriveCurrentVersion } else { $CurrentVersion.Trim().TrimStart('v', 'V') }
    $statePath = Get-UpdateStatePath -StateDirectoryOverride $StateDirectoryOverride
    if (-not (Test-Path -LiteralPath $statePath -PathType Leaf)) {
        return [ordered]@{
            HasData = $false
            UpdateAvailable = $false
            CurrentVersion = $curVer
            LatestVersion = ''
            ReleaseUrl = "$script:UpdateRepoHtmlUrl/releases/latest"
            AssetName = ''
            AssetUrl = ''
            Sha256Url = ''
            LastCheckUtc = ''
            LastNotifiedVersion = ''
            NotesPreview = ''
        }
    }

    try {
        $st = (Get-Content -LiteralPath $statePath -Raw -ErrorAction Stop) | ConvertFrom-Json
        $latestVer = if ($st.PSObject.Properties['LatestVersion']) { [string]$st.LatestVersion } else { '' }
        $isNewer = (-not [string]::IsNullOrWhiteSpace($latestVer)) -and ((Compare-AppVersions -CandidateVersion $latestVer -CurrentVersion $curVer) -gt 0)
        $relUrl = if ($st.PSObject.Properties['ReleaseUrl'] -and (Test-TrustedUpdateUrl ([string]$st.ReleaseUrl))) { [string]$st.ReleaseUrl } else { "$script:UpdateRepoHtmlUrl/releases/latest" }
        $assetUrl = if ($st.PSObject.Properties['AssetUrl'] -and (Test-TrustedUpdateUrl ([string]$st.AssetUrl))) { [string]$st.AssetUrl } else { '' }
        $shaUrl = if ($st.PSObject.Properties['Sha256Url'] -and (Test-TrustedUpdateUrl ([string]$st.Sha256Url))) { [string]$st.Sha256Url } else { '' }
        return [ordered]@{
            HasData = $true
            UpdateAvailable = [bool]$isNewer
            CurrentVersion = $curVer
            LatestVersion = $latestVer
            ReleaseUrl = $relUrl
            AssetName = if ($st.PSObject.Properties['AssetName']) { [string]$st.AssetName } else { '' }
            AssetUrl = $assetUrl
            Sha256Url = $shaUrl
            LastCheckUtc = if ($st.PSObject.Properties['LastCheckUtc']) { [string]$st.LastCheckUtc } else { '' }
            LastNotifiedVersion = if ($st.PSObject.Properties['LastNotifiedVersion']) { [string]$st.LastNotifiedVersion } else { '' }
            NotesPreview = if ($st.PSObject.Properties['NotesPreview']) { [string]$st.NotesPreview } else { '' }
            AssetSizeBytes = if ($st.PSObject.Properties['AssetSizeBytes']) { [int64]$st.AssetSizeBytes } else { [int64]0 }
            PublishedAt = if ($st.PSObject.Properties['PublishedAt']) { [string]$st.PublishedAt } else { '' }
            LastCheckDurationMs = if ($st.PSObject.Properties['LastCheckDurationMs']) { [int]$st.LastCheckDurationMs } else { -1 }
            LastError = if ($st.PSObject.Properties['LastError']) { [string]$st.LastError } else { '' }
        }
    } catch {
        return [ordered]@{
            HasData = $false
            UpdateAvailable = $false
            CurrentVersion = $curVer
            LatestVersion = ''
            ReleaseUrl = "$script:UpdateRepoHtmlUrl/releases/latest"
            AssetName = ''
            AssetUrl = ''
            Sha256Url = ''
            LastCheckUtc = ''
            LastNotifiedVersion = ''
            NotesPreview = ''
            AssetSizeBytes = [int64]0
            PublishedAt = ''
            LastCheckDurationMs = -1
            LastError = ''
        }
    }
}

function Invoke-ReleaseUpdateCheck {
    [CmdletBinding()]
    param(
        [object]$Settings = $null,
        [string]$CurrentVersion = '',
        [string]$Platform = '',
        [string]$StateDirectoryOverride = '',
        [switch]$Force,
        [scriptblock]$Transport = $null
    )

    $curVer = if ([string]::IsNullOrWhiteSpace($CurrentVersion)) { Get-NSCloudDriveCurrentVersion } else { $CurrentVersion.Trim().TrimStart('v', 'V') }
    $plat = if ([string]::IsNullOrWhiteSpace($Platform)) { Get-UpdatePlatform } else { $Platform.Trim().ToLowerInvariant() }
    $statePath = Get-UpdateStatePath -StateDirectoryOverride $StateDirectoryOverride

    if ((-not $Force) -and (-not (Test-UpdateCheckEnabled -Settings $Settings))) {
        return [ordered]@{ Checked = $false; UpdateAvailable = $false; Reason = 'disabled'; CurrentVersion = $curVer; LatestVersion = '' }
    }

    $cached = Get-CachedUpdateStatus -CurrentVersion $curVer -StateDirectoryOverride $StateDirectoryOverride
    if ((-not $Force) -and $cached.HasData -and (-not [string]::IsNullOrWhiteSpace($cached.LastCheckUtc))) {
        $parsed = [DateTime]::MinValue
        if ([DateTime]::TryParse($cached.LastCheckUtc, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::AdjustToUniversal -bor [System.Globalization.DateTimeStyles]::AssumeUniversal, [ref]$parsed)) {
            if (([DateTime]::UtcNow - $parsed).TotalHours -lt $script:UpdateCheckMinIntervalHours) {
                return [ordered]@{
                    Checked = $false
                    UpdateAvailable = [bool]$cached.UpdateAvailable
                    Reason = 'cooldown'
                    CurrentVersion = $curVer
                    LatestVersion = $cached.LatestVersion
                    ReleaseUrl = $cached.ReleaseUrl
                    AssetName = $cached.AssetName
                    AssetUrl = $cached.AssetUrl
                    Sha256Url = $cached.Sha256Url
                    NotesPreview = $cached.NotesPreview
                }
            }
        }
    }

    $checkSw = [System.Diagnostics.Stopwatch]::StartNew()
    $release = $null
    try {
        if ($null -ne $Transport) {
            $raw = & $Transport $script:UpdateLatestApiUrl
            if ($raw -is [string]) {
                $release = $raw | ConvertFrom-Json
            } else {
                $release = $raw
            }
        } else {
            $rawJson = Invoke-TrustedHttpsGet -Url $script:UpdateLatestApiUrl -Accept 'application/vnd.github+json' -UserAgent "NSCloudDrive/$curVer" -TimeoutSec 8
            $release = $rawJson | ConvertFrom-Json
        }
    } catch {
        $checkSw.Stop()
        return [ordered]@{
            Checked = $false
            UpdateAvailable = [bool]$cached.UpdateAvailable
            Reason = 'network_error'
            ErrorDetail = [string]$_.Exception.Message
            DurationMs = [int]$checkSw.ElapsedMilliseconds
            CurrentVersion = $curVer
            LatestVersion = $cached.LatestVersion
            ReleaseUrl = $cached.ReleaseUrl
            AssetSizeBytes = [int64]$cached.AssetSizeBytes
            PublishedAt = $cached.PublishedAt
        }
    }
    $checkSw.Stop()

    if ($null -eq $release -or -not $release.PSObject.Properties['tag_name'] -or [string]::IsNullOrWhiteSpace([string]$release.tag_name)) {
        return [ordered]@{ Checked = $false; UpdateAvailable = $false; Reason = 'invalid_response'; CurrentVersion = $curVer; LatestVersion = '' }
    }

    $isDraft = ($release.PSObject.Properties['draft'] -and [bool]$release.draft)
    $isPre = ($release.PSObject.Properties['prerelease'] -and [bool]$release.prerelease)
    if ($isDraft -or $isPre) {
        return [ordered]@{ Checked = $true; UpdateAvailable = $false; Reason = 'skipped_prerelease'; CurrentVersion = $curVer; LatestVersion = '' }
    }

    $latestTag = ([string]$release.tag_name).Trim()
    $parsedLatest = ConvertTo-NormalizedSemVer -VersionText $latestTag
    if ($null -eq $parsedLatest) {
        return [ordered]@{ Checked = $false; UpdateAvailable = $false; Reason = 'invalid_version'; CurrentVersion = $curVer; LatestVersion = $latestTag }
    }

    $latestVer = $parsedLatest.Normalized
    $relUrl = if ($release.PSObject.Properties['html_url'] -and (Test-TrustedUpdateUrl ([string]$release.html_url))) {
        [string]$release.html_url
    } else {
        "$script:UpdateRepoHtmlUrl/releases/latest"
    }

    $assetPattern = if ($plat -eq 'linux') { 'Linux-x64\.tar\.gz$' } else { 'Windows-x64\.zip$' }
    $assetName = ''
    $assetUrl = ''
    $assetSizeBytes = [int64]0
    $shaUrl = ''
    if ($release.PSObject.Properties['assets'] -and $release.assets) {
        $assetArr = @($release.assets)
        foreach ($a in $assetArr) {
            if ($a -and $a.PSObject.Properties['name'] -and $a.PSObject.Properties['browser_download_url']) {
                $n = [string]$a.name
                $u = [string]$a.browser_download_url
                if ($n -match $assetPattern -and (Test-TrustedUpdateUrl $u)) {
                    $assetName = $n
                    $assetUrl = $u
                    if ($a.PSObject.Properties['size'] -and $null -ne $a.size) {
                        $assetSizeBytes = [int64]$a.size
                    }
                    break
                }
            }
        }
        if (-not [string]::IsNullOrEmpty($assetName)) {
            $shaExpectedName = "$assetName.sha256"
            foreach ($a in $assetArr) {
                if ($a -and $a.PSObject.Properties['name'] -and $a.PSObject.Properties['browser_download_url']) {
                    if ([string]::Equals([string]$a.name, $shaExpectedName, [System.StringComparison]::OrdinalIgnoreCase)) {
                        $su = [string]$a.browser_download_url
                        if (Test-TrustedUpdateUrl $su) { $shaUrl = $su }
                        break
                    }
                }
            }
        }
    }

    $notes = ''
    if ($release.PSObject.Properties['body'] -and -not [string]::IsNullOrWhiteSpace([string]$release.body)) {
        $rawNotes = ([string]$release.body -replace '\r\n', "`n").Trim()
        if ($rawNotes.Length -gt 500) { $notes = $rawNotes.Substring(0, 500) + '...' } else { $notes = $rawNotes }
    }

    $publishedAt = if ($release.PSObject.Properties['published_at']) { [string]$release.published_at } else { '' }
    $isNewer = (Compare-AppVersions -CandidateVersion $latestVer -CurrentVersion $curVer) -gt 0
    $nowIso = [DateTime]::UtcNow.ToString('o')
    $nextState = [ordered]@{
        LatestVersion = $latestVer
        ReleaseUrl = $relUrl
        AssetName = $assetName
        AssetUrl = $assetUrl
        AssetSizeBytes = $assetSizeBytes
        PublishedAt = $publishedAt
        Sha256Url = $shaUrl
        LastCheckUtc = $nowIso
        LastCheckDurationMs = [int]$checkSw.ElapsedMilliseconds
        LastNotifiedVersion = if ($cached.LastNotifiedVersion) { $cached.LastNotifiedVersion } else { '' }
        NotesPreview = $notes
        LastError = ''
    }
    try { Save-UpdateStateFile -StatePath $statePath -State $nextState } catch { }

    return [ordered]@{
        Checked = $true
        UpdateAvailable = [bool]$isNewer
        Reason = if ($isNewer) { 'update_available' } else { 'up_to_date' }
        CurrentVersion = $curVer
        LatestVersion = $latestVer
        ReleaseUrl = $relUrl
        AssetName = $assetName
        AssetUrl = $assetUrl
        AssetSizeBytes = $assetSizeBytes
        PublishedAt = $publishedAt
        Sha256Url = $shaUrl
        NotesPreview = $notes
        LastCheckUtc = $nowIso
        DurationMs = [int]$checkSw.ElapsedMilliseconds
        CheckedHost = 'api.github.com'
    }
}

function ConvertFrom-Sha256Sidecar {
    param([string]$SidecarText)

    if ([string]::IsNullOrWhiteSpace($SidecarText)) { return '' }
    $line = ($SidecarText -split "`r?`n" | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -First 1)
    if ($line -match '^\s*([0-9a-fA-F]{64})\b') {
        return $Matches[1].ToLowerInvariant()
    }
    return ''
}

function Test-ZipEntrySafe {
    param(
        [Parameter(Mandatory = $true)][string]$EntryFullName,
        [Parameter(Mandatory = $true)][string]$DestinationRoot
    )

    if ([string]::IsNullOrWhiteSpace($EntryFullName)) { return $false }
    if ($EntryFullName.StartsWith('/') -or $EntryFullName.StartsWith('\') -or $EntryFullName -match '^[A-Za-z]:') {
        return $false
    }
    $rootFull = [System.IO.Path]::GetFullPath($DestinationRoot).TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar
    $targetFull = [System.IO.Path]::GetFullPath((Join-Path $DestinationRoot $EntryFullName))
    return $targetFull.StartsWith($rootFull, [System.StringComparison]::OrdinalIgnoreCase)
}

function Install-VerifiedWindowsUpdate {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Version,
        [Parameter(Mandatory = $true)][string]$AssetUrl,
        [Parameter(Mandatory = $true)][string]$Sha256Url,
        [string]$InstallDirectory = '',
        [string]$StagingRootOverride = '',
        [int[]]$WaitProcessIds = @(),
        [string]$ProgressFile = '',
        [string]$CancelFile = '',
        [switch]$SkipRelaunch,
        [scriptblock]$DownloadTransport = $null
    )

    $updSw = [System.Diagnostics.Stopwatch]::StartNew()
    $updStartUtc = [DateTime]::UtcNow
    $eventLog = [System.Collections.Generic.List[string]]::new()
    $extractedEntries = 0
    $bytesDownloaded = [int64]0
    $stageCurrent = 'init'

    $parsedVer = ConvertTo-NormalizedSemVer -VersionText $Version
    if ($null -eq $parsedVer) {
        return [ordered]@{ Ok = $false; Reason = 'invalid_version' }
    }
    if (-not (Test-TrustedUpdateUrl -Url $AssetUrl)) {
        return [ordered]@{ Ok = $false; Reason = 'untrusted_asset_url' }
    }
    if (-not (Test-TrustedUpdateUrl -Url $Sha256Url)) {
        return [ordered]@{ Ok = $false; Reason = 'untrusted_checksum_url' }
    }

    $installDir = if ([string]::IsNullOrWhiteSpace($InstallDirectory)) {
        Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
    } else {
        $InstallDirectory
    }
    $stagingBase = if ([string]::IsNullOrWhiteSpace($StagingRootOverride)) {
        $localApp = if ($env:LOCALAPPDATA) { $env:LOCALAPPDATA } else { [System.Environment]::GetFolderPath([System.Environment+SpecialFolder]::LocalApplicationData) }
        Join-Path (Join-Path $localApp 'NSCloudDrive') 'updates'
    } else {
        $StagingRootOverride
    }

    $stageDir = Join-Path $stagingBase ("v" + $parsedVer.Normalized)
    $zipPath = Join-Path $stageDir 'package.zip'
    $shaPath = Join-Path $stageDir 'package.zip.sha256'
    $extractDir = Join-Path $stageDir 'extracted'

    try {
        if (Test-Path -LiteralPath $stageDir) {
            Remove-Item -LiteralPath $stageDir -Recurse -Force -ErrorAction Stop
        }
        [void](New-Item -ItemType Directory -Path $extractDir -Force)

        $stageCurrent = 'checksum_download'
        Write-UpdateProgressEvent -ProgressFile $ProgressFile -Stage 'checksum_download' `
            -Message "Downloading SHA-256 checksum for v$($parsedVer.Normalized)..." `
            -HostName 'github.com' -ElapsedSec $updSw.Elapsed.TotalSeconds `
            -EventLog $eventLog -EventLine "Starting update staging for v$($parsedVer.Normalized)"

        if ($null -ne $DownloadTransport) {
            & $DownloadTransport $Sha256Url $shaPath
            $stageCurrent = 'package_download'
            & $DownloadTransport $AssetUrl $zipPath
        } else {
            $origProg = $ProgressPreference
            try {
                $ProgressPreference = 'SilentlyContinue'
                $null = Invoke-TrustedHttpsGet -Url $Sha256Url -UserAgent "NSCloudDrive-Updater/$($parsedVer.Normalized)" -TimeoutSec 20 -OutFile $shaPath -ProgressFile $ProgressFile -StageName 'checksum_download' -CancelFile $CancelFile -EventLog $eventLog -StartedAtUtc $updStartUtc -MaxRetries 3
                $stageCurrent = 'package_download'
                $null = Invoke-TrustedHttpsGet -Url $AssetUrl -UserAgent "NSCloudDrive-Updater/$($parsedVer.Normalized)" -TimeoutSec 30 -OutFile $zipPath -ProgressFile $ProgressFile -StageName 'package_download' -CancelFile $CancelFile -EventLog $eventLog -StartedAtUtc $updStartUtc -MaxRetries 3
            } finally {
                $ProgressPreference = $origProg
            }
        }

        if (Test-UpdateCancelled -CancelFile $CancelFile) { throw 'cancelled' }

        if (-not (Test-Path -LiteralPath $shaPath -PathType Leaf) -or -not (Test-Path -LiteralPath $zipPath -PathType Leaf)) {
            throw 'missing_download'
        }
        $bytesDownloaded = [int64](Get-Item -LiteralPath $zipPath).Length

        $stageCurrent = 'verifying_sha256'
        Write-UpdateProgressEvent -ProgressFile $ProgressFile -Stage 'verifying_sha256' `
            -Message "Verifying SHA-256 integrity of $([Math]::Round($bytesDownloaded / 1MB, 2)) MB package..." `
            -BytesRead $bytesDownloaded -TotalBytes $bytesDownloaded -Percent 100 `
            -ElapsedSec $updSw.Elapsed.TotalSeconds `
            -EventLog $eventLog -EventLine "Verifying SHA-256 checksum ($([Math]::Round($bytesDownloaded / 1MB, 2)) MB)"

        $expectedSha = ConvertFrom-Sha256Sidecar -SidecarText (Get-Content -LiteralPath $shaPath -Raw -ErrorAction Stop)
        if ([string]::IsNullOrEmpty($expectedSha)) {
            Remove-Item -LiteralPath $stageDir -Recurse -Force -ErrorAction SilentlyContinue
            return [ordered]@{ Ok = $false; Reason = 'missing_sha256'; Stage = $stageCurrent; ErrorDetail = 'Checksum sidecar file was empty or malformed.'; Events = @($eventLog.ToArray()) }
        }

        $actualSha = (Get-FileHash -LiteralPath $zipPath -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($actualSha -ne $expectedSha) {
            Remove-Item -LiteralPath $stageDir -Recurse -Force -ErrorAction SilentlyContinue
            return [ordered]@{
                Ok = $false
                Reason = 'sha256_mismatch'
                Stage = $stageCurrent
                ExpectedSha256 = $expectedSha
                ActualSha256 = $actualSha
                ErrorDetail = "Expected $($expectedSha.Substring(0, 12))..., got $($actualSha.Substring(0, 12))..."
                Events = @($eventLog.ToArray())
            }
        }

        $shaPrefix = $actualSha.Substring(0, 12)
        $stageCurrent = 'extracting'
        Write-UpdateProgressEvent -ProgressFile $ProgressFile -Stage 'extracting' `
            -Message "SHA-256 verified ($shaPrefix...). Opening archive..." `
            -BytesRead $bytesDownloaded -TotalBytes $bytesDownloaded -Percent 100 -Sha256Prefix $shaPrefix `
            -ElapsedSec $updSw.Elapsed.TotalSeconds `
            -EventLog $eventLog -EventLine "SHA-256 verified ($shaPrefix...)"

        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $archive = [System.IO.Compression.ZipFile]::OpenRead($zipPath)
        try {
            $totalEntries = $archive.Entries.Count
            $lastExtractMs = [int64]-250
            $extractSw = [System.Diagnostics.Stopwatch]::StartNew()
            foreach ($entry in $archive.Entries) {
                if (Test-UpdateCancelled -CancelFile $CancelFile) { throw 'cancelled' }
                if (-not (Test-ZipEntrySafe -EntryFullName $entry.FullName -DestinationRoot $extractDir)) {
                    throw "unsafe_zip_entry"
                }
                if ([string]::IsNullOrEmpty($entry.Name)) {
                    $dirTarget = [System.IO.Path]::GetFullPath((Join-Path $extractDir $entry.FullName))
                    if (-not (Test-Path -LiteralPath $dirTarget)) {
                        [void](New-Item -ItemType Directory -Path $dirTarget -Force)
                    }
                    $extractedEntries++
                    continue
                }
                $destPath = [System.IO.Path]::GetFullPath((Join-Path $extractDir $entry.FullName))
                $destParent = Split-Path -Parent $destPath
                if (-not (Test-Path -LiteralPath $destParent)) {
                    [void](New-Item -ItemType Directory -Path $destParent -Force)
                }
                [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $destPath, $true)
                $extractedEntries++
                if (-not [string]::IsNullOrWhiteSpace($ProgressFile) -and (($extractSw.ElapsedMilliseconds - $lastExtractMs) -ge 200 -or $extractedEntries -ge $totalEntries)) {
                    $lastExtractMs = $extractSw.ElapsedMilliseconds
                    $ePct = if ($totalEntries -gt 0) { [Math]::Min(100, [int][Math]::Floor(($extractedEntries * 100.0) / $totalEntries)) } else { 100 }
                    $doneMsg = if ($extractedEntries -ge $totalEntries) { "Extracted $extractedEntries files cleanly" } else { '' }
                    Write-UpdateProgressEvent -ProgressFile $ProgressFile -Stage 'extracting' `
                        -Message "Extracting files: $extractedEntries / $totalEntries ($ePct%)..." `
                        -BytesRead $bytesDownloaded -TotalBytes $bytesDownloaded -Percent $ePct `
                        -EntriesDone $extractedEntries -EntriesTotal $totalEntries -Sha256Prefix $shaPrefix `
                        -ElapsedSec $updSw.Elapsed.TotalSeconds `
                        -EventLog $eventLog -EventLine $doneMsg
                }
            }
        } finally {
            $archive.Dispose()
        }

        # Handle archives wrapped in a single top-level folder (e.g., NSCloudDrive-v2.1.3-Windows-x64/).
        $payloadRoot = $extractDir
        if (-not (Test-Path -LiteralPath (Join-Path $payloadRoot 'NSCloudDrive.exe') -PathType Leaf)) {
            $subDirs = @(Get-ChildItem -LiteralPath $extractDir -Directory -ErrorAction SilentlyContinue)
            if ($subDirs.Count -eq 1 -and (Test-Path -LiteralPath (Join-Path $subDirs[0].FullName 'NSCloudDrive.exe') -PathType Leaf)) {
                $payloadRoot = $subDirs[0].FullName
            } else {
                Remove-Item -LiteralPath $stageDir -Recurse -Force -ErrorAction SilentlyContinue
                return [ordered]@{ Ok = $false; Reason = 'missing_executable' }
            }
        }

        $manifestPath = Join-Path $stageDir 'apply-update.json'
        $updaterScriptPath = Join-Path $stageDir 'apply-update.ps1'
        $logPath = Join-Path $stagingBase 'last-update.log'
        $cleanWaitPids = @($WaitProcessIds | Where-Object { $_ -gt 0 })
        $manifest = [ordered]@{
            PayloadDir = $payloadRoot
            InstallDir = $installDir
            StageDir = $stageDir
            LogPath = $logPath
            WaitPids = $cleanWaitPids
            SkipRelaunch = [bool]$SkipRelaunch
        }
        [System.IO.File]::WriteAllText($manifestPath, ($manifest | ConvertTo-Json -Depth 4), [System.Text.UTF8Encoding]::new($false))

        # Static updater script reads all paths from adjacent JSON manifest (avoids quote/Unicode escaping bugs).
        # Logs immediately on start, stops stale install-dir executables if needed, uses atomic rename-aside
        # for locked .exe/.dll binaries, cleans up older staging folders, and logs relaunch outcome.
        $scriptBody = @'
$ErrorActionPreference = 'Stop'
$manifestPath = Join-Path $PSScriptRoot 'apply-update.json'
$fallbackLog = Join-Path (Split-Path -Parent $PSScriptRoot) 'last-update.log'

function Write-UpdateLog([string]$Msg) {
    $target = if ($script:LogPath) { $script:LogPath } else { $fallbackLog }
    try {
        $dir = Split-Path -Parent $target
        if ($dir -and -not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Path $dir -Force) }
        Add-Content -LiteralPath $target -Value ("{0} [PID={1}] {2}" -f [DateTime]::UtcNow.ToString('o'), $PID, $Msg) -Encoding UTF8 -ErrorAction SilentlyContinue
    } catch { }
}

function Copy-FileAtomicReplace([string]$Src, [string]$Dst) {
    $dstDir = Split-Path -Parent $Dst
    if ($dstDir -and -not (Test-Path -LiteralPath $dstDir)) {
        [void](New-Item -ItemType Directory -Path $dstDir -Force)
    }
    $tries = 0
    $isBinary = ($Dst -match '\.(exe|dll)$')
    while ($tries -lt 8) {
        $tries++
        try {
            Copy-Item -LiteralPath $Src -Destination $Dst -Force -ErrorAction Stop
            return
        } catch {
            if ($isBinary -and (Test-Path -LiteralPath $Dst -PathType Leaf)) {
                try {
                    $aside = $Dst + '.old.' + [Guid]::NewGuid().ToString('N').Substring(0, 8)
                    Move-Item -LiteralPath $Dst -Destination $aside -Force -ErrorAction Stop
                    Copy-Item -LiteralPath $Src -Destination $Dst -Force -ErrorAction Stop
                    try { Remove-Item -LiteralPath $aside -Force -ErrorAction SilentlyContinue } catch { }
                    return
                } catch {
                    if ($tries -ge 8) { throw }
                }
            } elseif ($tries -ge 8) {
                throw
            }
            Start-Sleep -Milliseconds 400
        }
    }
}

$script:LogPath = $fallbackLog
Write-UpdateLog "Updater script started from $PSScriptRoot"

try {
    if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
        throw "Manifest missing: $manifestPath"
    }
    $m = (Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8) | ConvertFrom-Json
    $payloadDir = [string]$m.PayloadDir
    $installDir = [string]$m.InstallDir
    $stageDir = [string]$m.StageDir
    if ($m.LogPath) { $script:LogPath = [string]$m.LogPath }
    $waitPids = @($m.WaitPids | Where-Object { $_ -and [int]$_ -gt 0 } | ForEach-Object { [int]$_ })
    $skipRelaunch = [bool]$m.SkipRelaunch

    Write-UpdateLog "Target installDir='$installDir' payloadDir='$payloadDir' waitPids=[$($waitPids -join ',')] skipRelaunch=$skipRelaunch"

    # 1. Wait gracefully for explicit wait PIDs (up to 15s total each, then continue).
    foreach ($wpid in $waitPids) {
        $deadline = (Get-Date).AddSeconds(15)
        while ((Get-Date) -lt $deadline) {
            $p = Get-Process -Id $wpid -ErrorAction SilentlyContinue
            if (-not $p) { break }
            Start-Sleep -Milliseconds 250
        }
        if (Get-Process -Id $wpid -ErrorAction SilentlyContinue) {
            Write-UpdateLog "Wait PID $wpid still alive after 15s"
        }
    }

    # 2. If any NSCloudDrive.exe / bridge executable is still running directly from $installDir, stop it cleanly.
    if (-not [string]::IsNullOrWhiteSpace($installDir)) {
        $installNorm = [System.IO.Path]::GetFullPath($installDir).TrimEnd('\') + '\'
        try {
            $liveTargets = @(Get-CimInstance Win32_Process -Filter "Name='NSCloudDrive.exe' OR Name='NSCloudDrive.TeraBoxBridge.exe'" -ErrorAction SilentlyContinue | Where-Object {
                $_.ProcessId -ne $PID -and $_.ExecutablePath -and ([System.IO.Path]::GetFullPath($_.ExecutablePath)).StartsWith($installNorm, [System.StringComparison]::OrdinalIgnoreCase)
            })
            foreach ($procInfo in $liveTargets) {
                $tid = [int]$procInfo.ProcessId
                Write-UpdateLog "Stopping lingering install-dir process PID=$tid ($($procInfo.Name))"
                try { Stop-Process -Id $tid -Force -ErrorAction SilentlyContinue } catch { }
            }
            if ($liveTargets.Count -gt 0) {
                Start-Sleep -Milliseconds 600
            }
        } catch {
            Write-UpdateLog ("Warning scanning lingering processes: " + $_.Exception.Message)
        }
    }

    Start-Sleep -Milliseconds 300
    if (-not (Test-Path -LiteralPath $installDir)) { [void](New-Item -ItemType Directory -Path $installDir -Force) }
    $srcFull = [System.IO.Path]::GetFullPath($payloadDir).TrimEnd('\') + '\'
    $files = @(Get-ChildItem -LiteralPath $payloadDir -Recurse -File)
    Write-UpdateLog "Copying $($files.Count) file(s) into $installDir"
    $copiedCount = 0
    foreach ($f in $files) {
        $rel = $f.FullName.Substring($srcFull.Length)
        $dst = Join-Path $installDir $rel
        Copy-FileAtomicReplace -Src $f.FullName -Dst $dst
        $copiedCount++
    }
    Write-UpdateLog "Update applied cleanly ($copiedCount files) to $installDir"

    # Clean up leftover *.old.* binary rename backups from previous updates (best-effort).
    try {
        Get-ChildItem -LiteralPath $installDir -Filter '*.old.*' -File -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
    } catch { }

    if (-not $skipRelaunch) {
        $exe = Join-Path $installDir 'NSCloudDrive.exe'
        if (Test-Path -LiteralPath $exe -PathType Leaf) {
            Write-UpdateLog "Relaunching $exe"
            $rPsi = New-Object System.Diagnostics.ProcessStartInfo
            $rPsi.FileName = $exe
            $rPsi.WorkingDirectory = $installDir
            $rPsi.UseShellExecute = $true
            $null = [System.Diagnostics.Process]::Start($rPsi)
        } else {
            Write-UpdateLog "Relaunch skipped: executable missing at $exe"
        }
    }

    # Clean up current staging folder AND any stale sibling v* staging folders.
    try {
        if (Test-Path -LiteralPath $stageDir) {
            Remove-Item -LiteralPath $stageDir -Recurse -Force -ErrorAction SilentlyContinue
        }
        $stagingParent = Split-Path -Parent $stageDir
        if ($stagingParent -and (Test-Path -LiteralPath $stagingParent -PathType Container)) {
            Get-ChildItem -LiteralPath $stagingParent -Directory -Filter 'v*' -ErrorAction SilentlyContinue | ForEach-Object {
                if ($_.FullName -ne $stageDir) {
                    try { Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction SilentlyContinue } catch { }
                }
            }
        }
    } catch { }
    Write-UpdateLog "Updater finished successfully."
} catch {
    Write-UpdateLog ("Update FAILED: " + $_.Exception.Message)
    exit 1
}
'@
        [System.IO.File]::WriteAllText($updaterScriptPath, $scriptBody, [System.Text.UTF8Encoding]::new($false))

        Write-UpdateProgressEvent -ProgressFile $ProgressFile -Stage 'staging_ready' `
            -Message "Verified & extracted ($extractedEntries files). Preparing restart..." `
            -BytesRead $bytesDownloaded -TotalBytes $bytesDownloaded -Percent 100 `
            -EntriesDone $extractedEntries -EntriesTotal $extractedEntries -Sha256Prefix $actualSha.Substring(0, 12) `
            -ElapsedSec $updSw.Elapsed.TotalSeconds `
            -EventLog $eventLog -EventLine "Staging ready in $([Math]::Round($updSw.Elapsed.TotalSeconds, 1))s"

        $updSw.Stop()
        return [ordered]@{
            Ok = $true
            Reason = 'ready'
            Stage = 'staging_ready'
            StagingDir = $stageDir
            PayloadRoot = $payloadRoot
            ManifestPath = $manifestPath
            UpdaterScript = $updaterScriptPath
            ExpectedSha256 = $expectedSha
            ActualSha256 = $actualSha
            BytesDownloaded = $bytesDownloaded
            ExtractedEntries = $extractedEntries
            DurationMs = [int]$updSw.ElapsedMilliseconds
            Events = @($eventLog.ToArray())
        }
    } catch {
        $updSw.Stop()
        $errMsg = [string]$_.Exception.Message
        $reason = if ($errMsg -eq 'cancelled') { 'cancelled' } elseif ($errMsg -eq 'unsafe_zip_entry') { 'unsafe_zip_entry' } else { 'download_or_extract_failed' }
        Write-UpdateProgressEvent -ProgressFile $ProgressFile -Stage $(if ($reason -eq 'cancelled') { 'cancelled' } else { 'failed' }) `
            -Message $(if ($reason -eq 'cancelled') { 'Update cancelled by user.' } else { "Failed during ${stageCurrent}: $errMsg" }) `
            -ElapsedSec $updSw.Elapsed.TotalSeconds `
            -EventLog $eventLog -EventLine $(if ($reason -eq 'cancelled') { 'Cancelled by user' } else { "ERROR ($stageCurrent): $errMsg" })
        try { if (Test-Path -LiteralPath $stageDir) { Remove-Item -LiteralPath $stageDir -Recurse -Force -ErrorAction SilentlyContinue } } catch { }
        return [ordered]@{
            Ok = $false
            Reason = $reason
            Stage = $stageCurrent
            ErrorDetail = $errMsg
            BytesDownloaded = $bytesDownloaded
            DurationMs = [int]$updSw.ElapsedMilliseconds
            Events = @($eventLog.ToArray())
        }
    }
}
