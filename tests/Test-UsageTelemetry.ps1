# Test-UsageTelemetry.ps1
# Verifies privacy-first anonymous usage telemetry helper, opt-out controls,
# SHA-256 hashing, 24-hour cooldown, payload allowlist, and Settings/Options wiring.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'src\services\SettingsManager.ps1')
. (Join-Path $repoRoot 'src\services\UsageTelemetryService.ps1')

$script:Passed = 0
function Assert-True([bool]$Condition, [string]$Message) {
    if (-not $Condition) {
        Write-Output "  [FAIL] $Message"
        throw $Message
    }
    $script:Passed++
    Write-Output "  [PASS] $Message"
}

$tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ('nscd_telemetry_test_' + [Guid]::NewGuid().ToString('N'))
[void](New-Item -ItemType Directory -Path $tmpDir -Force)
$prevNoTel = [Environment]::GetEnvironmentVariable('NSCD_NO_TELEMETRY')
$prevDnt = [Environment]::GetEnvironmentVariable('DO_NOT_TRACK')

try {
    [Environment]::SetEnvironmentVariable('NSCD_NO_TELEMETRY', $null)
    [Environment]::SetEnvironmentVariable('DO_NOT_TRACK', $null)

    # 1. Default setting present and enabled by default
    $defaults = Get-DefaultSettings
    Assert-True ($defaults.Contains('AnonymousTelemetry')) 'Default settings include AnonymousTelemetry'
    Assert-True ($defaults['AnonymousTelemetry'] -eq $true) 'AnonymousTelemetry defaults to true (opt-out)'

    # 2. Opt-out via setting
    $disabledSettings = @{ AnonymousTelemetry = $false }
    Assert-True (-not (Test-UsageTelemetryEnabled -Settings $disabledSettings)) 'Disabled when AnonymousTelemetry is false'
    $script:TransportCalls = 0
    $rDisabled = Invoke-UsageTelemetryPing -Settings $disabledSettings -StateDirectoryOverride $tmpDir -Transport { param($u, $b) $script:TransportCalls++; return $true }
    Assert-True ($rDisabled.Sent -eq $false -and $rDisabled.Reason -eq 'disabled') 'Ping skipped when disabled in settings'
    Assert-True ($script:TransportCalls -eq 0) 'Zero network calls made when disabled'

    # 3. Opt-out via NSCD_NO_TELEMETRY=1
    [Environment]::SetEnvironmentVariable('NSCD_NO_TELEMETRY', '1')
    Assert-True (-not (Test-UsageTelemetryEnabled -Settings @{ AnonymousTelemetry = $true })) 'NSCD_NO_TELEMETRY=1 overrides enabled setting'
    [Environment]::SetEnvironmentVariable('NSCD_NO_TELEMETRY', $null)

    # 4. Opt-out via DO_NOT_TRACK=1
    [Environment]::SetEnvironmentVariable('DO_NOT_TRACK', '1')
    Assert-True (-not (Test-UsageTelemetryEnabled -Settings @{ AnonymousTelemetry = $true })) 'DO_NOT_TRACK=1 overrides enabled setting'
    [Environment]::SetEnvironmentVariable('DO_NOT_TRACK', $null)

    # 5. Payload allowlist & raw UUID never sent
    $fakeId = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'
    $payload = New-UsageTelemetryPayload -InstallId $fakeId -Version '2.1.2' -Platform 'windows'
    $keys = @($payload.Keys | Sort-Object)
    Assert-True (($keys -join ',') -eq 'hash,platform,version') 'Payload strictly contains only hash, platform, version'
    Assert-True ($payload.hash -match '^[a-f0-9]{64}$') 'Payload hash is 64-char lowercase SHA-256 hex'
    Assert-True ($payload.hash -notlike "*$fakeId*") 'Raw install UUID is never present in transmitted hash'
    Assert-True ($payload.platform -eq 'windows') 'Platform normalized cleanly'

    # 6. First ping succeeds, persists state, second ping hits 24h cooldown
    $script:CapturedBody = ''
    $script:TransportCalls = 0
    $enabledSettings = @{ AnonymousTelemetry = $true }
    $r1 = Invoke-UsageTelemetryPing -Settings $enabledSettings -Version '2.1.2' -Platform 'windows' -StateDirectoryOverride $tmpDir -Transport {
        param($u, $b)
        $script:TransportCalls++
        $script:CapturedBody = $b
        return $true
    }
    Assert-True ($r1.Sent -eq $true -and $r1.Reason -eq 'ok') 'First ping succeeds when enabled'
    Assert-True ($script:TransportCalls -eq 1) 'First ping invokes transport exactly once'
    $parsedBody = $script:CapturedBody | ConvertFrom-Json
    Assert-True (@($parsedBody.PSObject.Properties.Name).Count -eq 3) 'JSON body has exactly 3 fields'

    $statePath = Join-Path $tmpDir 'telemetry-state.json'
    Assert-True (Test-Path -LiteralPath $statePath -PathType Leaf) 'Telemetry state persisted after successful ping'

    $r2 = Invoke-UsageTelemetryPing -Settings $enabledSettings -Version '2.1.2' -Platform 'windows' -StateDirectoryOverride $tmpDir -Transport {
        param($u, $b)
        $script:TransportCalls++
        return $true
    }
    Assert-True ($r2.Sent -eq $false -and $r2.Reason -eq 'cooldown') 'Immediate second ping respects 24h cooldown'
    Assert-True ($script:TransportCalls -eq 1) 'Transport not called again inside 24h cooldown'

    # 7. Network failure fails gracefully without crashing
    $rFail = Invoke-UsageTelemetryPing -Settings $enabledSettings -Force -StateDirectoryOverride $tmpDir -Transport {
        param($u, $b)
        throw 'offline'
    }
    Assert-True ($rFail.Sent -eq $false -and $rFail.Reason -eq 'network_error') 'Offline failure returns cleanly without throwing'

    # 8. UI toggle & C# launcher integration present
    $uiSrc = Get-Content -LiteralPath (Join-Path $repoRoot 'src\NSCloudDrive.ps1') -Raw
    Assert-True ($uiSrc -match '\$optTelemetryChk') 'Options UI contains AnonymousTelemetry toggle checkbox'
    Assert-True ($uiSrc -match 'NSCD_NO_TELEMETRY=1') 'Options UI documents NSCD_NO_TELEMETRY=1 override'

    $launcherSrc = Get-Content -LiteralPath (Join-Path $repoRoot 'src\launcher\Program.cs') -Raw
    Assert-True ($launcherSrc -match 'class UsageTelemetryClient') 'Program.cs contains pure-C# UsageTelemetryClient'
    Assert-True ($launcherSrc -match 'api\.naborajs\.me/functions/v1/clouddrive-ping') 'Program.cs targets canonical VPS Supabase endpoint'

    $bytes = [System.IO.File]::ReadAllBytes((Join-Path $repoRoot 'src\NSCloudDrive.ps1'))
    $nonAscii = @($bytes | Where-Object { $_ -gt 127 }).Count
    Assert-True ($nonAscii -eq 0) 'src/NSCloudDrive.ps1 remains 100% 7-bit ASCII'

    Write-Output "  [PASS] Usage telemetry suite passed ($($script:Passed) assertions)."
} finally {
    [Environment]::SetEnvironmentVariable('NSCD_NO_TELEMETRY', $prevNoTel)
    [Environment]::SetEnvironmentVariable('DO_NOT_TRACK', $prevDnt)
    if (Test-Path -LiteralPath $tmpDir) {
        Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}
