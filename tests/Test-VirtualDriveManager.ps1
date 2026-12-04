Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot '..\src\services\VirtualDriveManager.ps1')

function Save-TestFunctionState([string]$Name) {
    $cmd = Get-Command -Name $Name -CommandType Function -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd) {
        return @{ Exists = $true; ScriptBlock = $cmd.ScriptBlock }
    }
    return @{ Exists = $false; ScriptBlock = $null }
}

function Restore-TestFunctionState([string]$Name, [hashtable]$SavedState) {
    $funcPath = "Function:\$Name"
    if ($SavedState -and $SavedState.Exists) {
        Set-Item -Path $funcPath -Value $SavedState.ScriptBlock
    } else {
        Remove-Item -Path $funcPath -ErrorAction SilentlyContinue
    }
}

Write-Output 'Testing VirtualDriveManager...'
$onLinux = Test-IsLinuxOperatingSystem

# 1. Test binary discovery with temp fixtures and isolated environment/data root
$rcloneSandbox = Join-Path ([System.IO.Path]::GetTempPath()) ('vdm_rclone_test_' + [Guid]::NewGuid().ToString('N'))
$mockDataRoot = Join-Path $rcloneSandbox 'data'
$emptyPathDir = Join-Path $rcloneSandbox 'empty_path'
$pathToolDir = Join-Path $rcloneSandbox 'path_tool'
$customRcloneDir = Join-Path $rcloneSandbox 'custom'
[void][System.IO.Directory]::CreateDirectory($mockDataRoot)
[void][System.IO.Directory]::CreateDirectory($emptyPathDir)
[void][System.IO.Directory]::CreateDirectory($pathToolDir)
[void][System.IO.Directory]::CreateDirectory($customRcloneDir)

