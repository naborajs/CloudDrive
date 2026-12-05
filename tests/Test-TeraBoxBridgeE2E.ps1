# Test-TeraBoxBridgeE2E.ps1 - End-to-end verification of the built-in TeraBox WebDAV bridge with real rclone
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot '..\src\services\VirtualDriveManager.ps1')
. (Join-Path $PSScriptRoot '..\src\services\TeraBoxBridgeManager.ps1')

Write-Output 'Testing built-in TeraBox WebDAV Bridge E2E with rclone...'

function Get-FreeLoopbackPort {
    $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
    $listener.Start()
    try {
        return ([System.Net.IPEndPoint]$listener.LocalEndpoint).Port
    } finally {
        $listener.Stop()
    }
}

$rcloneBinary = Find-RcloneBinary
if (-not $rcloneBinary -or -not (Test-Path -LiteralPath $rcloneBinary -PathType Leaf)) {
    throw 'rclone.exe was not found; cannot run TeraBox WebDAV bridge E2E test.'
}

$origLocalAppData = $env:LOCALAPPDATA
$origCpxExePath = $env:CPX_EXE_PATH
$testRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("NSCloudDrive_Bridge_E2E_" + [Guid]::NewGuid().ToString('N'))

$mockPort = Get-FreeLoopbackPort
$bridgePort = Get-FreeLoopbackPort
$accountId = 'terabox_e2e_test'
$secondBridgePort = Get-FreeLoopbackPort
$secondAccountId = 'terabox_e2e_second'

$mockRunspace = $null
$mockPs = $null
$mockStopEvent = [System.Threading.ManualResetEventSlim]::new($false)
$mockListener = $null

