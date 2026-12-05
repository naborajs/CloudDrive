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
    $mountArgs -contains '--rc-no-auth' -or
    $mountArgs -notcontains '--vfs-cache-mode' -or
    $mountArgs -notcontains 'writes' -or
    $mountArgs -notcontains '5m' -or
    $mountArgs -notcontains '--vfs-cache-poll-interval' -or
    $mountArgs -notcontains '20s' -or
    $mountArgs -notcontains '--network-mode' -or
    $mountArgs -notcontains '--ask-password=false' -or
    $mountArgs -notcontains '--dir-cache-time' -or
    $mountArgs -notcontains '72h' -or
    $mountArgs -notcontains '--attr-timeout' -or
    $mountArgs -notcontains '30s' -or
    $mountArgs -notcontains '--vfs-read-ahead' -or
    $mountArgs -notcontains '16M' -or
    $mountArgs -notcontains '--vfs-write-back' -or
    $mountArgs -notcontains '1s' -or
    $mountArgs -notcontains '--links') {
    throw "Mount arguments failed verification (should be read-write by default): $($mountArgs -join ' ')"
}
if (-not $onLinux -and $mountArgs -notcontains '--ThreadCount=24') {
    throw "Expected --ThreadCount=24 in Windows mount arguments: $($mountArgs -join ' ')"
}

$roMountArgs = Build-RcloneMountArguments -RemoteName 'gdrive' -DriveLetter 'T' -CacheDirectory $env:TEMP -ConfigPath '' -ReadOnly -FixedDisk -RcPort 5599 -LogFile 'C:\Temp\rclone-gdrive.log'
if ($roMountArgs -notcontains '--read-only' -or
    $roMountArgs -contains '--network-mode' -or
    $roMountArgs -contains '--rc-no-auth' -or
    $roMountArgs -notcontains '--rc' -or
    $roMountArgs -notcontains '--rc-user' -or
    $roMountArgs -notcontains '--rc-pass' -or
    $roMountArgs -notcontains '127.0.0.1:5599' -or
    $roMountArgs -notcontains 'C:\Temp\rclone-gdrive.log') {
    throw "Read-only / FixedDisk / RC mount arguments failed verification: $($roMountArgs -join ' ')"
}
Write-Output '  [PASS] Mount arguments builder (read-write default, read-only, fixed-disk, authenticated RC, ThreadCount=24) verified'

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

# 15. Test shared rclone rcd argument builder, remote naming, env-to-config spec, and DPAPI session state
$rcdArgs = Build-RcloneSharedDaemonArguments -Port 5579 -User 'nscd_u1' -Pass 'secret_pass_123' -CacheDirectory $env:TEMP -LogFile 'C:\Temp\rcd.log'
if ($rcdArgs[0] -ne 'rcd' -or
    $rcdArgs -contains '--rc' -or
    $rcdArgs -contains '--rc-no-auth' -or
    $rcdArgs -notcontains '--rc-addr' -or
    $rcdArgs -notcontains '127.0.0.1:5579' -or
    $rcdArgs -notcontains '--rc-user' -or
    $rcdArgs -notcontains '--rc-pass' -or
    $rcdArgs -notcontains '--config') {
    throw "Build-RcloneSharedDaemonArguments verification failed: $($rcdArgs -join ' ')"
}
if ((Resolve-VirtualDriveRemoteName -RemoteName 'gdrive' -ProviderId 'gdrive' -AccountId 'gdrive_acc1') -ne 'gdrive_acc1' -or
    (Resolve-VirtualDriveRemoteName -RemoteName 'terabox' -ProviderId 'terabox' -AccountId 'acct42') -ne 'terabox_acct42' -or
    (Resolve-VirtualDriveRemoteName -RemoteName 'vps' -ProviderId 'vps' -AccountId 'vps_host1') -ne 'vps_host1') {
    throw 'Resolve-VirtualDriveRemoteName did not produce expected isolated remote names.'
}
$spec = ConvertFrom-RcloneEnvironmentToConfigSpec -RemoteName 'gdrive' -ProviderId 'gdrive' -UniqueRemoteName 'gdrive_acc1' -EnvironmentVariables @{
    RCLONE_CONFIG_GDRIVE_TYPE = 'drive'
    RCLONE_CONFIG_GDRIVE_SCOPE = 'drive'
    RCLONE_CONFIG_GDRIVE_TOKEN = '{"access_token":"tok1"}'
    CUSTOM_FLAG = 'keep_me'
}
if ($spec.Type -ne 'drive' -or $spec.Parameters['scope'] -ne 'drive' -or $spec.Parameters['token'] -ne '{"access_token":"tok1"}' -or
    $spec.Parameters['chunk_size'] -ne '32M' -or $spec.NonConfigEnv['CUSTOM_FLAG'] -ne 'keep_me') {
    throw 'ConvertFrom-RcloneEnvironmentToConfigSpec failed to parse remote parameters.'
}

