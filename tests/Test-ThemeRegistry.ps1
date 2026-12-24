Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Write-Output 'Testing Shared Multi-Theme Registry...'

$repoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'src\themes\ThemeRegistry.ps1')
. (Join-Path $repoRoot 'src\services\SettingsManager.ps1')

$passed = 0
function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw "ASSERT FAILED: $Message" }
    $script:passed++
    Write-Output "  [PASS] $Message"
}

$reg = Get-ThemeRegistry -Reload
Assert-True ($null -ne $reg -and [int]$reg.schemaVersion -eq 1) 'Registry JSON loads with schemaVersion 1'
Assert-True ($reg.defaultWebTheme -eq 'GraphiteMonoDark') 'Default web theme is GraphiteMonoDark'
Assert-True ($reg.defaultMobileTheme -eq 'GraphiteMonoDark') 'Default mobile theme is GraphiteMonoDark'

$allThemes = Get-RegisteredThemes
Assert-True ($allThemes.Count -ge 7) 'Registry includes all 7 themes (Graphite Mono L/D, Signal Ember L/D, Pure Black/White, Translucent)'

$requiredColorKeys = @(
    'canvas', 'canvasAlt', 'card', 'popover', 'sidebar', 'sidebarBorder', 'border', 'input',
    'muted', 'secondary', 'accentSurface', 'ring', 'foreground', 'mutedForeground',
    'primary', 'primaryHover', 'primaryForeground', 'destructive', 'success', 'info', 'warning',
    'chart', 'ambientA', 'ambientB', 'glassTint', 'glassBorder', 'glassSheenTop', 'glassSheenEnd', 'blurIntensity'
)
$requiredDesktopKeys = @(
    'Name', 'WindowBg', 'SidebarBg', 'SidebarBorder', 'CardBg', 'CardBorder',
    'TextPrimary', 'TextSecondary', 'TextMuted', 'InputBg', 'InputBorder',
    'ButtonBg', 'ButtonBorder', 'Accent', 'Danger', 'PillConnected', 'PillMounted',
    'PillWarning', 'NavActiveBg', 'NavInactiveForeground'
)

foreach ($t in $allThemes) {
    foreach ($ck in $requiredColorKeys) {
        Assert-True ([bool]($t.colors.PSObject.Properties[$ck])) "Theme $($t.id) defines colors.$ck"
    }
    foreach ($dk in $requiredDesktopKeys) {
        Assert-True ([bool]($t.desktopPalette.PSObject.Properties[$dk])) "Theme $($t.id) defines desktopPalette.$dk"
    }
    Assert-True ($t.polarity -in @('light', 'dark')) "Theme $($t.id) has valid polarity"
    Assert-True ($t.colors.chart.Count -eq 5) "Theme $($t.id) has 5 chart ramp colors"
}

# Verify exact Graphite Mono & Signal Ember primary/brand tokens
$gmLight = Get-ThemeMetadata 'GraphiteMonoLight'
$gmDark = Get-ThemeMetadata 'GraphiteMonoDark'
$seLight = Get-ThemeMetadata 'SignalEmberLight'
$seDark = Get-ThemeMetadata 'SignalEmberDark'

Assert-True ($gmLight.colors.canvas -eq '#FFFFFF' -and $gmLight.colors.primary -eq '#171717') 'Graphite Mono Light tokens match'
Assert-True ($gmDark.colors.canvas -eq '#171717' -and $gmDark.colors.card -eq '#0E0E0E') 'Graphite Mono Dark tokens match'
Assert-True ($gmDark.colors.chart[0] -eq '#91C5FF' -and $gmDark.colors.chart[2] -eq '#2563EF') 'Graphite Mono cobalt ramp matches'
Assert-True ($seLight.colors.canvas -eq '#FFFFFF' -and $seLight.colors.foreground -eq '#15191E' -and $seLight.colors.primary -eq '#FF3D00') 'Signal Ember Light tokens match'
Assert-True ($seDark.colors.canvas -eq '#15191E' -and $seDark.colors.primary -eq '#FF3D00' -and $seDark.radius.button -eq 8 -and $seDark.radius.card -eq 12) 'Signal Ember Dark tokens & radii match'

