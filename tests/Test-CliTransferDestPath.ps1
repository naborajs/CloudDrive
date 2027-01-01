# Unit / Regression Test: Test-CliTransferDestPath.ps1
# Verifies that `nsclouddrive transfer <source> <account> [destPath]` forwards
# the optional [destPath] argument to Invoke-CliTransfer -DestSubPath instead
# of discarding it (issue #42). The dispatch switch is inspected via AST and
# the real extraction statement is executed against boundary inputs, so the
# test fails if the argument is hardcoded or dropped again.

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$cliPath = Join-Path $PSScriptRoot '..\src\cli\nsclouddrive.ps1'
if (-not (Test-Path -LiteralPath $cliPath -PathType Leaf)) {
    throw "CLI script not found: $cliPath"
}

$tokens = $null
$parseErrors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile(
    (Resolve-Path -LiteralPath $cliPath).Path, [ref]$tokens, [ref]$parseErrors)
if ($parseErrors.Count -gt 0) {
    throw "CLI script has parse errors: $($parseErrors[0].Message)"
}
Write-Host "  [PASS] CLI script parses cleanly." -ForegroundColor Green

# Locate the 'transfer' clause of the dispatch switch.
$switchAst = $ast.FindAll({
    param($node) $node -is [System.Management.Automation.Language.SwitchStatementAst]
}, $true) | Select-Object -Last 1
if (-not $switchAst) { throw 'Dispatch switch statement not found.' }

$transferClause = $null
foreach ($clause in $switchAst.Clauses) {
    if ($clause.Item1.Extent.Text -eq "'transfer'") { $transferClause = $clause.Item2; break }
}
if (-not $transferClause) { throw "'transfer' dispatch clause not found." }

$transferCall = $transferClause.FindAll({
    param($node)
    $node -is [System.Management.Automation.Language.CommandAst] -and
        $node.GetCommandName() -eq 'Invoke-CliTransfer'
}, $true) | Select-Object -First 1
if (-not $transferCall) { throw 'Invoke-CliTransfer call not found in transfer clause.' }

# -DestSubPath must not be a hardcoded empty string literal.
$elements = $transferCall.CommandElements
$destArg = $null
for ($i = 0; $i -lt $elements.Count; $i++) {
    if ($elements[$i] -is [System.Management.Automation.Language.CommandParameterAst] -and
        $elements[$i].ParameterName -eq 'DestSubPath') {
        $destArg = $elements[$i + 1]
        break
    }
}
if (-not $destArg) { throw 'Invoke-CliTransfer is called without -DestSubPath.' }
if ($destArg -is [System.Management.Automation.Language.StringConstantExpressionAst] -and
    [string]::IsNullOrEmpty($destArg.Value)) {
    throw 'Regression (#42): -DestSubPath is hardcoded to an empty string; [destPath] is discarded.'
}
Write-Host "  [PASS] -DestSubPath is not hardcoded empty (argument: $($destArg.Extent.Text))." -ForegroundColor Green

# Execute the real extraction statement from the clause against boundary
# inputs. The clause must derive the value from $RemainingArgs[0].
$assignment = $transferClause.FindAll({
    param($node) $node -is [System.Management.Automation.Language.AssignmentStatementAst]
}, $true) | Select-Object -First 1
if (-not $assignment) {
    throw 'No assignment deriving destPath from $RemainingArgs in transfer clause.'
}
if ($assignment.Extent.Text -notmatch '\$RemainingArgs') {
    throw "destPath assignment does not read `$RemainingArgs: $($assignment.Extent.Text)"
}

$cases = @(
    @{ Args = [string[]]@();                            Expected = '';                  Label = 'omitted destPath stays empty' }
    @{ Args = [string[]]@('/backups');                 Expected = '/backups';          Label = 'absolute cloud path forwarded' }
    @{ Args = [string[]]@('relative/path');            Expected = 'relative/path';     Label = 'relative path forwarded' }
    @{ Args = [string[]]@('My Documents/2027 taxes');  Expected = 'My Documents/2027 taxes'; Label = 'path with spaces forwarded unchanged' }
    @{ Args = [string[]]@('');                         Expected = '';                  Label = 'explicit empty destPath stays empty' }
    @{ Args = [string[]]@('/backups', 'extra');        Expected = '/backups';          Label = 'extra trailing args ignored' }
)

foreach ($case in $cases) {
    $RemainingArgs = $case.Args
    Invoke-Expression $assignment.Extent.Text
    $actual = Get-Variable -Name $assignment.Left.VariablePath.UserPath -ValueOnly
    if ($actual -cne $case.Expected) {
        throw "Case '$($case.Label)': expected '$($case.Expected)', got '$actual'."
    }
    Write-Host "  [PASS] $($case.Label)." -ForegroundColor Green
}

Write-Host 'Test-CliTransferDestPath: all checks passed.' -ForegroundColor Green