$oldRcloneEnv = $env:RCLONE_EXE_PATH
$oldLocalAppData = $env:LOCALAPPDATA
$oldUserProfile = $env:USERPROFILE
$oldPathEnv = $env:PATH
$savedDataRootFunc = Save-TestFunctionState 'Get-NSCloudDriveDataRoot'
$global:TestVdmDataRoot = $mockDataRoot
try {
    Set-Item -Path Function:\Get-NSCloudDriveDataRoot -Value { return [string]$global:TestVdmDataRoot }
    $env:RCLONE_EXE_PATH = $null
    $env:LOCALAPPDATA = $rcloneSandbox
    $env:USERPROFILE = $rcloneSandbox
    $env:PATH = $emptyPathDir

    if (-not $onLinux) {
        $missingRclone = Find-RcloneBinary
        if ($null -ne $missingRclone) {
            throw "Expected Find-RcloneBinary to return null when unconfigured, got: $missingRclone"
        }
        if ($null -ne (Get-VerifiedRclonePath)) {
            throw 'Expected Get-VerifiedRclonePath to return null when unconfigured'
        }
    }

    $dataToolPath = if ($onLinux) {
        Join-Path $mockDataRoot 'tools/rclone/rclone'
    } else {
        Join-Path $mockDataRoot 'tools\rclone\rclone.exe'
    }
    [void][System.IO.Directory]::CreateDirectory((Split-Path -Path $dataToolPath -Parent))
    [System.IO.File]::WriteAllText($dataToolPath, 'mock-rclone-data-root')

    if (-not $onLinux) {
        $discoveredFromDataRoot = Find-RcloneBinary
        if ($discoveredFromDataRoot -ne $dataToolPath) {
            throw "Expected Find-RcloneBinary to discover data-root fixture '$dataToolPath', got '$discoveredFromDataRoot'"
        }
        if ((Get-VerifiedRclonePath) -ne $dataToolPath) {
            throw 'Get-VerifiedRclonePath did not return verified data-root fixture'
        }
    }

    $envRcloneFile = Join-Path $customRcloneDir $(if ($onLinux) { 'rclone-env' } else { 'rclone-env.exe' })
    [System.IO.File]::WriteAllText($envRcloneFile, 'mock-rclone-env')
    $env:RCLONE_EXE_PATH = $envRcloneFile
    $discoveredFromEnv = Find-RcloneBinary
    if ($discoveredFromEnv -ne $envRcloneFile) {
        throw "Expected Find-RcloneBinary to prioritize RCLONE_EXE_PATH '$envRcloneFile', got '$discoveredFromEnv'"
    }

    $customRcloneFile = Join-Path $customRcloneDir $(if ($onLinux) { 'rclone-custom' } else { 'rclone-custom.exe' })
    [System.IO.File]::WriteAllText($customRcloneFile, 'mock-rclone-custom')
    $discoveredFromCustom = Find-RcloneBinary -CustomPath $customRcloneFile
    if ($discoveredFromCustom -ne $customRcloneFile) {
        throw "Expected Find-RcloneBinary -CustomPath to return '$customRcloneFile', got '$discoveredFromCustom'"
    }
    if ((Get-VerifiedRclonePath -CustomPath $customRcloneFile) -ne $customRcloneFile) {
        throw 'Get-VerifiedRclonePath -CustomPath did not return custom fixture'
    }

    if (-not $onLinux) {
        Remove-Item -LiteralPath $dataToolPath -Force
        $env:RCLONE_EXE_PATH = $null
        $pathRcloneFile = Join-Path $pathToolDir 'rclone.exe'
        [System.IO.File]::WriteAllText($pathRcloneFile, 'mock-rclone-path')
        $env:PATH = $pathToolDir
        $discoveredFromPath = Find-RcloneBinary
        if ($discoveredFromPath -ne $pathRcloneFile) {
            throw "Expected Find-RcloneBinary to discover PATH fixture '$pathRcloneFile', got '$discoveredFromPath'"
        }
    }
} finally {
    Restore-TestFunctionState 'Get-NSCloudDriveDataRoot' $savedDataRootFunc
    $env:RCLONE_EXE_PATH = $oldRcloneEnv
    $env:LOCALAPPDATA = $oldLocalAppData
    $env:USERPROFILE = $oldUserProfile
    $env:PATH = $oldPathEnv
    Remove-Variable -Name TestVdmDataRoot -Scope Global -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $rcloneSandbox -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Output '  [PASS] Rclone binary discovery verified across data-root, env, custom, PATH, and missing fixtures'

# 2. Test WinFsp detection with temp DLL fixtures and mocked system dependencies
if (-not $onLinux) {
    $winfspSandbox = Join-Path ([System.IO.Path]::GetTempPath()) ('vdm_winfsp_test_' + [Guid]::NewGuid().ToString('N'))
    $customWinFspDir = Join-Path $winfspSandbox 'WinFspCustom'
    $customWinFspBin = Join-Path $customWinFspDir 'bin'
    $customWinFspDll = Join-Path $customWinFspBin 'winfsp-x64.dll'
    [void][System.IO.Directory]::CreateDirectory($customWinFspBin)

    $savedTestPathFunc = Save-TestFunctionState 'Test-Path'
    $savedGetItemPropertyFunc = Save-TestFunctionState 'Get-ItemProperty'
    $savedGetServiceFunc = Save-TestFunctionState 'Get-Service'

    $global:TestWinFspPathOverrides = @{
        'C:\Program Files (x86)\WinFsp\bin\winfsp-x64.dll' = $false
        'C:\Program Files\WinFsp\bin\winfsp-x64.dll'       = $false
        'HKLM:\Software\WOW6432Node\WinFsp'                = $false
        'HKLM:\Software\WinFsp'                            = $false
    }
    $global:TestWinFspRegInstallDirs = @{}
    $global:TestWinFspServiceMock = $null

    try {
        Set-Item -Path Function:\Test-Path -Value {
            [CmdletBinding(DefaultParameterSetName = 'Path')]
            param(
                [Parameter(ParameterSetName = 'Path', Position = 0)]
                [string[]]$Path,
                [Parameter(ParameterSetName = 'LiteralPath')]
                [string[]]$LiteralPath,
                [Microsoft.PowerShell.Commands.TestPathType]$PathType
            )
            $targets = if ($PSBoundParameters.ContainsKey('LiteralPath')) { $LiteralPath } else { $Path }
            foreach ($t in @($targets)) {
                if ($null -ne $t -and $global:TestWinFspPathOverrides.ContainsKey($t)) {
                    return [bool]$global:TestWinFspPathOverrides[$t]
                }
            }
            return (Microsoft.PowerShell.Management\Test-Path @PSBoundParameters)
        }
        Set-Item -Path Function:\Get-ItemProperty -Value {
            [CmdletBinding(DefaultParameterSetName = 'Path')]
            param(
                [Parameter(ParameterSetName = 'Path', Position = 0)]
                [string[]]$Path,
                [Parameter(ParameterSetName = 'LiteralPath')]
                [string[]]$LiteralPath,
                [string[]]$Name
            )
            $targets = if ($PSBoundParameters.ContainsKey('LiteralPath')) { $LiteralPath } else { $Path }
            foreach ($t in @($targets)) {
                if ($null -ne $t -and $global:TestWinFspRegInstallDirs.ContainsKey($t)) {
                    return [pscustomobject]@{ InstallDir = [string]$global:TestWinFspRegInstallDirs[$t] }
                }
            }
            return (Microsoft.PowerShell.Management\Get-ItemProperty @PSBoundParameters)
        }
        Set-Item -Path Function:\Get-Service -Value {
            [CmdletBinding()]
            param(
                [Parameter(Position = 0)]
                [string[]]$Name
            )
            foreach ($n in @($Name)) {
                if ($null -ne $n -and $n -eq 'WinFsp.Launcher') {
                    return $global:TestWinFspServiceMock
                }
            }
            return (Microsoft.PowerShell.Management\Get-Service @PSBoundParameters)
        }

        if (Test-WinFspInstalled) {
            throw 'Expected Test-WinFspInstalled to return false when all mocked probes are absent'
        }

        $global:TestWinFspPathOverrides['C:\Program Files\WinFsp\bin\winfsp-x64.dll'] = $true
        if (-not (Test-WinFspInstalled)) {
            throw 'Expected Test-WinFspInstalled to return true when Program Files WinFsp DLL is present'
        }
        $global:TestWinFspPathOverrides['C:\Program Files\WinFsp\bin\winfsp-x64.dll'] = $false

        [System.IO.File]::WriteAllText($customWinFspDll, 'mock-winfsp-dll')
        $global:TestWinFspPathOverrides['HKLM:\Software\WinFsp'] = $true
        $global:TestWinFspRegInstallDirs['HKLM:\Software\WinFsp'] = $customWinFspDir
        if (-not (Test-WinFspInstalled)) {
            throw 'Expected Test-WinFspInstalled to detect custom InstallDir DLL fixture via registry'
        }

        Remove-Item -LiteralPath $customWinFspDll -Force
        if (Test-WinFspInstalled) {
            throw 'Expected Test-WinFspInstalled to return false when custom InstallDir lacks winfsp-x64.dll'
        }
        $global:TestWinFspPathOverrides['HKLM:\Software\WinFsp'] = $false
        $global:TestWinFspRegInstallDirs.Clear()

        $global:TestWinFspServiceMock = [pscustomobject]@{ Name = 'WinFsp.Launcher'; Status = 'Running' }
        if (-not (Test-WinFspInstalled)) {
            throw 'Expected Test-WinFspInstalled to return true when WinFsp.Launcher service is Running'
        }

        $global:TestWinFspServiceMock = [pscustomobject]@{ Name = 'WinFsp.Launcher'; Status = 'Stopped' }
        if (Test-WinFspInstalled) {
            throw 'Expected Test-WinFspInstalled to return false when WinFsp.Launcher service is Stopped'
        }
    } finally {
        Restore-TestFunctionState 'Test-Path' $savedTestPathFunc
        Restore-TestFunctionState 'Get-ItemProperty' $savedGetItemPropertyFunc
        Restore-TestFunctionState 'Get-Service' $savedGetServiceFunc
        Remove-Variable -Name TestWinFspPathOverrides -Scope Global -ErrorAction SilentlyContinue
        Remove-Variable -Name TestWinFspRegInstallDirs -Scope Global -ErrorAction SilentlyContinue
        Remove-Variable -Name TestWinFspServiceMock -Scope Global -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $winfspSandbox -Recurse -Force -ErrorAction SilentlyContinue
    }
    Write-Output '  [PASS] WinFsp detection verified across absent, Program Files, custom registry DLL fixture, and service states'
} else {
    $linuxFuse = Test-WinFspInstalled
    if ($linuxFuse -isnot [bool]) {
        throw 'Test-WinFspInstalled must return a boolean on Linux'
    }
    Write-Output "  [PASS] Linux FUSE capability check verified (available=$linuxFuse)"
}

# 3. Test Drive Letter availability
$occupiedLetter = if ($env:SystemDrive) { $env:SystemDrive.TrimEnd(':', '\') } else { 'C' }
$unusedLetter = Get-NextAvailableDriveLetter 'T'
$unusedAvail = Test-DriveLetterAvailable $unusedLetter
$cAvail = Test-DriveLetterAvailable $occupiedLetter
if ($cAvail -ne $false) {
    throw "Expected ${occupiedLetter}: to be reported as unavailable/occupied"
}
if (-not $unusedAvail) {
    throw "Expected allocated letter ${unusedLetter}: to be reported as available"
}
if (Test-DriveLetterAvailable '') {
    throw 'Empty drive letter should be unavailable'
}
if (Test-DriveLetterAvailable 'INVALID') {
    throw 'Multi-character drive letter should be unavailable'
}
# Test formatting flexibility: 'C:\' and 'C:' should also be occupied
if (((Test-DriveLetterAvailable "${occupiedLetter}:\") -ne $false) -or ((Test-DriveLetterAvailable "${occupiedLetter}:") -ne $false)) {
    throw "Expected ${occupiedLetter}:\ and ${occupiedLetter}: to be recognized as occupied"
}
Write-Output "  [PASS] Drive letter checks verified (${unusedLetter}: available=$unusedAvail, ${occupiedLetter}: occupied)"

# 4. Test Mount arguments builder (Read-Write default, Read-Only, FixedDisk, RcPort, LogFile)
$mountArgs = Build-RcloneMountArguments -RemoteName 'gdrive' -DriveLetter 'T' -CacheDirectory $env:TEMP -ConfigPath ''
if ($mountArgs[0] -ne 'mount' -or
    $mountArgs[1] -ne 'gdrive:' -or
    $mountArgs[2] -ne 'T:\' -or
    $mountArgs -contains '--read-only' -or
    $mountArgs -notcontains '--vfs-cache-mode' -or
    $mountArgs -notcontains 'writes' -or
    $mountArgs -notcontains '5m' -or
    $mountArgs -notcontains '--network-mode' -or
    $mountArgs -notcontains '--ask-password=false' -or
    $mountArgs -notcontains '--dir-cache-time' -or
    $mountArgs -notcontains '--attr-timeout' -or
    $mountArgs -notcontains '--links') {
    throw "Mount arguments failed verification (should be read-write by default): $($mountArgs -join ' ')"
}

$roMountArgs = Build-RcloneMountArguments -RemoteName 'gdrive' -DriveLetter 'T' -CacheDirectory $env:TEMP -ConfigPath '' -ReadOnly -FixedDisk -RcPort 5599 -LogFile 'C:\Temp\rclone-gdrive.log'
if ($roMountArgs -notcontains '--read-only' -or
    $roMountArgs -contains '--network-mode' -or
    $roMountArgs -notcontains '--rc' -or
    $roMountArgs -notcontains '127.0.0.1:5599' -or
    $roMountArgs -notcontains 'C:\Temp\rclone-gdrive.log') {
    throw "Read-only / FixedDisk / RC mount arguments failed verification: $($roMountArgs -join ' ')"
}
Write-Output '  [PASS] Mount arguments builder (read-write default, read-only, fixed-disk, RC) verified'

# 5. Test VirtualDriveStatus, Find-ActiveMountProcess, Get-VirtualDriveRcPort, and ownership matching with mocked snapshot
$savedSnapshotFunc = Save-TestFunctionState 'Get-VirtualDriveMountProcessSnapshot'
$savedGetAccountsFunc = Save-TestFunctionState 'Get-CloudAccounts'
$global:TestVdmSnapshot = @{ Known = $true; Processes = @() }
$global:TestVdmAccounts = @()
try {
    Set-Item -Path Function:\Get-VirtualDriveMountProcessSnapshot -Value { return $global:TestVdmSnapshot }
    Set-Item -Path Function:\Get-CloudAccounts -Value { return $global:TestVdmAccounts }

    $status = Get-VirtualDriveStatus -DriveLetter $unusedLetter
    $hasMountedState = $false
    if ($status -is [System.Collections.IDictionary]) {
        $hasMountedState = $status.Contains('IsMounted')
    } elseif ($null -ne $status) {
        $hasMountedState = $null -ne $status.PSObject.Properties['IsMounted']
    }
    if (-not $hasMountedState -or $status.IsMounted -ne $false -or $status.ProcessRunning -ne $false) {
        throw "Get-VirtualDriveStatus must report unmounted state cleanly for unused letter ${unusedLetter}:"
    }

    if (-not (Test-MountProcessOwnership -CommandLine "rclone.exe mount gdrive: ${unusedLetter}: --log-file C:\Logs\rclone-gdrive_work.log" -DriveLetter $unusedLetter -MountKey 'gdrive_work')) {
        throw 'Test-MountProcessOwnership failed to match valid account command line'
    }
    if (Test-MountProcessOwnership -CommandLine "rclone.exe mount gdrive: ${unusedLetter}: --log-file C:\Logs\rclone-other.log" -DriveLetter $unusedLetter -MountKey 'gdrive_work') {
        throw 'Test-MountProcessOwnership must reject a different account mount log'
    }

    if ($onLinux) {
        $global:TestVdmSnapshot = @{
            Known = $true
            Processes = @(
                @{
                    ProcessId = 42420
                    Inspectable = $true
                    Arguments = @('/usr/bin/rclone', 'mount', 'gdrive:', '/tmp/CloudDrives/gdrive_work', '--log-file', '/tmp/logs/rclone-gdrive_work.log', '--rc-addr', '127.0.0.1:5612', '--read-only')
                    CommandLine = '/usr/bin/rclone mount gdrive: /tmp/CloudDrives/gdrive_work --log-file /tmp/logs/rclone-gdrive_work.log --rc-addr 127.0.0.1:5612 --read-only'
                }
            )
        }
    } else {
        $global:TestVdmSnapshot = @{
            Known = $true
            Processes = @(
                @{
                    ProcessId = 42420
                    Inspectable = $true
                    CommandLine = "`"C:\mock\rclone.exe`" mount gdrive: ${unusedLetter}: --config `"C:\mock\mount-gdrive_work.conf`" --log-file `"C:\mock\NSCloudDrive\logs\rclone-gdrive_work.log`" --rc --rc-addr 127.0.0.1:5612 --read-only"
                }
            )
        }
    }

    $foundProc = Find-ActiveMountProcess -DriveLetter $unusedLetter -MountKey 'gdrive_work'
    if (-not $foundProc -or [int]$foundProc.ProcessId -ne 42420 -or -not [bool]$foundProc.IsReadOnly -or [int]$foundProc.RcPort -ne 5612 -or [bool]$foundProc.OwnershipUnknown) {
        throw 'Find-ActiveMountProcess did not extract expected PID, ReadOnly, and RcPort from mocked snapshot'
    }
    $unrelatedProc = Find-ActiveMountProcess -DriveLetter $unusedLetter -MountKey 'gdrive_other'
    if ($null -ne $unrelatedProc) {
        throw 'Find-ActiveMountProcess must not match an unrelated account mount'
    }
    $resolvedRcPort = Get-VirtualDriveRcPort -DriveLetter $unusedLetter -AccountId 'gdrive_work' -ProviderId 'gdrive'
    if ($resolvedRcPort -ne 5612) {
        throw "Expected Get-VirtualDriveRcPort to return 5612, got $resolvedRcPort"
    }

    $activeStatus = Get-VirtualDriveStatus -DriveLetter $unusedLetter -ProviderId 'gdrive' -AccountId 'gdrive_work'
    if (-not $activeStatus.ProcessRunning -or [int]$activeStatus.ProcessId -ne 42420) {
        throw 'Get-VirtualDriveStatus did not reflect mocked active mount process metadata'
    }
    if ($onLinux) {
        if (-not $activeStatus.IsMounted -or -not $activeStatus.IsReadOnly) {
            throw 'Get-VirtualDriveStatus did not reflect mounted read-only state for mocked Linux mount'
        }
    } else {
        if ($activeStatus.IsMounted -ne $false -or $activeStatus.IsReadOnly -ne $false) {
            throw 'Get-VirtualDriveStatus must report IsMounted=false and IsReadOnly=false on Windows when no OS drive exists for mocked PID'
        }
    }

    $global:TestVdmSnapshot = @{ Known = $false; Processes = @() }
    $unknownProc = Find-ActiveMountProcess -DriveLetter $unusedLetter -MountKey 'gdrive_work'
    if (-not $unknownProc -or -not [bool]$unknownProc.OwnershipUnknown) {
        throw 'Find-ActiveMountProcess must fail closed with OwnershipUnknown when snapshot fails'
    }
    if ((Get-VirtualDriveRcPort -DriveLetter $unusedLetter -AccountId 'gdrive_work' -ProviderId 'gdrive') -ne 0) {
        throw 'Get-VirtualDriveRcPort must return 0 when process ownership is unknown'
    }
} finally {
    Restore-TestFunctionState 'Get-VirtualDriveMountProcessSnapshot' $savedSnapshotFunc
    Restore-TestFunctionState 'Get-CloudAccounts' $savedGetAccountsFunc
    Remove-Variable -Name TestVdmSnapshot -Scope Global -ErrorAction SilentlyContinue
    Remove-Variable -Name TestVdmAccounts -Scope Global -ErrorAction SilentlyContinue
    if ($script:ProviderDriveMapping.ContainsKey('gdrive_work')) {
        $script:ProviderDriveMapping.Remove('gdrive_work')
    }
}
Write-Output '  [PASS] Mount status, process ownership discovery, and fail-closed RC port lookup verified'

# 6. Test scoped Stop-VirtualDriveMount with mocked process/system dependencies (never touches real host mounts)
$savedGetCimFunc = Save-TestFunctionState 'Get-CimInstance'
$savedStopProcFunc = Save-TestFunctionState 'Stop-Process'
$savedStopAccountsFunc = Save-TestFunctionState 'Get-CloudAccounts'
$savedStopAccountFunc = Save-TestFunctionState 'Get-CloudAccount'
$savedClearMappingFunc = Save-TestFunctionState 'Clear-StaleDriveLetterMapping'
$savedStopBridgeFunc = Save-TestFunctionState 'Stop-TeraBoxBridge'
$savedResolveMountFunc = Save-TestFunctionState 'Resolve-ProviderMountPoint'

$global:TestStopCimProcesses = @()
$global:TestStoppedProcessIds = [System.Collections.Generic.List[int]]::new()
$global:TestClearedDriveLetters = [System.Collections.Generic.List[string]]::new()
$global:TestStopAccounts = @(
    @{ Id = 'gdrive_stop_test'; ProviderId = 'gdrive'; DriveLetter = $unusedLetter },
    @{ Id = 'gdrive_other_keep'; ProviderId = 'gdrive'; DriveLetter = 'Y' }
)
$stopSandbox = Join-Path ([System.IO.Path]::GetTempPath()) ('vdm_stop_test_' + [Guid]::NewGuid().ToString('N'))
$global:TestStopMountRoot = Join-Path $stopSandbox 'nonexistent_mount'
try {
    Set-Item -Path Function:\Get-CimInstance -Value {
        [CmdletBinding()]
        param(
            [Parameter(Position = 0)]
            [string]$ClassName,
            [string]$Filter
        )
        if ($ClassName -eq 'Win32_Process') {
            return @($global:TestStopCimProcesses)
        }
        return @()
    }
    Set-Item -Path Function:\Stop-Process -Value {
        [CmdletBinding()]
        param(
            [Parameter(Position = 0)]
            [int[]]$Id,
            [switch]$Force
        )
        foreach ($procId in @($Id)) {
            $global:TestStoppedProcessIds.Add([int]$procId)
            $global:TestStopCimProcesses = @($global:TestStopCimProcesses | Where-Object { [int]$_.ProcessId -ne [int]$procId })
        }
    }
    Set-Item -Path Function:\Get-CloudAccounts -Value { return $global:TestStopAccounts }
    Set-Item -Path Function:\Get-CloudAccount -Value {
        param([string]$AccountId = '')
        return ($global:TestStopAccounts | Where-Object { $_.Id -eq $AccountId } | Select-Object -First 1)
    }
    Set-Item -Path Function:\Clear-StaleDriveLetterMapping -Value {
        param([string]$DriveLetter = '', [string]$VolumeLabel = '')
        if ($DriveLetter) { $global:TestClearedDriveLetters.Add($DriveLetter) }
    }
    Set-Item -Path Function:\Stop-TeraBoxBridge -Value {
        [CmdletBinding()]
        param([string]$AccountId = '')
        return $true
    }
    Set-Item -Path Function:\Resolve-ProviderMountPoint -Value {
        param([string]$ProviderId = 'gdrive', [string]$AccountId = '', [string]$DriveLetter = '')
        return [string]$global:TestStopMountRoot
    }

    $emptyStopResult = Stop-VirtualDriveMount -AccountId 'gdrive_stop_test' -ProviderId 'gdrive' -DriveLetter $unusedLetter
    if (-not $emptyStopResult.Success -or -not $emptyStopResult.Verified -or $emptyStopResult.Stopped) {
        throw 'Scoped Stop-VirtualDriveMount expected to succeed cleanly when no matching mount exists'
    }

    if (-not $onLinux) {
        $global:TestStopCimProcesses = @(
            [pscustomobject]@{
                ProcessId = 999001
                Name = 'rclone.exe'
                CommandLine = "`"C:\mock\rclone.exe`" mount gdrive: ${unusedLetter}: --log-file `"C:\mock\NSCloudDrive\logs\rclone-gdrive_stop_test.log`""
            },
            [pscustomobject]@{
                ProcessId = 999002
                Name = 'rclone.exe'
                CommandLine = "`"C:\mock\rclone.exe`" mount gdrive: Y: --log-file `"C:\mock\NSCloudDrive\logs\rclone-gdrive_other_keep.log`""
            }
        )
        $scopedStopResult = Stop-VirtualDriveMount -AccountId 'gdrive_stop_test' -ProviderId 'gdrive' -DriveLetter $unusedLetter
        if (-not $scopedStopResult.Success -or -not $scopedStopResult.Verified -or -not $scopedStopResult.Stopped) {
            throw "Scoped Stop-VirtualDriveMount failed to stop matching mocked mount: $($scopedStopResult.Message)"
        }
        if (-not $global:TestStoppedProcessIds.Contains(999001) -or $global:TestStoppedProcessIds.Contains(999002)) {
            throw "Scoped Stop-VirtualDriveMount stopped wrong process set: $($global:TestStoppedProcessIds -join ',')"
        }
        if (-not $global:TestClearedDriveLetters.Contains($unusedLetter)) {
            throw "Expected Clear-StaleDriveLetterMapping to be invoked for scoped letter $unusedLetter"
        }
    }
} finally {
    Restore-TestFunctionState 'Get-CimInstance' $savedGetCimFunc
    Restore-TestFunctionState 'Stop-Process' $savedStopProcFunc
    Restore-TestFunctionState 'Get-CloudAccounts' $savedStopAccountsFunc
    Restore-TestFunctionState 'Get-CloudAccount' $savedStopAccountFunc
    Restore-TestFunctionState 'Clear-StaleDriveLetterMapping' $savedClearMappingFunc
    Restore-TestFunctionState 'Stop-TeraBoxBridge' $savedStopBridgeFunc
    Restore-TestFunctionState 'Resolve-ProviderMountPoint' $savedResolveMountFunc
    Remove-Variable -Name TestStopCimProcesses -Scope Global -ErrorAction SilentlyContinue
    Remove-Variable -Name TestStoppedProcessIds -Scope Global -ErrorAction SilentlyContinue
    Remove-Variable -Name TestClearedDriveLetters -Scope Global -ErrorAction SilentlyContinue
    Remove-Variable -Name TestStopAccounts -Scope Global -ErrorAction SilentlyContinue
    Remove-Variable -Name TestStopMountRoot -Scope Global -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $stopSandbox -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Output '  [PASS] Scoped Stop-VirtualDriveMount isolation and mocked cleanup verified'

# 7. Test Get-NextAvailableDriveLetter
$nextLetter = Get-NextAvailableDriveLetter 'T'
if (-not (Test-DriveLetterAvailable $nextLetter)) {
    throw "Returned drive letter $nextLetter should be available"
}
# When C is preferred, must fall back to an available letter
$fallbackFromC = Get-NextAvailableDriveLetter $occupiedLetter
if ($fallbackFromC -eq $occupiedLetter) {
    throw "Preferred occupied drive letter $occupiedLetter should have resulted in an alternate available letter"
}
if (-not (Test-DriveLetterAvailable $fallbackFromC)) {
    throw "Fallback drive letter $fallbackFromC should be available"
}
Write-Output '  [PASS] Next available drive letter allocation and conflict resolution verified'

# 8. Test Volume labels in Build-RcloneMountArguments
$gdMountArgs = Build-RcloneMountArguments -RemoteName 'gdrive' -DriveLetter 'G' -CacheDirectory $env:TEMP -ConfigPath ''
if ($gdMountArgs -notcontains '--volname' -or $gdMountArgs[$gdMountArgs.IndexOf('--volname') + 1] -ne 'Google Drive') {
    throw "Google Drive volume name missing or incorrect: $($gdMountArgs -join ' ')"
}
$tbMountArgs = Build-RcloneMountArguments -RemoteName 'terabox' -DriveLetter 'T' -CacheDirectory $env:TEMP -ConfigPath ''
if ($tbMountArgs -notcontains '--volname' -or $tbMountArgs[$tbMountArgs.IndexOf('--volname') + 1] -ne 'TeraBox') {
    throw "TeraBox volume name missing or incorrect: $($tbMountArgs -join ' ')"
}
$vpsMountArgs = Build-RcloneMountArguments -RemoteName 'vps' -DriveLetter 'V' -CacheDirectory $env:TEMP -ConfigPath ''
if ($vpsMountArgs -notcontains '--volname' -or $vpsMountArgs[$vpsMountArgs.IndexOf('--volname') + 1] -ne 'VPS Remote') {
    throw "VPS volume name missing or incorrect: $($vpsMountArgs -join ' ')"
}
$longGdMountArgs = Build-RcloneMountArguments -RemoteName 'gdrive' -DriveLetter 'G' -VolumeLabel 'Google Drive (Bidyutraj Sarkar)' -CacheDirectory $env:TEMP -ConfigPath ''
$longGdVol = $longGdMountArgs[$longGdMountArgs.IndexOf('--volname') + 1]
if ($longGdVol.Length -gt 24 -or $longGdVol -ne 'GDrive (Bidyutraj S.)') {
    throw "Long Google Drive volume name was not compacted for Windows Explorer 1-line tile display: '$longGdVol'"
}
$exactFitTbArgs = Build-RcloneMountArguments -RemoteName 'terabox' -DriveLetter 'T' -VolumeLabel 'TeraBox Bidyutraj Sarkar' -CacheDirectory $env:TEMP -ConfigPath ''
if ($exactFitTbArgs[$exactFitTbArgs.IndexOf('--volname') + 1] -ne 'TeraBox Bidyutraj Sarkar') {
    throw "Short/24-char TeraBox volume label should remain unchanged."
}
Write-Output '  [PASS] Distinct provider volume labels verified'

# 9. Test Cache usage statistics calculation
$statsCacheRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('cache_quota_test_' + [Guid]::NewGuid().ToString('N'))
[void][System.IO.Directory]::CreateDirectory($statsCacheRoot)
[System.IO.File]::WriteAllBytes((Join-Path $statsCacheRoot 'sample.bin'), [byte[]]::new(1024))
$savedSettingsLoader = Save-TestFunctionState 'Get-NSCloudDriveSettings'
$global:TestCacheQuotaBase = $statsCacheRoot
try {
    Set-Item -Path Function:\Get-NSCloudDriveSettings -Value {
        return @{
            CacheDirectory = [string]$global:TestCacheQuotaBase
            CacheMaxGigabytes = 10
            Accounts = @(
                @{ CacheDirectory = [string]$global:TestCacheQuotaBase; CacheMaxGigabytes = 10 },
                @{ CacheDirectory = [string]$global:TestCacheQuotaBase; CacheMaxGigabytes = 20 },
                @{ CacheDirectory = 'X:\SeparateCache'; CacheMaxGigabytes = 50 }
            )
        }
    }
    $cacheStats = Get-CacheUsageStatistics -CacheDirectory $statsCacheRoot
} finally {
    Restore-TestFunctionState 'Get-NSCloudDriveSettings' $savedSettingsLoader
    Remove-Variable -Name TestCacheQuotaBase -Scope Global -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $statsCacheRoot -Recurse -Force -ErrorAction SilentlyContinue
}
if ($null -eq $cacheStats.UsedBytes -or $null -eq $cacheStats.TargetMaxBytes) {
    throw 'Cache stats missing required numeric properties'
}
if ([int64]$cacheStats.UsedBytes -ne 1024) {
    throw "Expected UsedBytes=1024, got $($cacheStats.UsedBytes)"
}
if ($cacheStats.TargetMaxFormatted -ne '30.00 GiB') {
    throw "TargetMaxFormatted mismatch: $($cacheStats.TargetMaxFormatted)"
}
Write-Output '  [PASS] Cache usage statistics sum only per-drive quotas on this cache base'

# 10 & 11. Test Multi-provider and Multi-account Get-VirtualDriveStatus with mocked snapshot
$savedStatusSnapshotFunc = Save-TestFunctionState 'Get-VirtualDriveMountProcessSnapshot'
$savedStatusAccountsFunc = Save-TestFunctionState 'Get-CloudAccounts'
$global:TestStatusAccounts = @(@{ Id = 'gdrive_work'; ProviderId = 'gdrive'; DriveLetter = $unusedLetter })
try {
    Set-Item -Path Function:\Get-VirtualDriveMountProcessSnapshot -Value { return @{ Known = $true; Processes = @() } }
    Set-Item -Path Function:\Get-CloudAccounts -Value { return $global:TestStatusAccounts }

    $gdStatus = Get-VirtualDriveStatus -ProviderId 'gdrive'
    if ($gdStatus.IsMounted -ne $false -or $gdStatus.ProviderId -ne 'gdrive') {
        throw 'Expected gdrive status object with ProviderId=gdrive and IsMounted=false initially'
    }
    Write-Output '  [PASS] Provider-specific virtual drive status verified'

    $accountStatus = Get-VirtualDriveStatus -AccountId 'gdrive_work' -ProviderId 'gdrive'
    if ($accountStatus.IsMounted -ne $false -or $accountStatus.DriveLetter -ne $unusedLetter) {
        throw 'Expected account status object to reflect unmounted state with assigned letter'
    }
    $unknownAccountStatus = Get-VirtualDriveStatus -AccountId 'unknown_account_id' -ProviderId 'gdrive'
    if ($unknownAccountStatus.IsMounted -ne $false -or -not [string]::IsNullOrEmpty($unknownAccountStatus.DriveLetter)) {
        throw 'Unknown AccountId must not inherit provider default drive letter'
    }
    Write-Output '  [PASS] Multi-account virtual drive status tracking verified'
} finally {
    Restore-TestFunctionState 'Get-VirtualDriveMountProcessSnapshot' $savedStatusSnapshotFunc
    Restore-TestFunctionState 'Get-CloudAccounts' $savedStatusAccountsFunc
    Remove-Variable -Name TestStatusAccounts -Scope Global -ErrorAction SilentlyContinue
}

# 12. Test Cache Refresh & Pending Uploads helper functions with temp VFS fixtures
$refreshResult = Invoke-VirtualDriveCacheRefresh -RcPort 0
if ($refreshResult -ne $false) {
    throw 'Expected Invoke-VirtualDriveCacheRefresh to return false for port 0'
}
$pendingRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('vdm_pending_test_' + [Guid]::NewGuid().ToString('N'))
$emptyPending = @(Get-VirtualDrivePendingUploads -CacheDirectory (Join-Path $pendingRoot 'missing'))
if ($null -eq $emptyPending -or $emptyPending.Count -ne 0) {
    throw 'Expected empty array from Get-VirtualDrivePendingUploads for missing directory'
}

try {
    $accCacheDir = Join-Path $pendingRoot 'gdrive_test'
    $dirtyDir = [System.IO.Path]::Combine($accCacheDir, 'vfs', 'gdrive{abc}', 'docs')
    $dirtyMetaDir = [System.IO.Path]::Combine($accCacheDir, 'vfsMeta', 'gdrive{abc}', 'docs')
    [void][System.IO.Directory]::CreateDirectory($dirtyDir)
    [void][System.IO.Directory]::CreateDirectory($dirtyMetaDir)
    [System.IO.File]::WriteAllText((Join-Path $dirtyDir 'dirty.txt'), 'staged-upload')
    [System.IO.File]::WriteAllText((Join-Path $dirtyMetaDir 'dirty.txt'), '{"Dirty":true}')
    [System.IO.File]::WriteAllText((Join-Path $dirtyDir 'clean-read.txt'), 'read-cache-only')

    $pendingUploads = @(Get-VirtualDrivePendingUploads -CacheDirectory $pendingRoot -ActiveCacheOwnershipKnown)
    if ($pendingUploads.Count -ne 1 -or
        $pendingUploads[0].RelativePath -ne 'docs/dirty.txt' -or
        $pendingUploads[0].AccountId -ne 'gdrive_test' -or
        $pendingUploads[0].ProviderId -ne 'gdrive' -or
        $pendingUploads[0].IsDirty -ne $true) {
        throw 'Get-VirtualDrivePendingUploads did not accurately filter dirty vs clean VFS cache fixtures'
    }
} finally {
    Remove-Item -LiteralPath $pendingRoot -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Output '  [PASS] Cache refresh and pending uploads discovery verified'

# 13. Test Clear-StaleDriveLetterMapping cleans MountPoints2 server-share keys without touching real drive mappings
if (-not $onLinux) {
    $unusedCleanupLetter = Get-NextAvailableDriveLetter 'Z'
    $testServerKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\MountPoints2\##server#TestCloudVol'
    $savedNetExeFunc = Save-TestFunctionState 'net.exe'
    $savedSubstExeFunc = Save-TestFunctionState 'subst.exe'
    try {
        Set-Item -Path Function:\net.exe -Value { return $null }
        Set-Item -Path Function:\subst.exe -Value { return $null }
        New-Item -Path $testServerKey -Force -ErrorAction SilentlyContinue | Out-Null
        Clear-StaleDriveLetterMapping -DriveLetter $unusedCleanupLetter -VolumeLabel 'TestCloudVol'
        if (Test-Path -LiteralPath $testServerKey) {
            throw 'Clear-StaleDriveLetterMapping failed to clean stale ##server#TestCloudVol key'
        }
    } finally {
        Restore-TestFunctionState 'net.exe' $savedNetExeFunc
        Restore-TestFunctionState 'subst.exe' $savedSubstExeFunc
        if (Test-Path -LiteralPath $testServerKey) {
            Remove-Item -LiteralPath $testServerKey -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
    Write-Output '  [PASS] Clear-StaleDriveLetterMapping network-mode cleanup verified'
}

# 14. Test VirtualDriveHelper and VirtualDriveKeepAliveHelper native CLR types
if (-not ([System.Management.Automation.PSTypeName]'NSCloudDrive.VirtualDriveHelper').Type) {
    throw 'NSCloudDrive.VirtualDriveHelper type was not defined'
}
if (-not ([System.Management.Automation.PSTypeName]'NSCloudDrive.VirtualDriveKeepAliveHelper').Type) {
    throw 'NSCloudDrive.VirtualDriveKeepAliveHelper type was not defined'
}
[NSCloudDrive.VirtualDriveHelper]::PrewarmRoot(0)
if ([NSCloudDrive.VirtualDriveKeepAliveHelper]::PingRc(0)) {
    throw 'Expected VirtualDriveKeepAliveHelper.PingRc(0) to return false'
}
Write-Output '  [PASS] VirtualDriveHelper and VirtualDriveKeepAliveHelper CLR helpers verified'

Write-Output 'All VirtualDriveManager tests passed.'