# Zero trademark leakage check (no third-party brand names in theme registry, loaders, or UI)
foreach ($relPath in @('src\themes\registry.json', 'src\themes\ThemeRegistry.ps1', 'src\themes\index.ts', 'src\NSCloudDrive.ps1')) {
    $rawContent = Get-Content -LiteralPath (Join-Path $repoRoot $relPath) -Raw
    Assert-True ($rawContent -notmatch '(?i)\bb[r]ex\b') "Zero trademark leakage in $relPath"
}

# Alias & fallback resolution checks
Assert-True ((Resolve-AppTheme 'Dark') -eq 'PureBlack') 'Legacy Dark -> PureBlack'
Assert-True ((Resolve-AppTheme 'Light') -eq 'PureWhite') 'Legacy Light -> PureWhite'
Assert-True ((Resolve-AppTheme 'graphite-mono') -eq 'GraphiteMonoDark') 'graphite-mono alias -> GraphiteMonoDark'
Assert-True ((Resolve-AppTheme 'signal-ember-light') -eq 'SignalEmberLight') 'signal-ember-light alias -> SignalEmberLight'
Assert-True ((Resolve-AppTheme 'DoesNotExist') -eq 'PureBlack') 'Unknown theme falls back to PureBlack'
Assert-True ((Resolve-AppTheme 'System') -in @('GraphiteMonoLight', 'GraphiteMonoDark')) 'System resolves to Graphite Mono polarity'

# Desktop ASCII check
$uiBytes = [System.IO.File]::ReadAllBytes((Join-Path $repoRoot 'src\NSCloudDrive.ps1'))
$nonAscii = @($uiBytes | Where-Object { $_ -gt 127 }).Count
Assert-True ($nonAscii -eq 0) 'src/NSCloudDrive.ps1 remains 100% 7-bit ASCII'

# STA runtime switching check across all 6 selectable themes + analytics dark polarity
$mainScriptPath = Join-Path $repoRoot 'src\NSCloudDrive.ps1'
$staOut = powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -Command "& {
    . '$mainScriptPath'
    Apply-UITheme 'GraphiteMonoLight'; `$a = `$window.Background.ToString()
    Apply-UITheme 'GraphiteMonoDark';  `$b = `$window.Background.ToString(); `$bAcc = `$analyticsAccounts.Foreground.ToString()
    Apply-UITheme 'SignalEmberLight';  `$c = `$window.Background.ToString()
    Apply-UITheme 'SignalEmberDark';   `$d = `$window.Background.ToString(); `$dAcc = `$analyticsAccounts.Foreground.ToString()
    Apply-UITheme 'PureBlack';         `$e = `$window.Background.ToString()
    Apply-UITheme 'PureWhite';         `$f = `$window.Background.ToString()
    if (`$a -eq '#FFFFFFFF' -and `$b -eq '#FF171717' -and `$c -eq '#FFFFFFFF' -and `$d -eq '#FF15191E' -and `$e -eq '#FF000000' -and `$f -eq '#FFF8FAFC' -and `$bAcc -eq '#FF93C5FD' -and `$dAcc -eq '#FF93C5FD') {
        'ALL_6_THEMES_OK'
    } else {
        'FAIL:' + (`@(`$a,`$b,`$c,`$d,`$e,`$f,`$bAcc,`$dAcc) -join ',')
    }
}"
Assert-True ($staOut -match 'ALL_6_THEMES_OK') "STA switching verified across all 6 themes ($staOut)"

Write-Output "  [PASS] Multi-Theme Registry suite passed ($passed assertions)."
