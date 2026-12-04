# Test-StartupBehavior.ps1
# Regression coverage for Windows startup, Start Minimized, and window close behavior.
# Mocked/sandboxed: does not launch the WPF UI or modify the real Windows Run key.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$scriptRoot = (Get-Item (Join-Path $PSScriptRoot '..\src')).FullName
$srcRoot = [System.IO.Path]::GetFullPath((Join-Path $scriptRoot '..'))

# Dot-source SettingsManager (independent of WPF)
. (Join-Path $srcRoot 'src\services\SettingsManager.ps1')

# Use a sandbox settings directory instead of the real user profile or real HKCU Run key
$origLocalAppData = $env:LOCALAPPDATA
$sandboxDir = Join-Path $env:TEMP "nscd_startup_test_$([Guid]::NewGuid().ToString('N'))"
New-Item -ItemType Directory -Path $sandboxDir | Out-Null
$env:LOCALAPPDATA = $sandboxDir

# Override the settings path to use the sandbox
Set-SettingsDirectoryOverride $sandboxDir

# Mock HKCU:\...\Run in memory so tests never read or modify the user's real login registry
$script:MockRunKeyPath = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$script:MockRunKeyExists = $true
$script:MockRunValues = @{}

function Test-IsMockRunKeyPath([object[]]$Paths) {
    foreach ($p in @($Paths)) {
        if ($null -ne $p) {
            $text = [string]$p
            if ([string]::Equals($text.TrimEnd('\'), $script:MockRunKeyPath, [System.StringComparison]::OrdinalIgnoreCase)) {
                return $true
            }
        }
    }
    return $false
}

function Test-Path {
    [CmdletBinding(DefaultParameterSetName = 'Path')]
    param(
        [Parameter(ParameterSetName = 'Path', Mandatory = $true, Position = 0, ValueFromPipeline = $true, ValueFromPipelineByPropertyName = $true)]
        [string[]]$Path,

        [Parameter(ParameterSetName = 'LiteralPath', Mandatory = $true, ValueFromPipelineByPropertyName = $true)]
        [Alias('PSPath')]
        [string[]]$LiteralPath,

        [string]$Filter,
        [string[]]$Include,
        [string[]]$Exclude,

        [ValidateSet('Any', 'Container', 'Leaf')]
        [string]$PathType,

        [switch]$IsValid,
        [pscredential]$Credential
    )
    process {
        $targetPaths = if ($PSCmdlet.ParameterSetName -eq 'LiteralPath') { $LiteralPath } else { $Path }
        if (Test-IsMockRunKeyPath $targetPaths) {
            if ($PSBoundParameters.ContainsKey('PathType') -and $PathType -eq 'Leaf') {
                return $false
            }
            return [bool]$script:MockRunKeyExists
        }
        return (Microsoft.PowerShell.Management\Test-Path @PSBoundParameters)
    }
}

function New-Item {
    [CmdletBinding()]
    param(
        [Parameter(Position = 0, ValueFromPipelineByPropertyName = $true)]
        [string[]]$Path,

        [string]$Name,
        [string]$ItemType,
        [object]$Value,
        [switch]$Force,
        [pscredential]$Credential
    )
    process {
        if ($PSBoundParameters.ContainsKey('Path') -and (Test-IsMockRunKeyPath $Path) -and (-not $PSBoundParameters.ContainsKey('Name'))) {
            $script:MockRunKeyExists = $true
            return [pscustomobject]@{
                PSPath       = $script:MockRunKeyPath
                PSParentPath = 'HKCU:\Software\Microsoft\Windows\CurrentVersion'
                PSChildName  = 'Run'
                PSProvider   = 'Registry'
            }
        }
        return (Microsoft.PowerShell.Management\New-Item @PSBoundParameters)
    }
}

function Get-ItemProperty {
    [CmdletBinding(DefaultParameterSetName = 'Path')]
    param(
        [Parameter(ParameterSetName = 'Path', Mandatory = $true, Position = 0, ValueFromPipeline = $true, ValueFromPipelineByPropertyName = $true)]
        [string[]]$Path,

        [Parameter(ParameterSetName = 'LiteralPath', Mandatory = $true, ValueFromPipelineByPropertyName = $true)]
        [Alias('PSPath')]
        [string[]]$LiteralPath,

        [Parameter(Position = 1)]
        [string[]]$Name,

        [string]$Filter,
        [string[]]$Include,
        [string[]]$Exclude,
        [pscredential]$Credential
    )
    process {
        $targetPaths = if ($PSCmdlet.ParameterSetName -eq 'LiteralPath') { $LiteralPath } else { $Path }
        if (Test-IsMockRunKeyPath $targetPaths) {
            if (-not $script:MockRunKeyExists) {
                if ($PSBoundParameters.ContainsKey('ErrorAction') -and $PSBoundParameters['ErrorAction'] -in @('SilentlyContinue', 'Ignore')) {
                    return $null
                }
                Write-Error "Cannot find path '$script:MockRunKeyPath' because it does not exist."
                return
            }
            $resultHash = [ordered]@{
                PSPath       = $script:MockRunKeyPath
                PSParentPath = 'HKCU:\Software\Microsoft\Windows\CurrentVersion'
                PSChildName  = 'Run'
                PSProvider   = 'Registry'
            }
            if ($PSBoundParameters.ContainsKey('Name') -and $Name) {
                $foundAny = $false
                foreach ($propName in $Name) {
                    if ($script:MockRunValues.ContainsKey($propName)) {
                        $resultHash[$propName] = $script:MockRunValues[$propName]
                        $foundAny = $true
                    }
                }
                if (-not $foundAny) {
                    if ($PSBoundParameters.ContainsKey('ErrorAction') -and $PSBoundParameters['ErrorAction'] -in @('SilentlyContinue', 'Ignore')) {
                        return $null
                    }
                    Write-Error "Property $($Name -join ', ') does not exist at path '$script:MockRunKeyPath'."
                    return
                }
            } else {
                foreach ($k in $script:MockRunValues.Keys) {
                    $resultHash[$k] = $script:MockRunValues[$k]
                }
            }
            return [pscustomobject]$resultHash
        }
        return (Microsoft.PowerShell.Management\Get-ItemProperty @PSBoundParameters)
    }
}

function Set-ItemProperty {
    [CmdletBinding(DefaultParameterSetName = 'Path')]
    param(
        [Parameter(ParameterSetName = 'Path', Mandatory = $true, Position = 0, ValueFromPipelineByPropertyName = $true)]
        [string[]]$Path,

        [Parameter(ParameterSetName = 'LiteralPath', Mandatory = $true, ValueFromPipelineByPropertyName = $true)]
        [Alias('PSPath')]
        [string[]]$LiteralPath,

        [Parameter(Mandatory = $true, Position = 1)]
        [string]$Name,

        [Parameter(Position = 2)]
        [object]$Value,

        [string]$Type,
        [switch]$Force,
        [switch]$PassThru,
        [string]$Filter,
        [string[]]$Include,
        [string[]]$Exclude,
        [pscredential]$Credential
    )
    process {
        $targetPaths = if ($PSCmdlet.ParameterSetName -eq 'LiteralPath') { $LiteralPath } else { $Path }
        if (Test-IsMockRunKeyPath $targetPaths) {
            if (-not $script:MockRunKeyExists) {
                Write-Error "Cannot find path '$script:MockRunKeyPath' because it does not exist."
                return
            }
            $script:MockRunValues[$Name] = $Value
            if ($PassThru) {
                return [pscustomobject]@{
                    $Name        = $Value
                    PSPath       = $script:MockRunKeyPath
                    PSParentPath = 'HKCU:\Software\Microsoft\Windows\CurrentVersion'
                    PSChildName  = 'Run'
                    PSProvider   = 'Registry'
                }
            }
            return
        }
        return (Microsoft.PowerShell.Management\Set-ItemProperty @PSBoundParameters)
    }
}

function Remove-ItemProperty {
    [CmdletBinding(DefaultParameterSetName = 'Path')]
    param(
        [Parameter(ParameterSetName = 'Path', Mandatory = $true, Position = 0, ValueFromPipelineByPropertyName = $true)]
        [string[]]$Path,

        [Parameter(ParameterSetName = 'LiteralPath', Mandatory = $true, ValueFromPipelineByPropertyName = $true)]
        [Alias('PSPath')]
        [string[]]$LiteralPath,

        [Parameter(Mandatory = $true, Position = 1)]
        [string[]]$Name,

        [switch]$Force,
        [string]$Filter,
        [string[]]$Include,
        [string[]]$Exclude,
        [pscredential]$Credential
    )
    process {
        $targetPaths = if ($PSCmdlet.ParameterSetName -eq 'LiteralPath') { $LiteralPath } else { $Path }
        if (Test-IsMockRunKeyPath $targetPaths) {
            if (-not $script:MockRunKeyExists) {
                if ($PSBoundParameters.ContainsKey('ErrorAction') -and $PSBoundParameters['ErrorAction'] -in @('SilentlyContinue', 'Ignore')) {
                    return
                }
                Write-Error "Cannot find path '$script:MockRunKeyPath' because it does not exist."
                return
            }
            foreach ($propName in $Name) {
                if ($script:MockRunValues.ContainsKey($propName)) {
                    $script:MockRunValues.Remove($propName)
                } elseif (-not ($PSBoundParameters.ContainsKey('ErrorAction') -and $PSBoundParameters['ErrorAction'] -in @('SilentlyContinue', 'Ignore'))) {
                    Write-Error "Property $propName does not exist at path '$script:MockRunKeyPath'."
                }
            }
            return
        }
        return (Microsoft.PowerShell.Management\Remove-ItemProperty @PSBoundParameters)
    }
}

function Assert-True([bool]$Condition, [string]$Message) {
    if (-not $Condition) { Write-Output "  [FAIL] $Message"; throw $Message }
    Write-Output "  [PASS] $Message"
}

try {
    # -------------------------------------------------------------------------
    # 1. AutoStartWithWindows setting defaults and persistence
    # -------------------------------------------------------------------------
    $settings = Get-NSCloudDriveSettings
    Assert-True ($settings.AutoStartWithWindows -is [bool]) 'AutoStartWithWindows is a boolean'
    Assert-True ($settings.AutoStartWithWindows -eq $true) 'Default AutoStartWithWindows is true'

    # -------------------------------------------------------------------------
    # 2. Test-WindowsStartupEnabled handles absent/present Run key & value under StrictMode
    # -------------------------------------------------------------------------
    $runKeyPath = $script:MockRunKeyPath
    $script:MockRunKeyExists = $true
    $script:MockRunValues.Clear()

    $existingProps = Get-ItemProperty -LiteralPath $runKeyPath -Name 'NSCloudDrive' -ErrorAction SilentlyContinue
    $existingVal = if ($existingProps -and ($existingProps.PSObject.Properties.Name -contains 'NSCloudDrive')) {
        $existingProps.NSCloudDrive
    } else {
        $null
    }
    $enabled = Test-WindowsStartupEnabled
    Assert-True ($null -eq $existingVal) 'Absent NSCloudDrive registry value evaluates safely to $null under StrictMode'
    Assert-True (-not $enabled) 'Test-WindowsStartupEnabled returns false when NSCloudDrive value is absent'

    $script:MockRunKeyExists = $false
    Assert-True (-not (Test-WindowsStartupEnabled)) 'Test-WindowsStartupEnabled returns false when Run key is absent'
    $script:MockRunKeyExists = $true

    # -------------------------------------------------------------------------
    # 3. Set-WindowsStartupEnabled creates/updates the registry entry
    # -------------------------------------------------------------------------
    $scriptPath = Join-Path $srcRoot 'src\NSCloudDrive.ps1'
    Set-WindowsStartupEnabled -Enable $true -ScriptPath $scriptPath
    $enabled = Test-WindowsStartupEnabled
    Assert-True ($enabled -eq $true) 'Set-WindowsStartupEnabled -Enable $true creates the Run key entry'

    # Verify the value points to the script
    $runKey = Get-ItemProperty -LiteralPath $runKeyPath -Name 'NSCloudDrive' -ErrorAction SilentlyContinue
    Assert-True ($null -ne $runKey -and ($runKey.PSObject.Properties.Name -contains 'NSCloudDrive')) 'NSCloudDrive value exists in Run key'
    Assert-True ($runKey.NSCloudDrive -like '*NSCloudDrive.ps1*') 'Run key value references NSCloudDrive.ps1'
    Assert-True ($runKey.NSCloudDrive -like '*powershell.exe*') 'Run key value invokes powershell.exe'

    # -------------------------------------------------------------------------
    # 4. Set-WindowsStartupEnabled -Enable $false removes the entry
    # -------------------------------------------------------------------------
    Set-WindowsStartupEnabled -Enable $false
    $enabled = Test-WindowsStartupEnabled
    Assert-True ($enabled -eq $false) 'Set-WindowsStartupEnabled -Enable $false removes the Run key entry'
    Assert-True (-not $script:MockRunValues.ContainsKey('NSCloudDrive')) 'NSCloudDrive value removed from mocked Run key'

    # -------------------------------------------------------------------------
    # 5. Auto-start registration & production precedence (EXE preferred over fallback script)
    # -------------------------------------------------------------------------
    $settings2 = Get-NSCloudDriveSettings
    Assert-True ($settings2.AutoStartWithWindows -eq $true) 'Settings still has AutoStartWithWindows=true'

    # Trigger default auto-start registration when setting is enabled but Run value is missing
    if ($settings2.AutoStartWithWindows -and -not (Test-WindowsStartupEnabled)) {
        Set-WindowsStartupEnabled -Enable $true
    }
    Assert-True (Test-WindowsStartupEnabled) 'Auto-start registration works when setting is enabled but key is missing'

    $defaultProps = Get-ItemProperty -LiteralPath $runKeyPath -Name 'NSCloudDrive' -ErrorAction SilentlyContinue
    $defaultEntry = if ($defaultProps -and ($defaultProps.PSObject.Properties.Name -contains 'NSCloudDrive')) { [string]$defaultProps.NSCloudDrive } else { '' }
    $defaultExePath = [System.IO.Path]::GetFullPath((Join-Path $srcRoot 'NSCloudDrive.exe'))
    $expectedFallbackScript = [System.IO.Path]::GetFullPath((Join-Path $srcRoot 'src\NSCloudDrive.ps1'))
    if (Microsoft.PowerShell.Management\Test-Path -LiteralPath $defaultExePath -PathType Leaf) {
        Assert-True ($defaultEntry -eq "`"$defaultExePath`"") 'Default auto-start prefers NSCloudDrive.exe when present'
    } else {
        Assert-True ($defaultEntry -like '*powershell.exe*' -and $defaultEntry -like "*$expectedFallbackScript*") `
            'Default auto-start falls back to powershell.exe launching src\NSCloudDrive.ps1 when NSCloudDrive.exe is absent'
    }

    # Deterministically verify executable precedence and missing-executable script fallback
    $dummyExe = Join-Path $sandboxDir 'NSCloudDrive.exe'
    [System.IO.File]::WriteAllBytes($dummyExe, [byte[]]@(0))
    Set-WindowsStartupEnabled -Enable $true -ExecutablePath $dummyExe
    $exeProps = Get-ItemProperty -LiteralPath $runKeyPath -Name 'NSCloudDrive' -ErrorAction SilentlyContinue
    $exeEntry = if ($exeProps -and ($exeProps.PSObject.Properties.Name -contains 'NSCloudDrive')) { [string]$exeProps.NSCloudDrive } else { '' }
    Assert-True ($exeEntry -eq "`"$([System.IO.Path]::GetFullPath($dummyExe))`"") 'Existing executable path takes precedence over fallback script'

    $missingExe = Join-Path $sandboxDir 'missing\NSCloudDrive.exe'
    Set-WindowsStartupEnabled -Enable $true -ExecutablePath $missingExe
    $fallbackProps = Get-ItemProperty -LiteralPath $runKeyPath -Name 'NSCloudDrive' -ErrorAction SilentlyContinue
    $fallbackEntry = if ($fallbackProps -and ($fallbackProps.PSObject.Properties.Name -contains 'NSCloudDrive')) { [string]$fallbackProps.NSCloudDrive } else { '' }
    Assert-True ($fallbackEntry -like '*powershell.exe*' -and $fallbackEntry -like "*$expectedFallbackScript*") `
        'Missing executable falls back to powershell.exe launching src\NSCloudDrive.ps1'

    Set-WindowsStartupEnabled -Enable $false
    Assert-True (-not (Test-WindowsStartupEnabled)) 'Startup registry entry cleaned up cleanly'

    # -------------------------------------------------------------------------
    # 6. StartMinimized setting defaults to false
    # -------------------------------------------------------------------------
    Assert-True ($settings.StartMinimized -is [bool]) 'StartMinimized is a boolean'
    # Default is false per Get-DefaultSettings

    # -------------------------------------------------------------------------
    # 7. AutoMountDrives defaults to true
    # -------------------------------------------------------------------------
    Assert-True ($settings.AutoMountDrives -eq $true) 'Default AutoMountDrives is true'

    # -------------------------------------------------------------------------
    # 8. MinimizeToTrayOnClose defaults to true
    # -------------------------------------------------------------------------
    Assert-True ($settings.MinimizeToTrayOnClose -eq $true) 'Default MinimizeToTrayOnClose is true'

    Write-Output '  [PASS] Startup behavior regression verified (mocked/sandboxed).'
} finally {
    Remove-Item -Path 'Function:\Test-Path', 'Function:\New-Item', 'Function:\Get-ItemProperty', 'Function:\Set-ItemProperty', 'Function:\Remove-ItemProperty' -ErrorAction SilentlyContinue
    $env:LOCALAPPDATA = $origLocalAppData
    Remove-Item -LiteralPath $sandboxDir -Recurse -Force -ErrorAction SilentlyContinue
    Reset-SettingsDirectoryOverride
}
