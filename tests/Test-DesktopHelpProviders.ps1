Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$path = Join-Path $PSScriptRoot '../src/NSCloudDrive.ps1'
$bytes = [System.IO.File]::ReadAllBytes($path)
if (@($bytes | Where-Object { $_ -gt 127 }).Count -ne 0) {
    throw 'NSCloudDrive.ps1 must be 7-bit ASCII.'
}
$tokens = $null
$errors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($path, [ref]$tokens, [ref]$errors)
if (@($errors).Count -ne 0) {
    throw "NSCloudDrive.ps1 contains parse errors: $errors"
}
$cards = @($ast.FindAll({
    param($node)
    $node -is [System.Management.Automation.Language.CommandAst] -and
    $node.GetCommandName() -eq 'New-HelpSectionCard' -and
    $node.CommandElements.Count -ge 3 -and
    $node.CommandElements[1].Extent.Text -eq "'Supported Providers & Capabilities'"
}, $true))
if ($cards.Count -ne 1) {
    throw 'Expected exactly one Supported Providers & Capabilities card.'
}
$card = $cards[0].CommandElements[2].Extent.Text
foreach ($provider in @('Google Drive', 'TeraBox', 'Linux VPS (SSH/SFTP)', 'Proton Drive', 'MEGA', 'S3-compatible storage')) {
    if ($card -notmatch ('\* ' + [regex]::Escape($provider) + ':')) {
        throw "The Help card does not list $provider."
    }
}
Write-Output '  [PASS] Desktop Help lists all six providers; source is ASCII and parses.'
