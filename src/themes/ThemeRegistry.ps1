Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Shared multi-theme registry loader for NS Cloud Drive Desktop (Windows & Linux).
# Reads src/themes/registry.json so Desktop, Web/PWA, and Mobile share one theme contract.

$script:ThemeRegistryCache = $null

function Get-ThemeRegistry {
    [CmdletBinding()]
    param([switch]$Reload)

    if (-not $Reload -and $null -ne $script:ThemeRegistryCache) {
        return $script:ThemeRegistryCache
    }

    $jsonPath = Join-Path $PSScriptRoot 'registry.json'
    if (-not (Test-Path -LiteralPath $jsonPath -PathType Leaf)) {
        return $null
    }

    try {
        $raw = Get-Content -LiteralPath $jsonPath -Raw -Encoding UTF8 -ErrorAction Stop
        $parsed = $raw | ConvertFrom-Json
        if ($parsed -and $parsed.PSObject.Properties['themes'] -and $parsed.themes) {
            $script:ThemeRegistryCache = $parsed
            return $parsed
        }
    } catch { }
    return $null
}

function Get-RegisteredThemes {
    [CmdletBinding()]
    param([switch]$DesktopVisibleOnly)

    $reg = Get-ThemeRegistry
    if ($null -eq $reg -or -not $reg.themes) { return @() }
    $items = @($reg.themes)
    if ($DesktopVisibleOnly) {
        return @($items | Where-Object { $_.PSObject.Properties['visibleInDesktopUi'] -and [bool]$_.visibleInDesktopUi })
    }
    return $items
}

function Get-SystemThemePolarity {
    [CmdletBinding()]
    param()

    try {
        if ([System.Environment]::OSVersion.Platform -eq [System.PlatformID]::Win32NT) {
            $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Software\Microsoft\Windows\CurrentVersion\Themes\Personalize', $false)
            if ($key) {
                try {
                    $val = $key.GetValue('AppsUseLightTheme', 0)
                    if ($null -ne $val -and [int]$val -eq 1) { return 'light' }
                    return 'dark'
                } finally {
                    $key.Close()
                }
            }
        }
    } catch { }
    return 'dark'
}

function Resolve-RegistryThemeId {
    [CmdletBinding()]
    param([string]$ThemeName)

    if ([string]::IsNullOrWhiteSpace($ThemeName)) { return 'PureBlack' }
    $t = $ThemeName.Trim()

    if ($t -match '(?i)^system$') {
        $pol = Get-SystemThemePolarity
        return $(if ($pol -eq 'light') { 'GraphiteMonoLight' } else { 'GraphiteMonoDark' })
    }
    if ($t -match '(?i)^pureblack$|^dark$') { return 'PureBlack' }
    if ($t -match '(?i)^translucent$|^acrylic$|^glass$') { return 'Translucent' }
    if ($t -match '(?i)^purewhite$|^light$|^white$') { return 'PureWhite' }
    if ($t -match '(?i)^graphitemonolight$|^graphite-mono-light$') { return 'GraphiteMonoLight' }
    if ($t -match '(?i)^graphitemonodark$|^graphite-mono-dark$|^graphite-mono$') { return 'GraphiteMonoDark' }
    if ($t -match '(?i)^signalemberlight$|^signal-ember-light$') { return 'SignalEmberLight' }
    if ($t -match '(?i)^signalemberdark$|^signal-ember-dark$|^signal-ember$') { return 'SignalEmberDark' }

    $themes = Get-RegisteredThemes
    foreach ($entry in $themes) {
        if ($entry -and $entry.PSObject.Properties['id'] -and [string]::Equals([string]$entry.id, $t, [System.StringComparison]::OrdinalIgnoreCase)) {
            return [string]$entry.id
        }
    }
    return 'PureBlack'
}

function Get-DesktopThemePalette {
    [CmdletBinding()]
    param([string]$ThemeName)

    $resolved = Resolve-RegistryThemeId -ThemeName $ThemeName
    $themes = Get-RegisteredThemes
    foreach ($entry in $themes) {
        if ($entry -and $entry.PSObject.Properties['id'] -and [string]::Equals([string]$entry.id, $resolved, [System.StringComparison]::OrdinalIgnoreCase)) {
            if ($entry.PSObject.Properties['desktopPalette'] -and $entry.desktopPalette) {
                $pal = @{}
                foreach ($prop in $entry.desktopPalette.PSObject.Properties) {
                    $pal[[string]$prop.Name] = [string]$prop.Value
                }
                return $pal
            }
        }
    }
    return $null
}

function Get-ThemeMetadata {
    [CmdletBinding()]
    param([string]$ThemeName)

    $resolved = Resolve-RegistryThemeId -ThemeName $ThemeName
    $themes = Get-RegisteredThemes
    foreach ($entry in $themes) {
        if ($entry -and $entry.PSObject.Properties['id'] -and [string]::Equals([string]$entry.id, $resolved, [System.StringComparison]::OrdinalIgnoreCase)) {
            return $entry
        }
    }
    return $null
}
