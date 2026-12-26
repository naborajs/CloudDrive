<#
.SYNOPSIS
    Builds the native 64-bit Windows executable launcher for NS Cloud Drive.

.DESCRIPTION
    Compiles NSCloudDrive.exe using the built-in Microsoft .NET Framework 4.8 C# compiler (csc.exe).
    The resulting executable:
      - Runs as a native Windows GUI application (no flashing black console window).
      - Embeds the official high-resolution multi-size NS Cloud Drive icon.
      - Includes DPI awareness manifest (PerMonitorV2) and Windows 10/11 compatibility.
      - Handles single-instance detection and window restoration automatically.
      - Seamlessly hosts and monitors the PowerShell WPF application.

.PARAMETER Version
    Release version string embedded in the compiled executable metadata (default: 2.1.3).

.PARAMETER OutputPath
    Optional output path for the compiled NSCloudDrive.exe binary (default: repo root).

.PARAMETER NoShellIntegration
    Skips Windows registry AppUserModelID registration, shortcuts, and shell icon cache refresh.

.PARAMETER CreateDesktopShortcut
    Creates a shortcut on the user's Desktop pointing to NSCloudDrive.exe.

.PARAMETER CreateStartMenuShortcut
    Creates a shortcut in the user's Start Menu Programs folder.

.PARAMETER UpdateStartupRegistry
    Updates the Windows Startup registry (HKCU\...\Run) to execute NSCloudDrive.exe on login.
#>
param(
    [string]$Version = '2.2.10',
    [string]$OutputPath = '',
    [switch]$NoShellIntegration,
    [switch]$CreateDesktopShortcut,
    [switch]$CreateStartMenuShortcut,
    [switch]$UpdateStartupRegistry
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$cleanVersion = $Version.Trim().TrimStart('v', 'V')
if ([string]::IsNullOrWhiteSpace($cleanVersion)) {
    throw 'Version must not be empty.'
}

$numericCore = ($cleanVersion -split '[-+]', 2)[0]
$rawParts = @($numericCore -split '\.')
if ($rawParts.Count -lt 1 -or $rawParts.Count -gt 4) {
    throw "Invalid version format '$Version'. Expected 1 to 4 numeric components (e.g. 2.1.3 or 2.1.3.0)."
}

$normalizedParts = New-Object System.Collections.Generic.List[string]
foreach ($part in $rawParts) {
    if ($part -notmatch '^\d+$') {
        throw "Invalid numeric version component '$part' in '$Version'."
    }
    $parsedPart = [int]$part
    if ($parsedPart -lt 0 -or $parsedPart -gt 65534) {
        throw "Version component '$part' in '$Version' must be between 0 and 65534."
    }
    $normalizedParts.Add($parsedPart.ToString())
}
while ($normalizedParts.Count -lt 4) {
    $normalizedParts.Add('0')
}
$assemblyFourPartVersion = ($normalizedParts.ToArray()) -join '.'

$repoRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$launcherDir = Join-Path $repoRoot 'src\launcher'
if ([string]::IsNullOrWhiteSpace($OutputPath)) {
    $outputExe = Join-Path $repoRoot 'NSCloudDrive.exe'
} elseif ([System.IO.Path]::IsPathRooted($OutputPath)) {
    $outputExe = [System.IO.Path]::GetFullPath($OutputPath)
} else {
    $outputExe = [System.IO.Path]::GetFullPath((Join-Path (Get-Location).ProviderPath $OutputPath))
}

$outputDir = Split-Path -Path $outputExe -Parent
if (-not (Test-Path -LiteralPath $outputDir -PathType Container)) {
    New-Item -ItemType Directory -Path $outputDir -Force | Out-Null
}

$iconPath = Join-Path $repoRoot 'assets\logos\clouddrive.ico'
$pngLogo = Join-Path $repoRoot 'assets\logos\clouddrive.png'
$manifestPath = Join-Path $launcherDir 'app.manifest'
$programCs = Join-Path $launcherDir 'Program.cs'
$assemblyCs = Join-Path $launcherDir 'AssemblyInfo.cs'

Write-Host "=== NS Cloud Drive Executable Builder ===" -ForegroundColor Cyan
Write-Host "Version:       $cleanVersion ($assemblyFourPartVersion)"
Write-Host "Target output: $outputExe"

# 1. Ensure high-resolution compliant .ico exists
if (-not (Test-Path -LiteralPath $iconPath -PathType Leaf)) {
    if (Test-Path -LiteralPath $pngLogo -PathType Leaf) {
        Write-Host "Generating multi-resolution icon from $pngLogo..." -ForegroundColor Yellow
        $genScript = Join-Path $PSScriptRoot 'Generate-Icon.py'
        if (Test-Path -LiteralPath $genScript) {
            python $genScript
        }
    } else {
        Write-Warning "Source logo not found. Icon will be skipped."
        $iconPath = $null
    }
}

# 2. Find csc.exe compiler
$cscPath = Join-Path $env:SystemRoot 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path -LiteralPath $cscPath -PathType Leaf)) {
    # Check 32-bit fallback
    $cscPath = Join-Path $env:SystemRoot 'Microsoft.NET\Framework\v4.0.30319\csc.exe'
}
if (-not (Test-Path -LiteralPath $cscPath -PathType Leaf)) {
    throw "C# compiler (csc.exe) not found at expected .NET Framework location."
}

