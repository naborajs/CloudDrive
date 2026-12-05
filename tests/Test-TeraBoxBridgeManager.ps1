# Test-TeraBoxBridgeManager.ps1 - Validates CPX WebDAV bridge manager
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot '..\src\services\TeraBoxBridgeManager.ps1')

Write-Output 'Testing TeraBoxBridgeManager...'

$origLocalAppData = $env:LOCALAPPDATA
$origCpxExePath = $env:CPX_EXE_PATH
$testRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("NSCloudDrive_Bridge_Test_" + [Guid]::NewGuid().ToString('N'))

try {
    $sandboxLocalAppData = Join-Path $testRoot 'localappdata'
    $fixtureDir = Join-Path $testRoot 'cpx-fixture'
    $fixtureCpx = Join-Path $fixtureDir 'cpx.exe'
    $missingCpx = Join-Path $testRoot 'missing\cpx.exe'
    $testHome = Join-Path $testRoot 'bridge-home'

    [void](New-Item -ItemType Directory -Path $sandboxLocalAppData, $fixtureDir -Force)
    # Create an empty placeholder binary fixture (never executed)
    [System.IO.File]::WriteAllBytes($fixtureCpx, [byte[]]@())

    $env:LOCALAPPDATA = $sandboxLocalAppData
    $env:CPX_EXE_PATH = $null

    # 1. Test real Find-CpxBinary discovery using explicit override fixtures (no execution)
    $cpxCustom = Find-CpxBinary -CustomPath $fixtureCpx
    if ($cpxCustom -ne $fixtureCpx -or -not (Test-Path -LiteralPath $cpxCustom -PathType Leaf)) {
        throw "Find-CpxBinary -CustomPath failed to resolve explicit override fixture: '$cpxCustom'"
    }

    $cpxMissingCustom = Find-CpxBinary -CustomPath $missingCpx
    if ($null -ne $cpxMissingCustom) {
        throw "Find-CpxBinary -CustomPath must return null for missing override path, got: '$cpxMissingCustom'"
    }

    $env:CPX_EXE_PATH = $fixtureCpx
    $cpxEnv = Find-CpxBinary
    if ($cpxEnv -ne $fixtureCpx -or -not (Test-Path -LiteralPath $cpxEnv -PathType Leaf)) {
        throw "Find-CpxBinary failed to resolve CPX_EXE_PATH override fixture: '$cpxEnv'"
    }

    $env:CPX_EXE_PATH = $missingCpx
    $cpxMissingEnv = Find-CpxBinary
    if ($null -ne $cpxMissingEnv) {
        throw "Find-CpxBinary must return null for missing CPX_EXE_PATH override, got: '$cpxMissingEnv'"
    }

    $env:CPX_EXE_PATH = $null
    $sandboxLocalCpx = Join-Path $sandboxLocalAppData 'NSCloudDrive\tools\cpx\cpx.exe'
    [void](New-Item -ItemType Directory -Path (Split-Path -Parent $sandboxLocalCpx) -Force)
    [System.IO.File]::WriteAllBytes($sandboxLocalCpx, [byte[]]@())

    $cpxPreferred = Find-CpxBinary
    if (-not $cpxPreferred -or [System.IO.Path]::GetFileName($cpxPreferred) -ine 'NSCloudDrive.TeraBoxBridge.exe') {
        throw "Find-CpxBinary must prefer built-in NSCloudDrive.TeraBoxBridge.exe over external cpx.exe, got: '$cpxPreferred'"
    }

    $cpxLocal = Find-CpxBinary -PreferExternal
    if ($cpxLocal -ne $sandboxLocalCpx -or -not (Test-Path -LiteralPath $cpxLocal -PathType Leaf)) {
        throw "Find-CpxBinary -PreferExternal failed to resolve sandboxed local tools cpx.exe: '$cpxLocal'"
    }

    if ((Get-Item -LiteralPath $fixtureCpx).Length -ne 0 -or (Get-Item -LiteralPath $sandboxLocalCpx).Length -ne 0) {
        throw 'Fixture binaries must remain untouched placeholders and never be executed.'
    }
    Write-Output "  [PASS] Real Find-CpxBinary prefers built-in bridge and honors explicit/PreferExternal overrides: $cpxPreferred"

    # 1b. Verify built-in bridge discovery/auto-compile when external cpx.exe is absent
    Remove-Item -LiteralPath $sandboxLocalCpx -Force
    $builtInBridge = Find-CpxBinary
    if (-not $builtInBridge -or -not (Test-Path -LiteralPath $builtInBridge -PathType Leaf)) {
        throw "Find-CpxBinary failed to resolve or build the built-in TeraBox WebDAV bridge when cpx.exe is absent."
    }
    Write-Output "  [PASS] Built-in TeraBox WebDAV bridge resolved without external cpx.exe: $builtInBridge"

    # 2. Test bridge home initialization
    $initDir = Initialize-TeraBoxBridgeHome -HomeDirectory $testHome
    if ($initDir -ne $testHome) {
        throw "Initialize-TeraBoxBridgeHome returned unexpected path: $initDir"
    }
    $settingsFile = Join-Path $testHome 'settings.json'
    if (-not (Test-Path -LiteralPath $settingsFile -PathType Leaf)) {
        throw 'settings.json was not created in bridge home'
    }
    $settingsContent = Get-Content -Raw -LiteralPath $settingsFile
    $settingsObj = $settingsContent | ConvertFrom-Json
    if (-not $settingsObj.TeraBox -or $settingsObj.TeraBox.Transport -ne 'web' -or $settingsObj.TeraBox.WebRoot -ne '/') {
        throw 'settings.json does not specify web transport and root'
    }
    Write-Output '  [PASS] Bridge home directory and settings.json initialization verified'

    # 3. Test DPAPI secret protection with CloudPlayX entropy
    $mockSession = @{
        Secret = 'ndus=mock_unit_test_session_cookie'
        BaseUrl = 'https://www.terabox.com'
        UserAgent = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)'
        JsToken = 'mock_jstoken_123'
    }

    $pw = Set-TeraBoxBridgeSecrets -Session $mockSession -HomeDirectory $testHome
    if ([string]::IsNullOrWhiteSpace($pw) -or -not $pw.StartsWith('cpx_')) {
        throw "Unexpected bridge password generated: $pw"
    }

    $bridgeKeyFile = Join-Path $testHome 'terabox.bridge.key'
    $sessionKeyFile = Join-Path $testHome 'terabox.websession.key'
    if (-not (Test-Path -LiteralPath $bridgeKeyFile -PathType Leaf)) { throw 'terabox.bridge.key was not created' }
    if (-not (Test-Path -LiteralPath $sessionKeyFile -PathType Leaf)) { throw 'terabox.websession.key was not created' }

    $loadedPw = Get-TeraBoxBridgeExistingPassword -HomeDirectory $testHome
    if ($loadedPw -ne $pw) {
        throw "Get-TeraBoxBridgeExistingPassword mismatch ($loadedPw vs $pw)"
    }

    # Decrypt and verify
    $entropy = [System.Text.Encoding]::UTF8.GetBytes('CloudPlayX.v1.secret')
    $decSecretBytes = [System.Security.Cryptography.ProtectedData]::Unprotect(
        [System.IO.File]::ReadAllBytes($bridgeKeyFile),
        $entropy,
        [System.Security.Cryptography.DataProtectionScope]::CurrentUser
    )
    $decSecret = [System.Text.Encoding]::UTF8.GetString($decSecretBytes)
    if ($decSecret -ne $pw) {
        throw "Decrypted bridge password mismatch ($decSecret vs $pw)"
    }

    $decWsBytes = [System.Security.Cryptography.ProtectedData]::Unprotect(
        [System.IO.File]::ReadAllBytes($sessionKeyFile),
        $entropy,
        [System.Security.Cryptography.DataProtectionScope]::CurrentUser
    )
    $decWsJson = [System.Text.Encoding]::UTF8.GetString($decWsBytes)
    if (-not $decWsJson.Contains('mock_unit_test_session_cookie') -or -not $decWsJson.Contains('mock_jstoken_123')) {
        throw 'Decrypted web session JSON missing expected fields'
    }

    # Verify restrictive ACLs (inherited ACEs stripped; CurrentUser + SYSTEM only) on key files
    $daemonDir = Join-Path $testRoot 'daemon-acl-test'
    [void](Set-TeraBoxBridgeDaemonControlSecret -DaemonDirectory $daemonDir)
    $daemonKeyFile = Join-Path $daemonDir 'daemon.key'
    $userSidVal = [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    foreach ($kf in @($daemonKeyFile, $bridgeKeyFile, $sessionKeyFile)) {
        if (-not (Test-Path -LiteralPath $kf -PathType Leaf)) { throw "Expected key file missing: $kf" }
        $acl = Get-Acl -LiteralPath $kf
        if (-not $acl.AreAccessRulesProtected) {
            throw "Key file must strip inherited ACEs: $kf"
        }
        $allowedSids = @($acl.Access | ForEach-Object { $_.IdentityReference.Translate([System.Security.Principal.SecurityIdentifier]).Value })
        if (@($allowedSids | Where-Object { $_ -notin @($userSidVal, 'S-1-5-18') }).Count -gt 0 -or
            @($acl.Access | Where-Object { $_.IsInherited }).Count -gt 0) {
            throw "Key file ACL allows unexpected identity or inherited rule ($kf): $($allowedSids -join ', ')"
        }
    }
    Write-Output '  [PASS] DPAPI secret generation, restrictive ACLs, and CloudPlayX entropy interoperability verified'

    # 4. Test rclone environment variable construction
    $rcloneBinary = if (-not [string]::IsNullOrWhiteSpace($origLocalAppData)) {
        Join-Path $origLocalAppData 'NSCloudDrive\tools\rclone\rclone.exe'
    } else {
        ''
    }
    $envVars = Get-TeraBoxBridgeRcloneEnvironment -BridgePassword $pw -Port 19191 -RcloneBinary $rcloneBinary
    if ($envVars['RCLONE_CONFIG_TERABOX_TYPE'] -ne 'webdav') {
        throw 'Expected RCLONE_CONFIG_TERABOX_TYPE to be webdav'
    }
    if ($envVars['RCLONE_CONFIG_TERABOX_URL'] -ne 'http://127.0.0.1:19191/') {
        throw 'Expected RCLONE_CONFIG_TERABOX_URL to point to 127.0.0.1:19191/'
    }
    if ($envVars['RCLONE_CONFIG_TERABOX_USER'] -ne 'cpx') {
        throw 'Expected RCLONE_CONFIG_TERABOX_USER to be cpx'
    }
    if ($rcloneBinary -and (Test-Path -LiteralPath $rcloneBinary -PathType Leaf)) {
        if (-not $envVars.Contains('RCLONE_CONFIG_TERABOX_PASS') -or [string]::IsNullOrEmpty($envVars['RCLONE_CONFIG_TERABOX_PASS'])) {
            throw 'Expected RCLONE_CONFIG_TERABOX_PASS to be populated when rclone binary exists'
        }
    }
    Write-Output '  [PASS] TeraBox WebDAV rclone environment variables verified'
} finally {
    $env:CPX_EXE_PATH = $origCpxExePath
    $env:LOCALAPPDATA = $origLocalAppData
    try {
        if (Test-Path -LiteralPath $testRoot) {
            Remove-Item -Recurse -Force -LiteralPath $testRoot -ErrorAction SilentlyContinue
        }
    } catch { }
}

Write-Output 'All TeraBoxBridgeManager tests passed.'
