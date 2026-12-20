Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot '..\src\providers\TeraBoxProvider.ps1')

Write-Output 'Testing TeraBoxProvider...'

# Sandbox LOCALAPPDATA to protect user's real credential store
$origGlobalLocalAppData = $env:LOCALAPPDATA
$globalSandboxDir = Join-Path $env:TEMP "terabox_test_sandbox_$([Guid]::NewGuid().ToString('N'))"
New-Item -ItemType Directory -Path $globalSandboxDir | Out-Null
$env:LOCALAPPDATA = $globalSandboxDir

try {
    $aclFailureReported = $false
    try {
        Set-StrictTeraBoxCredentialAcl -Path (Join-Path $globalSandboxDir 'missing-credential-path')
    } catch {
        $aclFailureReported = $_.Exception.Message -match 'Unable to restrict permissions on the TeraBox credential path'
    }
    if (-not $aclFailureReported) {
        throw 'TeraBox credential ACL failures must be reported rather than silently ignored'
    }
    Write-Output '  [PASS] Credential ACL failures are reported explicitly'

    # 1. Test metadata
    $info = Get-TeraBoxProviderInfo
    if ($info.Id -ne 'terabox') { throw "Expected provider ID 'terabox', found $($info.Id)" }
    if ($info.Name -ne 'TeraBox') { throw "Expected provider name 'TeraBox', found $($info.Name)" }
    if ($info.AuthMethods.Count -ne 2) { throw "Expected 2 auth methods, found $($info.AuthMethods.Count)" }
    Write-Output '  [PASS] Provider metadata verified'

    # 2. Test fail-closed when disconnected
    $check = Test-TeraBoxBackendSession
    if ($check.IsValid -ne $false) { throw 'Expected IsValid to be false without session' }
    if ($check.State -ne 'Disconnected') { throw "Expected state 'Disconnected', found $($check.State)" }
    Write-Output '  [PASS] Missing session fails closed'

    # 3. Test DPAPI session save and load in sandbox
    $testSecret = 'synthetic_test_secret_value'
    Save-TeraBoxSession -Type 'web-session' -Secret $testSecret
    $teraBoxCredentialPath = Get-TeraBoxCredentialFilePath
    $teraBoxCredentialAcl = [System.IO.File]::GetAccessControl($teraBoxCredentialPath)
    $teraBoxCredentialRules = @($teraBoxCredentialAcl.GetAccessRules($true, $true, [System.Security.Principal.SecurityIdentifier]))
    $expectedTeraBoxSids = @(
        [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value,
        'S-1-5-18'
    )
    if (-not $teraBoxCredentialAcl.AreAccessRulesProtected -or
        @($teraBoxCredentialRules | Where-Object { $_.IdentityReference.Value -notin $expectedTeraBoxSids -or $_.AccessControlType -ne 'Allow' }).Count -gt 0 -or
        $teraBoxCredentialRules.Count -ne 2) {
        throw 'TeraBox credential file ACL must be protected and allow only the current user and SYSTEM.'
    }
    $loaded = Get-TeraBoxStoredSession
    if (-not $loaded) { throw 'Failed to load saved session' }
    if ($loaded.Type -ne 'web-session') { throw "Session type mismatch: $($loaded.Type)" }
    if ($loaded.Secret -ne $testSecret) { throw 'Secret value mismatch' }
    Write-Output '  [PASS] DPAPI session save and load verified'

    # Clean up session
    Remove-TeraBoxSession
    $afterRemove = Get-TeraBoxStoredSession
    if ($afterRemove) { throw 'Session was not cleanly removed' }
    Write-Output '  [PASS] Session removal verified'

    # 3b. Test DPAPI session with jsToken and BaseUrl
    $tokenSecret = 'ndus=token_abc; browserid=xyz'
    Save-TeraBoxSession -Type 'web-session' -Secret $tokenSecret -JsToken 'test_token_123' -BaseUrl 'https://dm.terabox.com'
    $loadedToken = Get-TeraBoxStoredSession
    if (-not $loadedToken) { throw 'Failed to load session with jsToken' }
    if ($loadedToken.Secret -ne $tokenSecret) { throw 'Cookie secret mismatch with jsToken' }
    if ($loadedToken.JsToken -ne 'test_token_123') { throw "JsToken mismatch: $($loadedToken.JsToken)" }
    if ($loadedToken.BaseUrl -ne 'https://dm.terabox.com') { throw "BaseUrl mismatch: $($loadedToken.BaseUrl)" }
    Remove-TeraBoxSession
    Write-Output '  [PASS] DPAPI session with jsToken and custom origin save and load verified'

    # 4. Test account scope evaluation
    function Test-TeraBoxBackendSession(
        [hashtable]$SessionOverride = $null,
        [string]$AccountId = '',
        [switch]$Force = $false
    ) {
        return [ordered]@{ IsValid = $false; State = 'Error'; Error = 'Synthetic offline session validation.'; UserInfo = $null }
    }
    $webScope = Test-TeraBoxAccountScope -SessionOverride @{ Type = 'web-session'; Secret = 'dummy' }
    if ($webScope.ScopeVerified) {
        throw 'An invalid test session unexpectedly received a verified scope.'
    } else {
        Write-Output '  [PASS] Mocked invalid session is rejected for scope'
    }

    # 5. Test rclone environment variable construction
    $emptyEnv = Get-TeraBoxRcloneEnvironment
    if ($emptyEnv.Count -ne 0) { throw 'Expected empty environment when disconnected' }

    $testEnv = Get-TeraBoxRcloneEnvironment -SessionOverride @{ Type = 'web-session'; Secret = 'my_ndus_token' }
    if ($testEnv['RCLONE_CONFIG_TERABOX_TYPE'] -ne 'terabox') { throw 'Expected RCLONE_CONFIG_TERABOX_TYPE to be terabox' }
    if ($testEnv['RCLONE_CONFIG_TERABOX_COOKIE'] -ne 'ndus=my_ndus_token') { throw 'Expected RCLONE_CONFIG_TERABOX_COOKIE to be ndus=my_ndus_token' }

    # Preserves already formatted ndus= prefix
    $prefixedEnv = Get-TeraBoxRcloneEnvironment -SessionOverride @{ Type = 'web-session'; Secret = 'ndus=prefixed_token' }
    if ($prefixedEnv['RCLONE_CONFIG_TERABOX_COOKIE'] -ne 'ndus=prefixed_token') { throw 'Expected already prefixed cookie to be preserved' }

    # Formats multi-cookie headers and strips Cookie: prefix properly
    $multiEnv = Get-TeraBoxRcloneEnvironment -SessionOverride @{ Type = 'web-session'; Secret = 'Cookie: browserid=123; ndus=abc; csrfToken=xyz' }
    if ($multiEnv['RCLONE_CONFIG_TERABOX_COOKIE'] -ne 'browserid=123; ndus=abc; csrfToken=xyz') { throw 'Expected multi-cookie header to be preserved without ndus= wrapper' }

    if ((Format-TeraBoxCookieHeader 'raw_value') -ne 'ndus=raw_value') { throw 'Expected raw_value to be prefixed with ndus=' }
    if ((Format-TeraBoxCookieHeader 'ndus=already') -ne 'ndus=already') { throw 'Expected ndus=already to be preserved' }
    if ((Format-TeraBoxCookieHeader 'a=1; b=2') -ne 'a=1; b=2') { throw 'Expected multi-cookie string to be preserved' }

    # Formats JSON-wrapped session cookies
    $jsonSession = ConvertTo-Json @{ Cookie = 'browserid=foo; ndus=bar'; JsToken = 'abc'; BaseUrl = 'https://terabox.com' } -Compress
    if ((Format-TeraBoxCookieHeader $jsonSession) -ne 'browserid=foo; ndus=bar') { throw 'Expected Format-TeraBoxCookieHeader to extract Cookie from JSON' }
    $jsonEnv = Get-TeraBoxRcloneEnvironment -SessionOverride @{ Type = 'web-session'; Secret = $jsonSession }
    if ($jsonEnv['RCLONE_CONFIG_TERABOX_COOKIE'] -ne 'browserid=foo; ndus=bar') { throw 'Expected rclone cookie from JSON session' }
    Write-Output '  [PASS] TeraBox rclone environment variable construction and JSON parsing verified'

    # 6. Test manual session setter fails closed on invalid credentials
    $manualRes = Set-TeraBoxManualSession -SessionSecret 'invalid_test_secret_123'
    Remove-Item Function:\Test-TeraBoxBackendSession -ErrorAction SilentlyContinue
    if ($manualRes.Success -ne $false) { throw 'Expected invalid manual session to fail closed' }
    Write-Output '  [PASS] Manual session validation fails closed with a mocked offline provider'

    # 7. Test Get-SafeProperty and strict mode resilience on API response shapes
    $jsonObj = ConvertFrom-Json '{"errno":0,"uk":123456789,"request_id":"test-req-1"}'
    if ((Get-SafeProperty $jsonObj 'errno') -ne 0) { throw 'Expected errno = 0' }
    if ((Get-SafeProperty $jsonObj 'uk') -ne 123456789) { throw 'Expected uk = 123456789' }
    if ($null -ne (Get-SafeProperty $jsonObj 'username')) { throw 'Expected username to safely return null' }
    if ($null -ne (Get-SafeProperty $jsonObj 'user_name')) { throw 'Expected user_name to safely return null' }
    if ($null -ne (Get-SafeProperty $jsonObj 'non_existent_field')) { throw 'Expected absent property to return null' }
    if ((Get-SafeProperty $jsonObj 'non_existent_field' 'fallback') -ne 'fallback') { throw 'Expected default value' }

    # Test Get-SafeProperty with null and hashtables
    if ($null -ne (Get-SafeProperty $null 'key')) { throw 'Expected null object to return null' }
    if ((Get-SafeProperty @{ 'foo' = 'bar' } 'foo') -ne 'bar') { throw 'Expected hashtable lookup' }
    if ($null -ne (Get-SafeProperty @{ 'foo' = 'bar' } 'baz')) { throw 'Expected absent hashtable key to return null' }
    Write-Output '  [PASS] Get-SafeProperty and strict mode response parsing verified'

    # 8. Every network wait in the provider is bounded. An unbounded Wait()
    #    stalled a background startup-restore worker indefinitely (seen live when
    #    a TeraBox edge node hung after sending response headers), blocking the
    #    provider's mount forever.
    $tbSource = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\src\providers\TeraBoxProvider.ps1') -Raw
    if (([regex]::Matches($tbSource, '\.Wait\(\)')).Count -ne 0) {
        throw 'TeraBoxProvider still contains an unbounded Task.Wait() in its network path.'
    }
    if ($tbSource -notmatch '\$task\.Wait\(\[Math\]::Max\(5, \$TimeoutSec\) \* 1000\)') {
        throw 'The send path no longer uses the bounded Wait(ms) form.'
    }
    if ($tbSource -notmatch '\$readTask\.Wait\(5000\)') {
        throw 'The response-body read no longer uses the bounded Wait(ms) form.'
    }
    if ($tbSource -notmatch 'TeraBox user \.\.\.\$suffix') {
        throw 'TeraBox fallback identities must use plain ASCII punctuation to avoid mojibake.'
    }
    if ($tbSource -notmatch '\$readDone\s*=\s*Wait-WpfTask') {
        throw 'The WPF response-body read wait must check Wait-WpfTask return value instead of blocking on .Result.'
    }
    if ($tbSource -notmatch '\$task\.IsCanceled' -or $tbSource -notmatch '\$readTask\.IsCanceled') {
        throw 'Invoke-TeraBoxHttp must guard against canceled tasks before reading .Result.'
    }
    if ((Resolve-TeraBoxRegionalBaseUrl -CurrentBaseUrl 'https://www.1024terabox.com' -Prefix 'dm') -ne 'https://dm.1024terabox.com') {
        throw 'Resolve-TeraBoxRegionalBaseUrl did not preserve the 1024terabox.com root domain.'
    }
    if ((Resolve-TeraBoxRegionalBaseUrl -CurrentBaseUrl 'https://www.terabox.com' -Prefix 'evil.com/path') -ne 'https://www.terabox.com') {
        throw 'Resolve-TeraBoxRegionalBaseUrl must reject invalid domain prefix characters.'
    }
    if ((Resolve-TeraBoxRegionalBaseUrl -CurrentBaseUrl 'https://www.terabox.com' -Prefix '-dm') -ne 'https://www.terabox.com') {
        throw 'Resolve-TeraBoxRegionalBaseUrl must reject leading hyphen prefixes.'
    }
    $redactedJs = Format-SanitizedDiagnosticMessage 'https://www.terabox.com/api/check/login?jsToken=abcdef123456&ndus=secretvalue'
    if ($redactedJs -match 'abcdef123456' -or $redactedJs -match 'secretvalue') {
        throw "Format-SanitizedDiagnosticMessage failed to redact jsToken or ndus: $redactedJs"
    }
    if ($tbSource -notmatch 'if\s*\(-not\s*\$SessionOverride\)\s*\{\s*[\s\S]{0,400}Save-TeraBoxSession') {
        throw 'Regional host switch must not persist credentials when validating a SessionOverride.'
    }
    Write-Output '  [PASS] TeraBox waits are bounded, regional host routing preserves domain, and fallback identity text is encoding-safe'
} finally {
    $env:LOCALAPPDATA = $origGlobalLocalAppData
    Remove-Item -LiteralPath $globalSandboxDir -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Output 'All TeraBoxProvider tests passed.'