try {
    $sandboxLocalAppData = Join-Path $testRoot 'localappdata'
    $workDir = Join-Path $testRoot 'work'
    [void](New-Item -ItemType Directory -Path $sandboxLocalAppData, $workDir -Force)

    # Isolate from any user-installed external cpx.exe so the built-in bridge is exercised
    $env:LOCALAPPDATA = $sandboxLocalAppData
    $env:CPX_EXE_PATH = $null

    $builtInExe = Find-CpxBinary
    if (-not $builtInExe -or -not (Test-Path -LiteralPath $builtInExe -PathType Leaf)) {
        throw 'Built-in TeraBox WebDAV bridge executable was not resolved.'
    }
    Write-Output "  [INFO] Using bridge binary: $builtInExe"

    # Shared state for mock TeraBox HTTP server
    $entriesTable = New-Object System.Collections.Hashtable([System.StringComparer]::Ordinal)
    $entriesTable['/readme.txt'] = @{
        fs_id = [int64]1000
        path = '/readme.txt'
        server_filename = 'readme.txt'
        isdir = 0
        size = [int64]17
        server_mtime = [int64]1733000000
        md5 = '00000000000000000000000000000000'
        bytes = [System.Text.Encoding]::UTF8.GetBytes('HelloFromTeraBox!')
    }
    $shared = [hashtable]::Synchronized(@{
        BaseUrl = "http://127.0.0.1:$mockPort"
        NextFsId = [int64]1001
        Entries = [hashtable]::Synchronized($entriesTable)
        Uploads = [hashtable]::Synchronized(@{})
        MainHits = 0
        PrecreateQueries = [System.Collections.ArrayList]::Synchronized((New-Object System.Collections.ArrayList))
        LastRequestError = $null
    })

    $mockListener = [System.Net.HttpListener]::new()
    $mockListener.Prefixes.Add("http://127.0.0.1:$mockPort/")
    $mockListener.Start()

    $mockRunspace = [runspacefactory]::CreateRunspace()
    $mockRunspace.Open()
    $mockRunspace.SessionStateProxy.SetVariable('Listener', $mockListener)
    $mockRunspace.SessionStateProxy.SetVariable('Shared', $shared)
    $mockRunspace.SessionStateProxy.SetVariable('StopEvent', $mockStopEvent)

    $mockPs = [powershell]::Create()
    $mockPs.Runspace = $mockRunspace
    [void]$mockPs.AddScript({
        Add-Type -AssemblyName System.Web
        function Write-JsonResponse($resp, [int]$code, $obj) {
            $json = ConvertTo-Json -InputObject $obj -Depth 8 -Compress
            $bytes = [System.Text.Encoding]::UTF8.GetBytes($json)
            $resp.StatusCode = $code
            $resp.ContentType = 'application/json; charset=utf-8'
            $resp.ContentLength64 = $bytes.Length
            $resp.OutputStream.Write($bytes, 0, $bytes.Length)
        }
        function Parse-FormBody([string]$bodyText) {
            $parsed = [System.Web.HttpUtility]::ParseQueryString($bodyText)
            $dict = @{}
            foreach ($k in $parsed.AllKeys) {
                if ($null -ne $k) { $dict[$k] = $parsed[$k] }
            }
            return $dict
        }
        function Read-RequestBytes($req) {
            $ms = [System.IO.MemoryStream]::new()
            $req.InputStream.CopyTo($ms)
            return $ms.ToArray()
        }
        function Extract-MultipartFileBytes([byte[]]$bodyBytes, [string]$contentType) {
            $m = [regex]::Match($contentType, 'boundary=([^\s;]+)')
            if (-not $m.Success) { return $bodyBytes }
            $boundary = $m.Groups[1].Value.Trim('"')
            $sepStr = "--$boundary"
            $latin = [System.Text.Encoding]::GetEncoding('ISO-8859-1')
            $text = $latin.GetString($bodyBytes)
            $startMarker = $text.IndexOf($sepStr)
            if ($startMarker -lt 0) { return $bodyBytes }
            $hdrEnd = $text.IndexOf("`r`n`r`n", $startMarker)
            if ($hdrEnd -lt 0) { return $bodyBytes }
            $dataStart = $hdrEnd + 4
            $endMarker = $text.IndexOf("`r`n$sepStr", $dataStart)
            if ($endMarker -lt $dataStart) { return $bodyBytes }
            $len = $endMarker - $dataStart
            $out = New-Object byte[] $len
            [System.Buffer]::BlockCopy($bodyBytes, $dataStart, $out, 0, $len)
            return $out
        }

        while (-not $StopEvent.IsSet -and $Listener.IsListening) {
            try {
                $ctx = $Listener.GetContext()
            } catch {
                break
            }
            $req = $ctx.Request
            $resp = $ctx.Response
            try {
                $path = $req.Url.AbsolutePath
                $qs = [System.Web.HttpUtility]::ParseQueryString($req.Url.Query)

                if ($path -eq '/api/check/login') {
                    $cookieHdr = [string]$req.Headers['Cookie']
                    if ($cookieHdr -match 'mock_second_cookie') {
                        Write-JsonResponse $resp 200 @{ errno = 0; username = 'e2e_second_user'; uk = 654321; vip_type = 1 }
                    } else {
                        Write-JsonResponse $resp 200 @{ errno = 0; username = 'e2e_mock_user'; uk = 123456; vip_type = 0 }
                    }
                } elseif ($path -eq '/api/quota') {
                    Write-JsonResponse $resp 200 @{ errno = 0; total = [int64]1099511627776; used = [int64]17 }
                } elseif ($path -eq '/api/list') {
                    $cookieHdr = [string]$req.Headers['Cookie']
                    $dir = [string]$qs['dir']
                    if ([string]::IsNullOrEmpty($dir)) { $dir = '/' }
                    if ($cookieHdr -match 'mock_second_cookie') {
                        if ($dir -eq '/') {
                            Write-JsonResponse $resp 200 @{
                                errno = 0
                                list = @(@{
                                    fs_id = [int64]2000
                                    path = '/second_only.txt'
                                    server_filename = 'second_only.txt'
                                    isdir = 0
                                    size = [int64]12
                                    server_mtime = [int64]1733000000
                                    md5 = '11111111111111111111111111111111'
                                })
                            }
                        } else {
                            Write-JsonResponse $resp 200 @{ errno = -9; list = @() }
                        }
                    } elseif ($dir -ne '/' -and (-not $Shared.Entries.ContainsKey($dir) -or $Shared.Entries[$dir].isdir -ne 1)) {
                        Write-JsonResponse $resp 200 @{ errno = -9; list = @() }
                    } else {
                        $items = @()
                        foreach ($key in @($Shared.Entries.Keys)) {
                            $entry = $Shared.Entries[$key]
                            $lastSlash = $key.LastIndexOf('/')
                            $parent = if ($lastSlash -le 0) { '/' } else { $key.Substring(0, $lastSlash) }
                            if ($parent -eq $dir) {
                                $items += @{
                                    fs_id = $entry.fs_id
                                    path = $entry.path
                                    server_filename = $entry.server_filename
                                    isdir = $entry.isdir
                                    size = $entry.size
                                    server_mtime = $entry.server_mtime
                                    md5 = $entry.md5
                                }
                            }
                        }
                        Write-JsonResponse $resp 200 @{ errno = 0; list = $items }
                    }
                } elseif ($path -eq '/api/filemetas') {
                    $fsidsText = [string]$qs['fsids']
                    $m = [regex]::Match($fsidsText, '(\d+)')
                    $fsid = if ($m.Success) { [int64]$m.Groups[1].Value } else { 0 }
                    $found = $null
                    foreach ($key in @($Shared.Entries.Keys)) {
                        if ($Shared.Entries[$key].fs_id -eq $fsid) { $found = $Shared.Entries[$key]; break }
                    }
                    if ($null -eq $found) {
                        Write-JsonResponse $resp 200 @{ errno = -9; info = @() }
                    } else {
                        Write-JsonResponse $resp 200 @{
                            errno = 0
                            info = @(@{ fs_id = $found.fs_id; dlink = "$($Shared.BaseUrl)/mock-download/$($found.fs_id)" })
                        }
                    }
                } elseif ($path -match '^/mock-download/(\d+)$') {
                    $fsid = [int64]$matches[1]
                    $found = $null
                    foreach ($key in @($Shared.Entries.Keys)) {
                        if ($Shared.Entries[$key].fs_id -eq $fsid) { $found = $Shared.Entries[$key]; break }
                    }
                    if ($null -eq $found) {
                        $resp.StatusCode = 404
                        $resp.ContentLength64 = 0
                    } else {
                        $allBytes = [byte[]]$found.bytes
                        $rangeHdr = $req.Headers['Range']
                        if ($rangeHdr -and $rangeHdr -match '^bytes=(\d+)-(\d*)$') {
                            $start = [int]$matches[1]
                            $end = if ($matches[2]) { [int]$matches[2] } else { $allBytes.Length - 1 }
                            if ($end -ge $allBytes.Length) { $end = $allBytes.Length - 1 }
                            $len = $end - $start + 1
                            $resp.StatusCode = 206
                            $resp.AddHeader('Content-Range', "bytes $start-$end/$($allBytes.Length)")
                            $resp.ContentLength64 = $len
                            $resp.OutputStream.Write($allBytes, $start, $len)
                        } else {
                            $resp.StatusCode = 200
                            $resp.ContentLength64 = $allBytes.Length
                            $resp.OutputStream.Write($allBytes, 0, $allBytes.Length)
                        }
                    }
                } elseif ($path -eq '/main') {
                    $Shared.MainHits = [int]$Shared.MainHits + 1
                    $expectedHex = '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef'
                    $html = "<html><script>window.__DATA__={""bdstoken"":""e2ebds9876543210fedcba9876543210"",""jsToken"":""function%20fn%28a%29%7Bwindow.jsToken%3Da%7D%28%22$expectedHex%22%29fn%28%22$expectedHex%22%29""};</script></html>"
                    $htmlBytes = [System.Text.Encoding]::UTF8.GetBytes($html)
                    $resp.StatusCode = 200
                    $resp.ContentType = 'text/html; charset=utf-8'
                    $resp.ContentLength64 = $htmlBytes.Length
                    $resp.OutputStream.Write($htmlBytes, 0, $htmlBytes.Length)
                } elseif ($path -eq '/api/precreate') {
                    [void]$Shared.PrecreateQueries.Add($req.Url.Query)
                    $raw = [System.Text.Encoding]::UTF8.GetString((Read-RequestBytes $req))
                    $form = Parse-FormBody $raw
                    $reqJsToken = [string]$qs['jsToken']
                    if ($form['path'] -eq '/verify_blocked.txt' -or $reqJsToken -like 'function*') {
                        Write-JsonResponse $resp 200 @{ errno = 4000023; errmsg = 'need verify' }
                    } else {
                        $upId = [Guid]::NewGuid().ToString('N')
                        $Shared.Uploads[$upId] = @{ path = $form['path']; chunks = @{} }
                        Write-JsonResponse $resp 200 @{ errno = 0; return_type = 1; uploadid = $upId }
                    }
                } elseif ($path -eq '/rest/2.0/pcs/file' -and $qs['method'] -eq 'locateupload') {
                    Write-JsonResponse $resp 200 @{ errno = 0; host = $Shared.BaseUrl; servers = @(@{ server = $Shared.BaseUrl }) }
                } elseif ($path -eq '/rest/2.0/pcs/superfile2' -and $qs['method'] -eq 'upload') {
                    $upId = [string]$qs['uploadid']
                    $partSeq = [int]$qs['partseq']
                    $rawBytes = Read-RequestBytes $req
                    $chunkBytes = Extract-MultipartFileBytes $rawBytes $req.ContentType
                    if ($Shared.Uploads.ContainsKey($upId)) {
                        $Shared.Uploads[$upId].chunks[$partSeq] = $chunkBytes
                    }
                    Write-JsonResponse $resp 200 @{ md5 = 'ok' }
                } elseif ($path -eq '/api/create') {
                    $raw = [System.Text.Encoding]::UTF8.GetString((Read-RequestBytes $req))
                    $form = Parse-FormBody $raw
                    $targetPath = [string]$form['path']
                    $isDir = ([string]$form['isdir'] -eq '1')
                    $leaf = $targetPath.Substring($targetPath.LastIndexOf('/') + 1)
                    $newId = [System.Threading.Interlocked]::Increment([ref]$Shared.NextFsId)
                    if ($isDir) {
                        $Shared.Entries[$targetPath] = @{
                            fs_id = $newId
                            path = $targetPath
                            server_filename = $leaf
                            isdir = 1
                            size = [int64]0
                            server_mtime = [int64]1733000100
                            md5 = ''
                            bytes = [byte[]]@()
                        }
                    } else {
                        $upId = [string]$form['uploadid']
                        $ms = [System.IO.MemoryStream]::new()
                        if ($upId -and $Shared.Uploads.ContainsKey($upId)) {
                            $chunks = $Shared.Uploads[$upId].chunks
                            foreach ($idx in ($chunks.Keys | Sort-Object)) {
                                $b = [byte[]]$chunks[$idx]
                                $ms.Write($b, 0, $b.Length)
                            }
                            $Shared.Uploads.Remove($upId)
                        }
                        $finalBytes = $ms.ToArray()
                        $Shared.Entries[$targetPath] = @{
                            fs_id = $newId
                            path = $targetPath
                            server_filename = $leaf
                            isdir = 0
                            size = [int64]$finalBytes.Length
                            server_mtime = [int64]1733000200
                            md5 = 'uploaded'
                            bytes = $finalBytes
                        }
                    }
                    Write-JsonResponse $resp 200 @{ errno = 0; fs_id = $newId; path = $targetPath }
                } elseif ($path -eq '/api/filemanager') {
                    $opera = [string]$qs['opera']
                    $raw = [System.Text.Encoding]::UTF8.GetString((Read-RequestBytes $req))
                    $form = Parse-FormBody $raw
                    $listObj = ConvertFrom-Json $form['filelist']
                    if ($opera -eq 'delete') {
                        foreach ($p in @($listObj)) {
                            $pStr = [string]$p
                            foreach ($k in @($Shared.Entries.Keys)) {
                                if ($k -eq $pStr -or $k.StartsWith("$pStr/")) {
                                    $Shared.Entries.Remove($k)
                                }
                            }
                        }
                    } elseif ($opera -eq 'rename' -or $opera -eq 'move') {
                        foreach ($op in @($listObj)) {
                            $src = [string]$op.path
                            $newName = [string]$op.newname
                            $destDir = if ($opera -eq 'rename') {
                                $ls = $src.LastIndexOf('/')
                                if ($ls -le 0) { '/' } else { $src.Substring(0, $ls) }
                            } else {
                                [string]$op.dest
                            }
                            $dst = if ($destDir -eq '/') { "/$newName" } else { "$destDir/$newName" }
                            if ($Shared.Entries.ContainsKey($src)) {
                                $item = $Shared.Entries[$src]
                                $Shared.Entries.Remove($src)
                                $item.path = $dst
                                $item.server_filename = $newName
                                $Shared.Entries[$dst] = $item
                            }
                        }
                    }
                    Write-JsonResponse $resp 200 @{ errno = 0 }
                } else {
                    $resp.StatusCode = 404
                    $resp.ContentLength64 = 0
                }
            } catch {
                $Shared.LastRequestError = $_.Exception.Message
                try { $resp.StatusCode = 500; $resp.ContentLength64 = 0 } catch { }
            } finally {
                try { $resp.Close() } catch { }
            }
        }
    })
    $mockAsync = $mockPs.BeginInvoke()

    # Configure DPAPI bridge home & session pointing at mock TeraBox server
    $homeDir = Get-TeraBoxBridgeHomeDirectory -AccountId $accountId
    $mockSession = @{
        Secret = 'ndus=mock_e2e_cookie_token'
        BaseUrl = "http://127.0.0.1:$mockPort"
        UserAgent = 'NSCloudDrive-E2E/1.0'
        JsToken = 'e2e_jstoken'
    }
    [void](Set-TeraBoxBridgeSecrets -Session $mockSession -HomeDirectory $homeDir)

    # Start the built-in TeraBox WebDAV bridge process
    $bridgeStatus = Start-TeraBoxBridge -SessionOverride $mockSession -AccountId $accountId -Port $bridgePort -WaitTimeoutSec 15
    if (-not $bridgeStatus.Success) {
        throw 'Start-TeraBoxBridge did not return Success = $true.'
    }
    Write-Output "  [PASS] Built-in bridge started on port $bridgePort (PID $($bridgeStatus.ProcessId))"

    # Verify health & status endpoints
    if (-not (Test-TeraBoxBridgeHealth -Port $bridgePort -BridgePassword $bridgeStatus.Password)) {
        throw 'Test-TeraBoxBridgeHealth failed for running built-in bridge.'
    }
    $status = Get-TeraBoxBridgeStatus -AccountId $accountId -Port $bridgePort -BridgePassword $bridgeStatus.Password
    if (-not $status.Success -or $status.User -ne 'e2e_mock_user' -or $status.QuotaTotal -ne 1099511627776) {
        throw "Unexpected Get-TeraBoxBridgeStatus output: $($status | ConvertTo-Json -Compress)"
    }
    Write-Output '  [PASS] Bridge health and status endpoints verified'

    # Configure rclone WebDAV env vars and run real rclone operations
    $rcloneEnv = Get-TeraBoxBridgeRcloneEnvironment -BridgePassword $bridgeStatus.Password -Port $bridgePort -RcloneBinary $rcloneBinary -RemoteName 'terabox'
    $emptyRcloneConf = Join-Path $testRoot 'empty-rclone.conf'
    [System.IO.File]::WriteAllText($emptyRcloneConf, '', [System.Text.Encoding]::ASCII)

    function Invoke-TestRclone {
        param([Parameter(Mandatory = $true)][string[]]$Arguments)
        $prevEap = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            $rawOut = & $rcloneBinary '--config' $emptyRcloneConf @Arguments 2>&1
            $exitCode = $LASTEXITCODE
        } finally {
            $ErrorActionPreference = $prevEap
        }
        $lines = @($rawOut | ForEach-Object {
            if ($_ -is [System.Management.Automation.ErrorRecord]) { $_.ToString() } else { [string]$_ }
        })
        if ($exitCode -ne 0) {
            throw "rclone $($Arguments -join ' ') failed with exit code ${exitCode}: $($lines -join "`n")"
        }
        return ,$lines
    }

    $savedEnv = @{}
    foreach ($k in $rcloneEnv.Keys) {
        $savedEnv[$k] = [System.Environment]::GetEnvironmentVariable($k, 'Process')
        [System.Environment]::SetEnvironmentVariable($k, $rcloneEnv[$k], 'Process')
    }

    try {
        $lsOut = Invoke-TestRclone -Arguments @('lsf', 'terabox:')
        if ($lsOut -notcontains 'readme.txt') {
            throw "rclone lsf missed readme.txt: $($lsOut -join ', ')"
        }

        $aboutJsonText = (Invoke-TestRclone -Arguments @('about', 'terabox:', '--json')) -join "`n"
        $aboutObj = $aboutJsonText | ConvertFrom-Json
        if ([int64]$aboutObj.total -ne 1099511627776 -or [int64]$aboutObj.used -ne 17 -or [int64]$aboutObj.free -ne 1099511627759) {
            throw "Unexpected rclone about quota output: $aboutJsonText"
        }
        Write-Output '  [PASS] rclone WebDAV about quota verified (exact Total/Used/Free)'

        $rangeOut = Invoke-TestRclone -Arguments @('cat', 'terabox:readme.txt', '--offset', '5', '--count', '4')
        if (($rangeOut -join '') -ne 'From') {
            throw "rclone range cat mismatch: expected 'From', got '$($rangeOut -join '')'"
        }
        Write-Output '  [PASS] rclone WebDAV listing and HTTP Range download verified'

        [void](Invoke-TestRclone -Arguments @('mkdir', 'terabox:E2EFolder'))

        $localFile = Join-Path $workDir 'sample.bin'
        $payloadBytes = [System.Text.Encoding]::UTF8.GetBytes(('NSCloudDrive-Bridge-Payload-' * 500))
        [System.IO.File]::WriteAllBytes($localFile, $payloadBytes)

        [void](Invoke-TestRclone -Arguments @('copyto', $localFile, 'terabox:E2EFolder/sample.bin'))

        $downFile = Join-Path $workDir 'downloaded.bin'
        [void](Invoke-TestRclone -Arguments @('copyto', 'terabox:E2EFolder/sample.bin', $downFile))

        $downBytes = [System.IO.File]::ReadAllBytes($downFile)
        if ($downBytes.Length -ne $payloadBytes.Length -or [System.Linq.Enumerable]::SequenceEqual($payloadBytes, $downBytes) -eq $false) {
            throw 'Downloaded payload bytes did not match uploaded bytes.'
        }
        Write-Output '  [PASS] rclone WebDAV upload (precreate/superfile2/create) and full download verified'

        [void](Invoke-TestRclone -Arguments @('moveto', 'terabox:E2EFolder/sample.bin', 'terabox:E2EFolder/Sample.bin'))

        $caseFolderList = Invoke-TestRclone -Arguments @('lsf', 'terabox:E2EFolder')
        if ($caseFolderList -cnotcontains 'Sample.bin') {
            throw "rclone case-only moveto did not produce Sample.bin: $($caseFolderList -join ', ')"
        }

        [void](Invoke-TestRclone -Arguments @('moveto', 'terabox:E2EFolder/Sample.bin', 'terabox:E2EFolder/renamed.bin'))

        $folderList = Invoke-TestRclone -Arguments @('lsf', 'terabox:E2EFolder')
        if ($folderList -notcontains 'renamed.bin') {
            throw "rclone moveto result missing renamed.bin: $($folderList -join ', ')"
        }

        # Verify path traversal in WebDAV Destination returns HTTP 400 (not 500)
        Add-Type -AssemblyName System.Net.Http -ErrorAction SilentlyContinue
        $httpClient = [System.Net.Http.HttpClient]::new()
        try {
            $moveReq = [System.Net.Http.HttpRequestMessage]::new([System.Net.Http.HttpMethod]::new('MOVE'), "http://127.0.0.1:$bridgePort/E2EFolder/renamed.bin")
            $moveReq.Headers.TryAddWithoutValidation('Authorization', 'Basic ' + [Convert]::ToBase64String([System.Text.Encoding]::ASCII.GetBytes("cpx:$($bridgeStatus.Password)"))) | Out-Null
            $moveReq.Headers.TryAddWithoutValidation('Destination', '/E2EFolder/../escape.txt') | Out-Null
            $moveResp = $httpClient.SendAsync($moveReq).GetAwaiter().GetResult()
            $badStatus = [int]$moveResp.StatusCode
            $moveResp.Dispose()
            $moveReq.Dispose()
            if ($badStatus -ne 400) {
                throw "Expected HTTP 400 for path traversal Destination, got $badStatus"
            }

            # Verify /main web token extraction (bdstoken + web=1) and errno 4000023 -> HTTP 403 surface
            if ([int]$shared.MainHits -lt 1) {
                throw "Expected bridge upload to fetch /main tokens at least once, got MainHits=$($shared.MainHits)"
            }
            $preQueries = @($shared.PrecreateQueries.ToArray())
            if (-not ($preQueries | Where-Object { $_ -match 'web=1' -and $_ -match 'bdstoken=e2ebds9876543210fedcba9876543210' })) {
                throw "Expected /api/precreate query to include web=1 and bdstoken from /main, got: $($preQueries -join '; ')"
            }
            $beforeVerifyMainHits = [int]$shared.MainHits
            $verifyPutReq = [System.Net.Http.HttpRequestMessage]::new([System.Net.Http.HttpMethod]::Put, "http://127.0.0.1:$bridgePort/verify_blocked.txt")
            $verifyPutReq.Headers.TryAddWithoutValidation('Authorization', 'Basic ' + [Convert]::ToBase64String([System.Text.Encoding]::ASCII.GetBytes("cpx:$($bridgeStatus.Password)"))) | Out-Null
            $verifyPutReq.Content = [System.Net.Http.ByteArrayContent]::new([System.Text.Encoding]::UTF8.GetBytes('blocked-verify-test'))
            $verifyPutResp = $httpClient.SendAsync($verifyPutReq).GetAwaiter().GetResult()
            $verifyStatus = [int]$verifyPutResp.StatusCode
            $verifyPutResp.Dispose()
            $verifyPutReq.Dispose()
            if ($verifyStatus -ne 403) {
                throw "Expected HTTP 403 when TeraBox /api/precreate returns errno 4000023, got $verifyStatus"
            }
            if ([int]$shared.MainHits -le $beforeVerifyMainHits) {
                throw "Expected bridge to force-refresh /main before failing errno 4000023 (before=$beforeVerifyMainHits, after=$($shared.MainHits))"
            }
            $verifyBridgeStatus = Get-TeraBoxBridgeStatus -AccountId $accountId -Port $bridgePort -BridgePassword $bridgeStatus.Password
            if ([string]$verifyBridgeStatus.LastError -notmatch '4000023') {
                throw "Expected bridge LastError to record errno 4000023 verification failure, got '$($verifyBridgeStatus.LastError)'"
            }
            Write-Output '  [PASS] Bridge /main token refresh (bdstoken + web=1) and errno 4000023 HTTP 403 handling verified'
        } finally {
            $httpClient.Dispose()
        }

        [void](Invoke-TestRclone -Arguments @('deletefile', 'terabox:E2EFolder/renamed.bin'))
        [void](Invoke-TestRclone -Arguments @('rmdir', 'terabox:E2EFolder'))
        Write-Output '  [PASS] rclone WebDAV mkdir, moveto, deletefile, and rmdir verified'
    } finally {
        foreach ($k in $savedEnv.Keys) {
            [System.Environment]::SetEnvironmentVariable($k, $savedEnv[$k], 'Process')
        }
    }

    # Multi-tenant verification: register a second TeraBox account inside the SAME bridge process
    $secondSession = @{
        Secret = 'ndus=mock_second_cookie'
        BaseUrl = "http://127.0.0.1:$mockPort"
        UserAgent = 'NSCloudDrive-E2E-Second/1.0'
        JsToken = 'e2e_jstoken_2'
    }
    $secondBridgeStatus = Start-TeraBoxBridge -SessionOverride $secondSession -AccountId $secondAccountId -Port $secondBridgePort -WaitTimeoutSec 15
    if (-not $secondBridgeStatus.Success) {
        throw 'Start-TeraBoxBridge failed for second multi-tenant account.'
    }
    if ($secondBridgeStatus.ProcessId -ne $bridgeStatus.ProcessId) {
        throw "Expected single shared multi-tenant bridge process PID $($bridgeStatus.ProcessId), got $($secondBridgeStatus.ProcessId)."
    }
    if ($secondBridgeStatus.Password -eq $bridgeStatus.Password) {
        throw 'Multi-tenant accounts must not share bridge passwords.'
    }

    $daemonHealth = Get-TeraBoxBridgeDaemonHealthInfo -TimeoutSec 2
    if (-not $daemonHealth -or $daemonHealth.mode -ne 'multi-tenant' -or [int]$daemonHealth.tenantCount -ne 2) {
        throw "Unexpected multi-tenant daemon health snapshot: $($daemonHealth | ConvertTo-Json -Compress)"
    }

    $secondStatus = Get-TeraBoxBridgeStatus -AccountId $secondAccountId -Port $secondBridgePort -BridgePassword $secondBridgeStatus.Password
    if (-not $secondStatus.Success -or $secondStatus.User -ne 'e2e_second_user' -or -not $secondStatus.IsPremium) {
        throw "Unexpected second tenant status: $($secondStatus | ConvertTo-Json -Compress)"
    }

    # Verify cross-account Basic Auth rejection (account 1 password cannot access account 2)
    if (Test-TeraBoxBridgeHealth -Port $secondBridgePort -BridgePassword $bridgeStatus.Password -TimeoutSec 1) {
        throw 'Cross-account password must be rejected by second tenant listener.'
    }

    # Verify rclone sees isolated namespace on second tenant while first tenant stays live
    $secondEnv = Get-TeraBoxBridgeRcloneEnvironment -BridgePassword $secondBridgeStatus.Password -Port $secondBridgePort -RcloneBinary $rcloneBinary -RemoteName 'terabox2'
    $savedSecondEnv = @{}
    foreach ($k in $secondEnv.Keys) {
        $savedSecondEnv[$k] = [System.Environment]::GetEnvironmentVariable($k, 'Process')
        [System.Environment]::SetEnvironmentVariable($k, $secondEnv[$k], 'Process')
    }
    try {
        $lsSecond = Invoke-TestRclone -Arguments @('lsf', 'terabox2:')
        if ($lsSecond -notcontains 'second_only.txt' -or $lsSecond -contains 'readme.txt') {
            throw "Second tenant rclone listing leaked or missed expected entries: $($lsSecond -join ', ')"
        }
    } finally {
        foreach ($k in $savedSecondEnv.Keys) {
            [System.Environment]::SetEnvironmentVariable($k, $savedSecondEnv[$k], 'Process')
        }
    }
    Write-Output "  [PASS] Multi-tenant single-process isolation verified (2 tenants on PID $($bridgeStatus.ProcessId))"

    # Stop first tenant cleanly and verify second tenant stays healthy in the SAME process
    [void](Stop-TeraBoxBridge -AccountId $accountId -Port $bridgePort -BridgePassword $bridgeStatus.Password)
    Start-Sleep -Milliseconds 300
    if (Test-TeraBoxBridgeHealth -Port $bridgePort -BridgePassword $bridgeStatus.Password -TimeoutSec 1) {
        throw 'First tenant remained healthy after Stop-TeraBoxBridge.'
    }
    if (-not (Test-TeraBoxBridgeHealth -Port $secondBridgePort -BridgePassword $secondBridgeStatus.Password -TimeoutSec 2)) {
        throw 'Second tenant stopped unexpectedly when stopping first tenant.'
    }
    $daemonAfterFirstStop = Get-TeraBoxBridgeDaemonHealthInfo -TimeoutSec 2
    if (-not $daemonAfterFirstStop -or [int]$daemonAfterFirstStop.tenantCount -ne 1) {
        throw "Expected tenantCount=1 after stopping first tenant, got: $($daemonAfterFirstStop | ConvertTo-Json -Compress)"
    }

    # Stop last tenant and verify shared daemon process exits cleanly
    [void](Stop-TeraBoxBridge -AccountId $secondAccountId -Port $secondBridgePort -BridgePassword $secondBridgeStatus.Password)
    Start-Sleep -Milliseconds 400
    if (Test-TeraBoxBridgeHealth -Port $secondBridgePort -BridgePassword $secondBridgeStatus.Password -TimeoutSec 1) {
        throw 'Second tenant remained healthy after Stop-TeraBoxBridge.'
    }
    $stillRunningDaemon = Get-Process -Id ([int]$bridgeStatus.ProcessId) -ErrorAction SilentlyContinue
    if ($stillRunningDaemon) {
        throw "Multi-tenant daemon PID $($bridgeStatus.ProcessId) remained running after last tenant stopped."
    }
    Write-Output '  [PASS] Per-tenant shutdown and last-tenant daemon auto-exit verified'

    if ($shared.LastRequestError) {
        throw "Mock server reported unexpected error: $($shared.LastRequestError)"
    }
} finally {
    try { Stop-TeraBoxBridge -AccountId $accountId -Port $bridgePort | Out-Null } catch { }
    try { Stop-TeraBoxBridge -AccountId $secondAccountId -Port $secondBridgePort | Out-Null } catch { }
    $mockStopEvent.Set()
    try { if ($mockListener) { $mockListener.Stop(); $mockListener.Close() } } catch { }
    try { if ($mockPs) { $mockPs.Dispose() } } catch { }
    try { if ($mockRunspace) { $mockRunspace.Close(); $mockRunspace.Dispose() } } catch { }
    $mockStopEvent.Dispose()

    $env:CPX_EXE_PATH = $origCpxExePath
    $env:LOCALAPPDATA = $origLocalAppData
    try {
        if (Test-Path -LiteralPath $testRoot) {
            Remove-Item -Recurse -Force -LiteralPath $testRoot -ErrorAction SilentlyContinue
        }
    } catch { }
}

Write-Output 'All TeraBox WebDAV Bridge E2E tests passed.'