$rcdSessionSandbox = Join-Path ([System.IO.Path]::GetTempPath()) ('vdm_rcd_session_' + [Guid]::NewGuid().ToString('N'))
[void][System.IO.Directory]::CreateDirectory($rcdSessionSandbox)
$stateOverridePath = Join-Path $rcdSessionSandbox 'rcd-session.key'
$prevSharedSess = $script:SharedRcdSession
try {
    Set-SharedRcdSessionStatePathOverride -Path $stateOverridePath
    $saved = Save-SharedRcdSessionState -Session @{
        Pid = $PID
        Port = 5579
        User = 'nscd_u1'
        Pass = 'super_secret_ephemeral_pass'
        CacheDirectory = $rcdSessionSandbox
        LogPath = (Join-Path $rcdSessionSandbox 'rclone-rcd.log')
        StartedAtUtc = [DateTime]::UtcNow.ToString('o')
        Mounts = @{
            gdrive_acc1 = @{
                MountKey = 'gdrive_acc1'; UniqueRemoteName = 'gdrive_acc1'; RemoteName = 'gdrive'
                ProviderId = 'gdrive'; AccountId = 'gdrive_acc1'; DriveLetter = 'G'; DriveRoot = 'G:\'
                MountPoint = 'G:'; VolumeLabel = 'Google Drive'; ReadOnly = $false; CacheDirectory = $rcdSessionSandbox
                CacheMaxGigabytes = 20; InitialBwLimit = ''; VfsCacheMaxAge = '5m'; Fs = 'gdrive_acc1:'
                DiskCachePath = ''; DiskCacheMetaPath = ''; MountedAtUtc = [DateTime]::UtcNow.ToString('o')
            }
        }
    }
    if (-not (Test-Path -LiteralPath $stateOverridePath -PathType Leaf)) {
        throw 'Save-SharedRcdSessionState did not create protected session state file.'
    }
    if (-not $onLinux) {
        $rawBytes = [System.IO.File]::ReadAllText($stateOverridePath, [System.Text.Encoding]::UTF8)
        if ($rawBytes -match 'super_secret_ephemeral_pass') {
            throw 'Protected rcd-session.key must not contain plaintext RC password on Windows.'
        }
        $rcdAcl = Get-Acl -LiteralPath $stateOverridePath
        if (-not $rcdAcl.AreAccessRulesProtected) {
            throw 'rcd-session.key must strip inherited ACEs (AreAccessRulesProtected = true).'
        }
        $userSidVal = [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value
        $allowedSids = @($rcdAcl.Access | ForEach-Object { $_.IdentityReference.Translate([System.Security.Principal.SecurityIdentifier]).Value })
        if (@($allowedSids | Where-Object { $_ -notin @($userSidVal, 'S-1-5-18') }).Count -gt 0 -or
            @($rcdAcl.Access | Where-Object { $_.IsInherited }).Count -gt 0) {
            throw "rcd-session.key ACL must allow only CurrentUser and SYSTEM without inherited rules (found: $($allowedSids -join ', '))"
        }
    }
    $script:SharedRcdSession = $null
    $reloaded = Get-SharedRcdSessionState -IncludeStopped
    if (-not $reloaded -or $reloaded['User'] -ne 'nscd_u1' -or $reloaded['Pass'] -ne 'super_secret_ephemeral_pass' -or
        -not $reloaded['Mounts'].ContainsKey('gdrive_acc1')) {
        throw 'Get-SharedRcdSessionState failed to roundtrip protected session state.'
    }
    Clear-SharedRcdSessionState
    if (Test-Path -LiteralPath $stateOverridePath -PathType Leaf) {
        throw 'Clear-SharedRcdSessionState did not remove protected session state file.'
    }
} finally {
    $script:SharedRcdSession = $prevSharedSess
    Set-SharedRcdSessionStatePathOverride -Path ''
    Remove-Item -LiteralPath $rcdSessionSandbox -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Output '  [PASS] Shared rclone rcd args, remote naming, config spec, and DPAPI session state verified'

# 16. Live single rclone rcd multi-mount, auth enforcement, scoped unmount, and watchdog recovery integration test
$liveRclone = Find-RcloneBinary
if (-not $onLinux -and $liveRclone -and (Test-WinFspInstalled)) {
    $liveSandbox = Join-Path ([System.IO.Path]::GetTempPath()) ('vdm_live_rcd_' + [Guid]::NewGuid().ToString('N'))
    $liveDataRoot = Join-Path $liveSandbox 'data'
    $liveCacheDir = Join-Path $liveSandbox 'cache'
    $srcDir1 = Join-Path $liveSandbox 'src1'
    $srcDir2 = Join-Path $liveSandbox 'src2'
    foreach ($d in @($liveDataRoot, $liveCacheDir, $srcDir1, $srcDir2)) {
        [void][System.IO.Directory]::CreateDirectory($d)
    }
    [System.IO.File]::WriteAllText((Join-Path $srcDir1 'one.txt'), 'mount-one-data')
    [System.IO.File]::WriteAllText((Join-Path $srcDir2 'two.txt'), 'mount-two-data')

    $letter1 = Get-NextAvailableDriveLetter 'Q'
    $letter2 = ''
    foreach ($cand in @('R', 'S', 'U', 'V', 'W', 'X', 'Y', 'Z')) {
        if ($cand -ne $letter1 -and (Test-DriveLetterAvailable $cand)) { $letter2 = $cand; break }
    }
    if (-not $letter2) { throw 'Could not allocate two free drive letters for live rcd test.' }

    $savedDataRootFuncLive = Save-TestFunctionState 'Get-NSCloudDriveDataRoot'
    $savedConfigRootFuncLive = Save-TestFunctionState 'Get-NSCloudDriveConfigRoot'
    $savedSettingsFuncLive = Save-TestFunctionState 'Get-NSCloudDriveSettings'
    $global:TestLiveRcdDataRoot = $liveDataRoot
    $global:TestLiveRcdConfigRoot = Join-Path $liveSandbox 'config'
    $global:TestLiveRcdCacheDir = $liveCacheDir
    $prevSharedSessLive = $script:SharedRcdSession
    $prevSpecsLive = $script:SharedRcdMountSpecs.Clone()
    $prevActiveProcsLive = $script:ActiveMountProcesses.Clone()
    $prevDriveMapLive = $script:ProviderDriveMapping.Clone()
    $oldLiveRcloneEnv = $env:RCLONE_EXE_PATH
    $script:SharedRcdSession = $null
    $script:SharedRcdMountSpecs = @{}
    $script:ActiveMountProcesses = @{}
    $script:ProviderDriveMapping = @{}

    try {
        $env:RCLONE_EXE_PATH = $liveRclone
        Set-Item -Path Function:\Get-NSCloudDriveDataRoot -Value { return [string]$global:TestLiveRcdDataRoot }
        Set-Item -Path Function:\Get-NSCloudDriveConfigRoot -Value { return [string]$global:TestLiveRcdConfigRoot }
        Set-Item -Path Function:\Get-NSCloudDriveSettings -Value {
            return @{ CacheDirectory = [string]$global:TestLiveRcdCacheDir; CacheMaxGigabytes = 10; PostTransferCachePolicy = 'RemoveAfterVerifiedUpload'; Accounts = @() }
        }
        Set-SharedRcdSessionStatePathOverride -Path (Join-Path $liveDataRoot 'runtime\rcd-session.key')

        $m1 = Start-VirtualDriveMount -RemoteName 'gdrive' -ProviderId 'gdrive' -AccountId 'gdrive_live1' -DriveLetter $letter1 `
            -VolumeLabel 'Live One' -CacheDirectory $liveCacheDir -TimeoutSeconds 30 `
            -EnvironmentVariables @{ RCLONE_CONFIG_GDRIVE_TYPE = 'alias'; RCLONE_CONFIG_GDRIVE_REMOTE = $srcDir1 }
        $m2 = Start-VirtualDriveMount -RemoteName 'terabox' -ProviderId 'terabox' -AccountId 'terabox_live2' -DriveLetter $letter2 `
            -VolumeLabel 'Live Two' -CacheDirectory $liveCacheDir -TimeoutSeconds 30 `
            -EnvironmentVariables @{ RCLONE_CONFIG_TERABOX_TYPE = 'alias'; RCLONE_CONFIG_TERABOX_REMOTE = $srcDir2 }

        if ([int]$m1.ProcessId -ne [int]$m2.ProcessId -or [int]$m1.RcPort -ne [int]$m2.RcPort) {
            throw "Expected both mounts to share ONE rclone rcd PID/port, got PID1=$($m1.ProcessId)/PID2=$($m2.ProcessId)"
        }
        if ((Get-Content -LiteralPath "${letter1}:\one.txt" -Raw).Trim() -ne 'mount-one-data' -or
            (Get-Content -LiteralPath "${letter2}:\two.txt" -Raw).Trim() -ne 'mount-two-data') {
            throw 'Mounted drives did not serve expected isolated files.'
        }

        # Verify unauthenticated RC call is rejected (401)
        $unauthRejected = $false
        try {
            $null = Invoke-RestMethod -Uri "http://127.0.0.1:$($m1.RcPort)/core/version" -Method Post -ContentType 'application/json' -Body '{}' -TimeoutSec 2 -ErrorAction Stop
        } catch { $unauthRejected = $true }
        if (-not $unauthRejected) {
            throw 'Shared rclone rcd RC endpoint allowed an unauthenticated request!'
        }

        # Verify per-remote vfs/stats, global CacheDir isolation, and responsiveness options
        $vs1 = Get-VirtualDriveVfsStats -DriveLetter $letter1 -AccountId 'gdrive_live1' -ProviderId 'gdrive'
        $vs2 = Get-VirtualDriveVfsStats -DriveLetter $letter2 -AccountId 'terabox_live2' -ProviderId 'terabox'
        if (-not $vs1.IsActive -or -not $vs2.IsActive -or $vs1.DiskCachePath -eq $vs2.DiskCachePath) {
            throw 'Per-remote vfs/stats did not resolve distinct active DiskCachePath roots.'
        }
        if ($vs1.DiskCachePath -notmatch 'src1' -or $vs2.DiskCachePath -notmatch 'src2') {
            throw "Expected isolated VFS cache folders under global CacheDir, got '$($vs1.DiskCachePath)' and '$($vs2.DiskCachePath)'"
        }
        $liveSess = Get-SharedRcdSessionState
        $rawVfs1 = Invoke-VirtualDriveRcRequest -Port ([int]$m1.RcPort) -Method 'vfs/stats' -Body @{ fs = 'gdrive_live1:' } -User ([string]$liveSess['User']) -Pass ([string]$liveSess['Pass']) -TimeoutSec 2
        if ([int]$rawVfs1.opt.CacheMode -ne 2 -or
            [int64]$rawVfs1.opt.DirCacheTime -ne 259200000000000 -or
            [int64]$rawVfs1.opt.ReadAhead -ne 16777216 -or
            [int64]$rawVfs1.opt.WriteBack -ne 1000000000 -or
            [int64]$rawVfs1.opt.CachePollInterval -ne 20000000000) {
            throw "Live rclone rcd vfs/stats.opt did not match required responsiveness tuning: $($rawVfs1.opt | ConvertTo-Json -Compress)"
        }

        # Verify scoped stop unmounts ONLY mount 1 and leaves mount 2 + rcd alive
        $stop1 = Stop-VirtualDriveMount -AccountId 'gdrive_live1' -ProviderId 'gdrive' -DriveLetter $letter1
        if (-not $stop1.Success -or -not $stop1.Verified) {
            throw "Scoped unmount of mount 1 failed: $($stop1.Message)"
        }
        if (-not (Test-SharedRcdProcessAlive -ProcessId ([int]$m2.ProcessId)) -or
            (Get-Content -LiteralPath "${letter2}:\two.txt" -Raw).Trim() -ne 'mount-two-data') {
            throw 'Scoped unmount of mount 1 disrupted mount 2 or killed shared rclone rcd!'
        }

        # Verify watchdog recovery after unexpected rclone rcd termination
        Stop-Process -Id ([int]$m2.ProcessId) -Force -ErrorAction Stop
        Start-Sleep -Milliseconds 600
        $healthAfterCrash = Test-VirtualDriveSharedDaemonHealth
        if ($healthAfterCrash.Healthy -or -not ($healthAfterCrash.MissingMounts -contains 'terabox_live2')) {
            throw 'Test-VirtualDriveSharedDaemonHealth failed to detect unexpected rcd exit.'
        }
        $recovered = Restore-VirtualDriveSharedDaemonMounts -TimeoutSeconds 30
        if (-not $recovered.Success -or $recovered.RecoveredCount -ne 1 -or
            (Get-Content -LiteralPath "${letter2}:\two.txt" -Raw).Trim() -ne 'mount-two-data') {
            throw 'Restore-VirtualDriveSharedDaemonMounts failed to recreate and remount drive 2.'
        }

        $stopAll = Stop-VirtualDriveMount
        if (-not $stopAll.Success -or -not $stopAll.Verified) {
            throw "Unscoped Stop-VirtualDriveMount failed: $($stopAll.Message)"
        }
        Write-Output "  [PASS] Live single rclone rcd multi-mount, Basic Auth, scoped unmount, and watchdog recovery verified (PID $($m1.ProcessId) -> recovered PID $($recovered.DaemonProcessId))"
    } finally {
        try { Stop-VirtualDriveMount | Out-Null } catch { }
        $env:RCLONE_EXE_PATH = $oldLiveRcloneEnv
        Set-SharedRcdSessionStatePathOverride -Path ''
        Restore-TestFunctionState 'Get-NSCloudDriveDataRoot' $savedDataRootFuncLive
        Restore-TestFunctionState 'Get-NSCloudDriveConfigRoot' $savedConfigRootFuncLive
        Restore-TestFunctionState 'Get-NSCloudDriveSettings' $savedSettingsFuncLive
        Remove-Variable -Name TestLiveRcdDataRoot, TestLiveRcdConfigRoot, TestLiveRcdCacheDir -Scope Global -ErrorAction SilentlyContinue
        $script:SharedRcdSession = $prevSharedSessLive
        $script:SharedRcdMountSpecs = $prevSpecsLive
        $script:ActiveMountProcesses = $prevActiveProcsLive
        $script:ProviderDriveMapping = $prevDriveMapLive
        Remove-Item -LiteralPath $liveSandbox -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# 17. Test unscoped & scoped Stop-VirtualDriveMount stops TeraBox bridge tenants (even when AccountId lacks 'terabox')
if (-not $onLinux) {
    $tbStopSandbox = Join-Path ([System.IO.Path]::GetTempPath()) ('vdm_tb_stop_' + [Guid]::NewGuid().ToString('N'))
    [void][System.IO.Directory]::CreateDirectory($tbStopSandbox)
    $tbStatePath = Join-Path $tbStopSandbox 'rcd-session.key'
    $savedTbCim = Save-TestFunctionState 'Get-CimInstance'
    $savedTbBridgeStop = Save-TestFunctionState 'Stop-TeraBoxBridge'
    $savedTbClearDrive = Save-TestFunctionState 'Clear-StaleDriveLetterMapping'
    $savedTbAccounts = Save-TestFunctionState 'Get-CloudAccounts'
    $savedTbAccount = Save-TestFunctionState 'Get-CloudAccount'
    $prevTbSess = $script:SharedRcdSession
    $global:TestTbStoppedBridges = [System.Collections.Generic.List[string]]::new()
    try {
        Set-SharedRcdSessionStatePathOverride -Path $tbStatePath
        Set-Item -Path Function:\Get-CimInstance -Value { param([string]$ClassName, [string]$Filter) return @() }
        Set-Item -Path Function:\Clear-StaleDriveLetterMapping -Value { param([string]$DriveLetter = '', [string]$VolumeLabel = '') }
        Set-Item -Path Function:\Get-CloudAccounts -Value { return @(@{ Id = 'custom_acct_99'; ProviderId = 'terabox'; DriveLetter = 'T' }) }
        Set-Item -Path Function:\Get-CloudAccount -Value { param([string]$AccountId = '') if ($AccountId -eq 'custom_acct_99') { return @{ Id = 'custom_acct_99'; ProviderId = 'terabox'; DriveLetter = 'T' } }; return $null }
        Set-Item -Path Function:\Stop-TeraBoxBridge -Value {
            param([string]$AccountId = '')
            $global:TestTbStoppedBridges.Add([string]$AccountId)
            return $true
        }

        [void](Save-SharedRcdSessionState -Session @{
            Pid = 999999; Port = 5579; User = 'u'; Pass = 'p'; CacheDirectory = $tbStopSandbox; LogPath = (Join-Path $tbStopSandbox 'rcd.log'); StartedAtUtc = [DateTime]::UtcNow.ToString('o')
            Mounts = @{
                custom_acct_99 = @{
                    MountKey = 'custom_acct_99'; UniqueRemoteName = 'terabox_custom_acct_99'; RemoteName = 'terabox'
                    ProviderId = 'terabox'; AccountId = 'custom_acct_99'; DriveLetter = 'T'; DriveRoot = 'T:\'
                    MountPoint = 'T:'; VolumeLabel = 'TeraBox'; ReadOnly = $false; CacheDirectory = $tbStopSandbox
                    CacheMaxGigabytes = 10; InitialBwLimit = ''; VfsCacheMaxAge = '5m'; Fs = 'terabox_custom_acct_99:'
                    DiskCachePath = ''; DiskCacheMetaPath = ''; MountedAtUtc = [DateTime]::UtcNow.ToString('o')
                }
            }
        })

        # Unscoped Stop-VirtualDriveMount (simulates --stop-mounts when rcd exited or was cleared)
        [void](Stop-VirtualDriveMount)
        if (-not $global:TestTbStoppedBridges.Contains('custom_acct_99')) {
            throw "Unscoped Stop-VirtualDriveMount failed to stop TeraBox bridge for non-literal AccountId 'custom_acct_99'."
        }

        # Scoped Stop-VirtualDriveMount with only -AccountId 'custom_acct_99' (without -ProviderId)
        $global:TestTbStoppedBridges.Clear()
        [void](Stop-VirtualDriveMount -AccountId 'custom_acct_99')
        if (-not $global:TestTbStoppedBridges.Contains('custom_acct_99')) {
            throw "Scoped Stop-VirtualDriveMount -AccountId 'custom_acct_99' failed to stop TeraBox bridge."
        }
        Write-Output '  [PASS] Unscoped and scoped Stop-VirtualDriveMount stop TeraBox bridge tenants for arbitrary AccountIds'
    } finally {
        $script:SharedRcdSession = $prevTbSess
        Set-SharedRcdSessionStatePathOverride -Path ''
        Restore-TestFunctionState 'Get-CimInstance' $savedTbCim
        Restore-TestFunctionState 'Stop-TeraBoxBridge' $savedTbBridgeStop
        Restore-TestFunctionState 'Clear-StaleDriveLetterMapping' $savedTbClearDrive
        Restore-TestFunctionState 'Get-CloudAccounts' $savedTbAccounts
        Restore-TestFunctionState 'Get-CloudAccount' $savedTbAccount
        Remove-Variable -Name TestTbStoppedBridges -Scope Global -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $tbStopSandbox -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# 15. Verify VirtualDriveHelper.PrewarmRoot sends async recursive vfs/refresh for Google Drive mounts only
$prewarmCode = @'
using System;
using System.Collections.Generic;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Threading;

namespace NSCloudDrive.Tests {
    public sealed class MockRcPrewarmServer : IDisposable {
        private readonly HttpListener _listener;
        private readonly Thread _thread;
        private readonly object _lock = new object();
        private volatile bool _stopped;
        public readonly List<string> Requests = new List<string>();
        public int Port { get; private set; }

        public MockRcPrewarmServer() {
            var tcp = new TcpListener(IPAddress.Loopback, 0);
            tcp.Start();
            Port = ((IPEndPoint)tcp.LocalEndpoint).Port;
            tcp.Stop();

            _listener = new HttpListener();
            _listener.Prefixes.Add("http://127.0.0.1:" + Port + "/");
            _listener.Start();
            _thread = new Thread(AcceptLoop) { IsBackground = true };
            _thread.Start();
        }

        private void AcceptLoop() {
            while (!_stopped && _listener.IsListening) {
                HttpListenerContext ctx = null;
                try { ctx = _listener.GetContext(); } catch { break; }
                try {
                    string body = "";
                    using (var sr = new StreamReader(ctx.Request.InputStream, Encoding.UTF8)) {
                        body = sr.ReadToEnd();
                    }
                    lock (_lock) {
                        Requests.Add(ctx.Request.Url.AbsolutePath + "|" + body);
                        Monitor.PulseAll(_lock);
                    }
                    byte[] ok = Encoding.UTF8.GetBytes("{}");
                    ctx.Response.StatusCode = 200;
                    ctx.Response.ContentType = "application/json";
                    ctx.Response.ContentLength64 = ok.Length;
                    ctx.Response.OutputStream.Write(ok, 0, ok.Length);
                    ctx.Response.Close();
                } catch { }
            }
        }

        public bool WaitForCount(int targetCount, int timeoutMs) {
            var deadline = Environment.TickCount + timeoutMs;
            lock (_lock) {
                while (Requests.Count < targetCount) {
                    int remaining = deadline - Environment.TickCount;
                    if (remaining <= 0) return false;
                    Monitor.Wait(_lock, remaining);
                }
                return true;
            }
        }

        public string[] Snapshot() {
            lock (_lock) { return Requests.ToArray(); }
        }

        public void Dispose() {
            _stopped = true;
            try { _listener.Stop(); _listener.Close(); } catch { }
        }
    }
}
'@
Add-Type -TypeDefinition $prewarmCode -Language CSharp -ErrorAction Stop
$prewarmServer = [NSCloudDrive.Tests.MockRcPrewarmServer]::new()
try {
    [NSCloudDrive.VirtualDriveHelper]::PrewarmRoot($prewarmServer.Port, 'rcuser', 'rcpass', 'gdrive_acc1:')
    if (-not $prewarmServer.WaitForCount(2, 4000)) {
        throw "Timed out waiting for gdrive PrewarmRoot RC calls. Observed: $($prewarmServer.Snapshot() -join '; ')"
    }
    $gdSnapshot = @($prewarmServer.Snapshot())
    if (-not ($gdSnapshot | Where-Object { $_ -like '/vfs/stats|*' })) {
        throw "Expected /vfs/stats during gdrive PrewarmRoot, got: $($gdSnapshot -join '; ')"
    }
    $refreshHit = @($gdSnapshot | Where-Object { $_ -like '/vfs/refresh|*' })
    if ($refreshHit.Count -ne 1 -or $refreshHit[0] -notmatch '"recursive":"true"' -or $refreshHit[0] -notmatch '"_async":"true"') {
        throw "Expected async recursive /vfs/refresh during gdrive PrewarmRoot, got: $($gdSnapshot -join '; ')"
    }

    [NSCloudDrive.VirtualDriveHelper]::PrewarmRoot($prewarmServer.Port, 'rcuser', 'rcpass', 'terabox_acc1:')
    if (-not $prewarmServer.WaitForCount(3, 4000)) {
        throw "Timed out waiting for terabox PrewarmRoot /vfs/stats call. Observed: $($prewarmServer.Snapshot() -join '; ')"
    }
    [void]$prewarmServer.WaitForCount(4, 250)
    $allSnapshot = @($prewarmServer.Snapshot())
    $tbRefreshCount = @($allSnapshot | Where-Object { $_ -like '/vfs/refresh|*' -and $_ -match 'terabox_acc1' }).Count
    if ($tbRefreshCount -ne 0) {
        throw "Did not expect /vfs/refresh for terabox mount in PrewarmRoot, got: $($allSnapshot -join '; ')"
    }
    Write-Output '  [PASS] VirtualDriveHelper.PrewarmRoot warms Google Drive folder tree recursively without blocking TeraBox'
} finally {
    $prewarmServer.Dispose()
}

Write-Output 'All VirtualDriveManager tests passed.'