Write-Host "Using compiler: $cscPath"

# 3. Assemble compiler arguments
$compilerArgs = @(
    '/nologo',
    '/target:winexe',
    '/platform:x64',
    '/optimize+',
    '/highentropyva+',
    "/out:`"$outputExe`"",
    '/r:System.dll',
    '/r:System.Core.dll',
    '/r:System.Security.dll',
    '/r:System.Web.Extensions.dll',
    '/r:System.Windows.Forms.dll',
    '/r:System.Drawing.dll'
)

$smaPath = Join-Path $env:SystemRoot 'Microsoft.NET\assembly\GAC_MSIL\System.Management.Automation\v4.0_3.0.0.0__31bf3856ad364e35\System.Management.Automation.dll'
if (-not (Test-Path -LiteralPath $smaPath -PathType Leaf)) {
    $smaPath = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\System.Management.Automation.dll'
}
if (Test-Path -LiteralPath $smaPath -PathType Leaf) {
    $compilerArgs += "/r:`"$smaPath`""
}

$tempBuildDir = Join-Path ([System.IO.Path]::GetTempPath()) ("NSCloudDrive-build-" + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tempBuildDir -Force | Out-Null

try {
    # Generate version-matched metadata in a temp directory so clean worktrees are never modified
    $assemblyText = [System.IO.File]::ReadAllText($assemblyCs, [System.Text.Encoding]::UTF8)
    $assemblyText = [regex]::Replace($assemblyText, '(\[assembly:\s*AssemblyVersion\(")[^"]*("\)\])', ('${1}' + $assemblyFourPartVersion + '${2}'))
    $assemblyText = [regex]::Replace($assemblyText, '(\[assembly:\s*AssemblyFileVersion\(")[^"]*("\)\])', ('${1}' + $assemblyFourPartVersion + '${2}'))
    $escapedCleanVersion = $cleanVersion.Replace('$', '$$')
    if ($assemblyText -match '\[assembly:\s*AssemblyInformationalVersion\("[^"]*"\)\]') {
        $assemblyText = [regex]::Replace($assemblyText, '(\[assembly:\s*AssemblyInformationalVersion\(")[^"]*("\)\])', ('${1}' + $escapedCleanVersion + '${2}'))
    } else {
        $assemblyText = $assemblyText.TrimEnd() + "`r`n[assembly: AssemblyInformationalVersion(`"$cleanVersion`")]`r`n"
    }
    $buildAssemblyCs = Join-Path $tempBuildDir 'AssemblyInfo.cs'
    [System.IO.File]::WriteAllText($buildAssemblyCs, $assemblyText, (New-Object System.Text.UTF8Encoding($true)))

    $buildManifestPath = $null
    if (Test-Path -LiteralPath $manifestPath -PathType Leaf) {
        $manifestText = [System.IO.File]::ReadAllText($manifestPath, [System.Text.Encoding]::UTF8)
        $manifestText = [regex]::Replace($manifestText, '(<assemblyIdentity\s+[^>]*version=")[^"]*(")', ('${1}' + $assemblyFourPartVersion + '${2}'))
        $buildManifestPath = Join-Path $tempBuildDir 'app.manifest'
        [System.IO.File]::WriteAllText($buildManifestPath, $manifestText, (New-Object System.Text.UTF8Encoding($false)))
    }

    if ($iconPath -and (Test-Path -LiteralPath $iconPath -PathType Leaf)) {
        $compilerArgs += "/win32icon:`"$iconPath`""
    }
    if ($buildManifestPath -and (Test-Path -LiteralPath $buildManifestPath -PathType Leaf)) {
        $compilerArgs += "/win32manifest:`"$buildManifestPath`""
    }

    $compilerArgs += "`"$programCs`""
    $compilerArgs += "`"$buildAssemblyCs`""

    # Handle locked executable if currently running
    if (Test-Path -LiteralPath $outputExe -PathType Leaf) {
        try {
            $testStream = [System.IO.File]::Open($outputExe, [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
            $testStream.Close()
            $testStream.Dispose()
        } catch {
            $oldBackup = "$outputExe.old"
            if (Test-Path -LiteralPath $oldBackup) { Remove-Item -LiteralPath $oldBackup -Force -ErrorAction SilentlyContinue }
            Move-Item -LiteralPath $outputExe -Destination $oldBackup -Force
            Write-Host "Existing running executable moved to $oldBackup for replacement." -ForegroundColor Yellow
        }
    }

    # 4. Compile
    Write-Host "Compiling NSCloudDrive.exe..." -ForegroundColor Cyan
    $pinfo = New-Object System.Diagnostics.ProcessStartInfo
    $pinfo.FileName = $cscPath
    $pinfo.Arguments = ($compilerArgs -join ' ')
    $pinfo.RedirectStandardOutput = $true
    $pinfo.RedirectStandardError = $true
    $pinfo.UseShellExecute = $false
    $pinfo.CreateNoWindow = $true

    $proc = [System.Diagnostics.Process]::Start($pinfo)
    $stdout = $proc.StandardOutput.ReadToEnd()
    $stderr = $proc.StandardError.ReadToEnd()
    $proc.WaitForExit()

    if ($proc.ExitCode -ne 0) {
        throw "Compilation failed with exit code $($proc.ExitCode):`n$stdout`n$stderr"
    }
} finally {
    if (Test-Path -LiteralPath $tempBuildDir) {
        Remove-Item -LiteralPath $tempBuildDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

if (-not (Test-Path -LiteralPath $outputExe -PathType Leaf)) {
    throw "Compilation completed but $outputExe was not produced."
}

$fileInfo = Get-Item -LiteralPath $outputExe
Write-Host "Compilation SUCCESSFUL!" -ForegroundColor Green
Write-Host "Output: $($fileInfo.FullName) ($([math]::Round($fileInfo.Length / 1KB, 1)) KB)"

# Verify file metadata
$versionInfo = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($outputExe)
Write-Host "File Description: $($versionInfo.FileDescription)"
Write-Host "Product Name:     $($versionInfo.ProductName)"
Write-Host "Company Name:     $($versionInfo.CompanyName)"
Write-Host "File Version:     $($versionInfo.FileVersion)"
Write-Host "Product Version:  $($versionInfo.ProductVersion)"

if ($versionInfo.FileVersion -ne $assemblyFourPartVersion) {
    throw "Built executable FileVersion '$($versionInfo.FileVersion)' does not match expected '$assemblyFourPartVersion'."
}
if ($versionInfo.ProductVersion -ne $cleanVersion) {
    throw "Built executable ProductVersion '$($versionInfo.ProductVersion)' does not match expected '$cleanVersion'."
}

# 4b. Compile built-in TeraBox WebDAV bridge executable alongside NSCloudDrive.exe
$bridgeSourceCs = Join-Path $repoRoot 'src\bridge\TeraBoxWebDavBridge.cs'
$outputBridgeExe = Join-Path $outputDir 'NSCloudDrive.TeraBoxBridge.exe'
if (Test-Path -LiteralPath $bridgeSourceCs -PathType Leaf) {
    $bridgeTempDir = Join-Path ([System.IO.Path]::GetTempPath()) ("NSCloudDrive-bridge-build-" + [Guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $bridgeTempDir -Force | Out-Null
    try {
        $bridgeSrcText = [System.IO.File]::ReadAllText($bridgeSourceCs, [System.Text.Encoding]::UTF8)
        $bridgeSrcText = [regex]::Replace($bridgeSrcText, '(\[assembly:\s*AssemblyVersion\(")[^"]*("\)\])', ('${1}' + $assemblyFourPartVersion + '${2}'))
        $bridgeSrcText = [regex]::Replace($bridgeSrcText, '(\[assembly:\s*AssemblyFileVersion\(")[^"]*("\)\])', ('${1}' + $assemblyFourPartVersion + '${2}'))
        if ($bridgeSrcText -match '\[assembly:\s*AssemblyInformationalVersion\("[^"]*"\)\]') {
            $bridgeSrcText = [regex]::Replace($bridgeSrcText, '(\[assembly:\s*AssemblyInformationalVersion\(")[^"]*("\)\])', ('${1}' + $escapedCleanVersion + '${2}'))
        } else {
            $bridgeSrcText = [regex]::Replace(
                $bridgeSrcText,
                '(\[assembly:\s*AssemblyFileVersion\("[^"]*"\)\])',
                ('${1}' + "`r`n[assembly: AssemblyInformationalVersion(`"$escapedCleanVersion`")]")
            )
        }

        $stagedBridgeCs = Join-Path $bridgeTempDir 'TeraBoxWebDavBridge.cs'
        [System.IO.File]::WriteAllText($stagedBridgeCs, $bridgeSrcText, (New-Object System.Text.UTF8Encoding($true)))

        if (Test-Path -LiteralPath $outputBridgeExe -PathType Leaf) {
            try {
                $testBridgeStream = [System.IO.File]::Open($outputBridgeExe, [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
                $testBridgeStream.Close()
                $testBridgeStream.Dispose()
            } catch {
                $oldBridgeBackup = "$outputBridgeExe.old"
                if (Test-Path -LiteralPath $oldBridgeBackup) { Remove-Item -LiteralPath $oldBridgeBackup -Force -ErrorAction SilentlyContinue }
                Move-Item -LiteralPath $outputBridgeExe -Destination $oldBridgeBackup -Force
            }
        }

        $bridgeCompilerArgs = @(
            '/nologo',
            '/target:exe',
            '/platform:x64',
            '/optimize+',
            '/highentropyva+',
            "/out:`"$outputBridgeExe`"",
            '/r:System.dll',
            '/r:System.Core.dll',
            '/r:System.Net.Http.dll',
            '/r:System.Security.dll',
            '/r:System.Web.Extensions.dll',
            '/r:System.Xml.dll',
            "`"$stagedBridgeCs`""
        )

        Write-Host "Compiling NSCloudDrive.TeraBoxBridge.exe..." -ForegroundColor Cyan
        $bpinfo = New-Object System.Diagnostics.ProcessStartInfo
        $bpinfo.FileName = $cscPath
        $bpinfo.Arguments = ($bridgeCompilerArgs -join ' ')
        $bpinfo.RedirectStandardOutput = $true
        $bpinfo.RedirectStandardError = $true
        $bpinfo.UseShellExecute = $false
        $bpinfo.CreateNoWindow = $true

        $bproc = [System.Diagnostics.Process]::Start($bpinfo)
        $bstdout = $bproc.StandardOutput.ReadToEnd()
        $bstderr = $bproc.StandardError.ReadToEnd()
        $bproc.WaitForExit()

        if ($bproc.ExitCode -ne 0) {
            throw "TeraBox WebDAV bridge compilation failed with exit code $($bproc.ExitCode):`n$bstdout`n$bstderr"
        }

        if (-not (Test-Path -LiteralPath $outputBridgeExe -PathType Leaf)) {
            throw "Bridge compilation completed but $outputBridgeExe was not produced."
        }

        $bridgeFileInfo = Get-Item -LiteralPath $outputBridgeExe
        Write-Host "TeraBox Bridge Compilation SUCCESSFUL: $($bridgeFileInfo.FullName) ($([math]::Round($bridgeFileInfo.Length / 1KB, 1)) KB)" -ForegroundColor Green
    } finally {
        if (Test-Path -LiteralPath $bridgeTempDir) {
            Remove-Item -LiteralPath $bridgeTempDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

if (-not $NoShellIntegration) {
    # 5. Optional: Desktop Shortcut
    if ($CreateDesktopShortcut) {
        try {
            $desktopDir = [Environment]::GetFolderPath([Environment+SpecialFolder]::DesktopDirectory)
            $shortcutPath = Join-Path $desktopDir 'NS Cloud Drive.lnk'
            $wsh = New-Object -ComObject WScript.Shell
            $sc = $wsh.CreateShortcut($shortcutPath)
            $sc.TargetPath = $outputExe
            $sc.WorkingDirectory = $repoRoot
            $sc.Description = 'NS Cloud Drive Virtual Filesystem Manager'
            if ($iconPath -and (Test-Path -LiteralPath $iconPath)) {
                $sc.IconLocation = "$outputExe,0"
            }
            $sc.Save()
            [System.Runtime.InteropServices.Marshal]::ReleaseComObject($sc) | Out-Null
            [System.Runtime.InteropServices.Marshal]::ReleaseComObject($wsh) | Out-Null
            Write-Host "Desktop shortcut created: $shortcutPath" -ForegroundColor Green
        } catch {
            Write-Warning "Could not create desktop shortcut: $($_.Exception.Message)"
        }
    }

    # 6. Optional: Start Menu Shortcut
    if ($CreateStartMenuShortcut) {
        try {
            $programsDir = [Environment]::GetFolderPath([Environment+SpecialFolder]::Programs)
            $shortcutPath = Join-Path $programsDir 'NS Cloud Drive.lnk'
            $wsh = New-Object -ComObject WScript.Shell
            $sc = $wsh.CreateShortcut($shortcutPath)
            $sc.TargetPath = $outputExe
            $sc.WorkingDirectory = $repoRoot
            $sc.Description = 'NS Cloud Drive Virtual Filesystem Manager'
            if ($iconPath -and (Test-Path -LiteralPath $iconPath)) {
                $sc.IconLocation = "$outputExe,0"
            }
            $sc.Save()
            [System.Runtime.InteropServices.Marshal]::ReleaseComObject($sc) | Out-Null
            [System.Runtime.InteropServices.Marshal]::ReleaseComObject($wsh) | Out-Null
            Write-Host "Start Menu shortcut created: $shortcutPath" -ForegroundColor Green
        } catch {
            Write-Warning "Could not create Start Menu shortcut: $($_.Exception.Message)"
        }
    }

    # 6b. Register AppUserModelID for Windows Shell Toast Notifications
    try {
        $aumidKey = 'HKCU:\Software\Classes\AppUserModelId\NSCloud.NSCloudDrive'
        if (-not (Test-Path -LiteralPath $aumidKey)) {
            New-Item -Path $aumidKey -Force | Out-Null
        }
        Set-ItemProperty -Path $aumidKey -Name 'DisplayName' -Value 'NS Cloud Drive' -Type String -Force
        if ($iconPath -and (Test-Path -LiteralPath $iconPath)) {
            Set-ItemProperty -Path $aumidKey -Name 'IconUri' -Value $iconPath -Type String -Force
        }
        Set-ItemProperty -Path $aumidKey -Name 'IconBackgroundColor' -Value '0' -Type String -Force
        Write-Host "AppUserModelID registered for Windows Shell Toast notifications." -ForegroundColor Green
    } catch {
        Write-Warning "Could not register AppUserModelID: $($_.Exception.Message)"
    }

    # 7. Optional: Update Windows Startup Registry
    if ($UpdateStartupRegistry) {
        try {
            . (Join-Path $repoRoot 'src\services\SettingsManager.ps1')
            $settings = Get-NSCloudDriveSettings
            if ($settings -and $settings.AutoStartWithWindows) {
                Set-WindowsStartupEnabled -Enable $true
                Write-Host "Windows Startup registry updated to point to NSCloudDrive.exe." -ForegroundColor Green
            }
        } catch {
            Write-Warning "Could not update startup registry: $($_.Exception.Message)"
        }
    }

    # 8. Flush Windows Shell Icon Cache
    try {
        Add-Type -MemberDefinition '[DllImport("shell32.dll")] public static extern void SHChangeNotify(int wEventId, uint uFlags, IntPtr dwItem1, IntPtr dwItem2);' -Name 'ShellNotify' -Namespace 'NSCloudDrive' -ErrorAction SilentlyContinue
        [NSCloudDrive.ShellNotify]::SHChangeNotify(0x08000000, 0, [IntPtr]::Zero, [IntPtr]::Zero) # SHCNE_ASSOCCHANGED
        Write-Host "Windows Shell icon cache refreshed." -ForegroundColor Green
    } catch { }
}

Write-Host "Done! NSCloudDrive.exe is ready for use." -ForegroundColor Cyan
return $true
