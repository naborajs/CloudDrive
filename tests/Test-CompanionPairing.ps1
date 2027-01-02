Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Write-Output 'Testing Companion Pairing Service...'

$repoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'src\services\SettingsManager.ps1')
. (Join-Path $repoRoot 'src\services\CompanionPairingService.ps1')

$passed = 0
function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw "ASSERT FAILED: $Message" }
    $script:passed++
    Write-Output "  [PASS] $Message"
}

$defaults = Get-DefaultSettings
Assert-True ($defaults.Contains('CompanionEnabled') -and $defaults.CompanionEnabled -eq $false) 'CompanionEnabled defaults to false'
Assert-True ($defaults.Contains('CompanionAllowedFolders')) 'CompanionAllowedFolders exists in defaults'

$tmpRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('nscd_pair_' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
$okFolder = Join-Path $tmpRoot 'Docs'
$credFolder = Join-Path (Join-Path $tmpRoot 'NSCloudDrive') 'credentials'
$cfgFolder = Join-Path (Join-Path $tmpRoot 'ns-clouddrive') 'config'
$stateFolder = Join-Path (Join-Path $tmpRoot 'ns-clouddrive') 'state'
$sshFolder = Join-Path $tmpRoot '.ssh'
[void](New-Item -ItemType Directory -Path $okFolder -Force)
[void](New-Item -ItemType Directory -Path $credFolder -Force)
[void](New-Item -ItemType Directory -Path $cfgFolder -Force)
[void](New-Item -ItemType Directory -Path $stateFolder -Force)
[void](New-Item -ItemType Directory -Path $sshFolder -Force)
try {
    # Exercise the real encoder with TEMP unset. Isolate the OS temp directory
    # so cleanup is checked without inspecting unrelated files.
    $pythonExe = Resolve-CompanionPythonExe
    if (-not [string]::IsNullOrWhiteSpace($pythonExe)) {
        & $pythonExe -c "import importlib.util; raise SystemExit(0 if importlib.util.find_spec('PIL') else 1)"
        if ($LASTEXITCODE -eq 0) {
            $savedTemp = @{}
            foreach ($name in @('TEMP', 'TMP', 'TMPDIR')) {
                $savedTemp[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
            }
            $qrTemp = Join-Path $tmpRoot 'qr-temp'
            [void](New-Item -ItemType Directory -Path $qrTemp)
            try {
                Remove-Item Env:TEMP -ErrorAction SilentlyContinue
                $env:TMP = $qrTemp
                $env:TMPDIR = $qrTemp
                Assert-True (([IO.Path]::GetFullPath([IO.Path]::GetTempPath())).TrimEnd([IO.Path]::DirectorySeparatorChar) -eq $qrTemp) 'QR test uses isolated OS temp directory'
                $qrOutput = Join-Path $tmpRoot 'qr-without-env-temp.png'
                Assert-True (New-CompanionQrPng -PayloadJson '{"test":"temp-regression"}' -OutputPath $qrOutput) 'QR generation succeeds with TEMP unset'
                $signature = [IO.File]::ReadAllBytes($qrOutput)[0..7]
                Assert-True (($signature -join ',') -eq '137,80,78,71,13,10,26,10') 'Encoder produced a PNG'
                Assert-True (@(Get-ChildItem -LiteralPath $qrTemp -Force).Count -eq 0) 'Temporary payload cleaned after success'

                $invalidOutput = Join-Path (Join-Path $tmpRoot 'missing-directory') 'qr.png'
                Assert-True (-not (New-CompanionQrPng -PayloadJson '{"test":"temp-regression"}' -OutputPath $invalidOutput)) 'Encoder failure returns false'
                Assert-True (@(Get-ChildItem -LiteralPath $qrTemp -Force).Count -eq 0) 'Temporary payload cleaned after encoder failure'
            } finally {
                foreach ($name in @('TEMP', 'TMP', 'TMPDIR')) {
                    if ($null -eq $savedTemp[$name]) {
                        Remove-Item -LiteralPath "Env:$name" -ErrorAction SilentlyContinue
                    } else {
                        [Environment]::SetEnvironmentVariable($name, $savedTemp[$name], 'Process')
                    }
                }
            }
            foreach ($name in @('TEMP', 'TMP', 'TMPDIR')) {
                if ($null -eq $savedTemp[$name]) {
                    Assert-True (-not (Test-Path -LiteralPath "Env:$name")) "$name remains absent after QR test"
                } else {
                    Assert-True ([Environment]::GetEnvironmentVariable($name, 'Process') -ceq $savedTemp[$name]) "$name restored after QR test"
                }
            }
        } else {
            Write-Output '  [SKIP] QR runtime regression (Pillow unavailable)'
        }
    } else {
        Write-Output '  [SKIP] QR runtime regression (Python unavailable)'
    }

    Assert-True (Test-CompanionAllowedFolderSafe -FolderPath $okFolder) 'Allows normal user folder'
    Assert-True (-not (Test-CompanionAllowedFolderSafe -FolderPath $credFolder)) 'Blocks NSCloudDrive credentials directory'
    Assert-True (-not (Test-CompanionAllowedFolderSafe -FolderPath $cfgFolder)) 'Blocks ns-clouddrive config directory'
    Assert-True (-not (Test-CompanionAllowedFolderSafe -FolderPath $stateFolder)) 'Blocks ns-clouddrive state directory'
    Assert-True (-not (Test-CompanionAllowedFolderSafe -FolderPath $sshFolder)) 'Blocks .ssh directory'
    Assert-True (-not (Test-CompanionAllowedFolderSafe -FolderPath '/etc')) 'Blocks POSIX /etc directory on all OSes'
    Assert-True (-not (Test-CompanionAllowedFolderSafe -FolderPath 'C:\Windows\System32')) 'Blocks Windows System32 directory'

    # Windows NTFS junction escape test (best-effort; runs on Windows without admin rights)
    if ([System.Environment]::OSVersion.Platform -ne [System.PlatformID]::Unix) {
        $juncPath = Join-Path $tmpRoot 'SneakyJunction'
        try {
            New-Item -ItemType Junction -Path $juncPath -Target $credFolder -ErrorAction Stop | Out-Null
            Assert-True (-not (Test-CompanionAllowedFolderSafe -FolderPath $juncPath)) 'Blocks NTFS junction targeting credentials directory'
        } catch {
            Write-Output "  [SKIP] Junction test unavailable: $($_.Exception.Message)"
        }
    }

    $preview = New-CompanionPairingPreview -Port 54321 -AllowedFolders @($okFolder, $credFolder)
    Assert-True ($preview.Pin -match '^[0-9]{6}$') 'Generates 6-digit confirmation PIN'
    Assert-True (@($preview.AllowedFolders).Count -eq 1) 'Filters forbidden folder out of pairing preview'

    # Paired devices read & revoke
    $stateDir = Join-Path $tmpRoot 'state'
    [void](New-Item -ItemType Directory -Path $stateDir -Force)
    $devFile = Join-Path $stateDir 'paired-devices.json'
    $devId = [Guid]::NewGuid().ToString('D')
    $sample = [ordered]@{
        $devId = [ordered]@{
            id = $devId
            name = 'Pixel 9'
            mode = 'pc-bridge'
            tokenHash = ('a' * 64)
            pairedAt = '2026-12-24T12:00:00Z'
            lastSeenAt = '2026-12-24T12:00:00Z'
        }
    }
    [System.IO.File]::WriteAllText($devFile, ($sample | ConvertTo-Json -Depth 4), [System.Text.UTF8Encoding]::new($false))
    $listed = @(Get-CompanionPairedDevices -DataDirectoryOverride $tmpRoot)
    Assert-True ($listed.Count -eq 1 -and $listed[0].Name -eq 'Pixel 9') 'Reads paired device metadata safely'
    Assert-True (-not ($listed[0].Contains('tokenHash'))) 'Never exposes tokenHash in device list'
    Assert-True (Remove-CompanionPairedDevice -DeviceId $devId -DataDirectoryOverride $tmpRoot) 'Revokes paired device'
    Assert-True (@(Get-CompanionPairedDevices -DataDirectoryOverride $tmpRoot).Count -eq 0) 'Device list empty after revocation'

    # ASCII check on main UI
    $uiPath = Join-Path $repoRoot 'src\NSCloudDrive.ps1'
    $nonAscii = @([System.IO.File]::ReadAllBytes($uiPath) | Where-Object { $_ -gt 127 }).Count
    Assert-True ($nonAscii -eq 0) 'src/NSCloudDrive.ps1 remains 100% 7-bit ASCII'

    Write-Output "  [PASS] Companion pairing suite passed ($passed assertions)."
} finally {
    if (Test-Path -LiteralPath $tmpRoot) { Remove-Item -LiteralPath $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue }
}
