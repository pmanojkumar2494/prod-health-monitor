<#
.SYNOPSIS
    Run-AllTests.ps1 — Runs all Pester tests and outputs a summary report

.DESCRIPTION
    Discovers and runs all *.Tests.ps1 files under the tests/ directory.
    Exits with code 0 if all pass, 1 if any fail (suitable for CI pipelines).

.EXAMPLE
    .\tests\powershell\Run-AllTests.ps1
    .\tests\powershell\Run-AllTests.ps1 -OutputFormat NUnitXml

.NOTES
    Requires: Pester v5+
    Install:  Install-Module Pester -MinimumVersion 5.0.0 -Force -Scope CurrentUser
#>

[CmdletBinding()]
param (
    [ValidateSet("Detailed", "Normal", "Minimal", "None")]
    [string]$OutputFormat = "Detailed",

    [string]$ResultsFile = "tests/powershell/test-results.xml"
)

# ── Ensure Pester v5 is available ─────────────────────────────────────────────
$pester = Get-Module -Name Pester -ListAvailable | Sort-Object Version -Descending | Select-Object -First 1
if (-not $pester -or $pester.Version.Major -lt 5) {
    Write-Host "Pester v5+ not found. Installing..." -ForegroundColor Yellow
    Install-Module Pester -MinimumVersion 5.0.0 -Force -Scope CurrentUser
}
Import-Module Pester -MinimumVersion 5.0.0

# ── Pester configuration ──────────────────────────────────────────────────────
$config = New-PesterConfiguration
$config.Run.Path           = "$PSScriptRoot"
$config.Run.PassThru       = $true
$config.Output.Verbosity   = $OutputFormat
$config.TestResult.Enabled = $true
$config.TestResult.OutputPath   = $ResultsFile
$config.TestResult.OutputFormat = "NUnitXml"

# ── Run tests ─────────────────────────────────────────────────────────────────
Write-Host "`n======================================================" -ForegroundColor Cyan
Write-Host "  Running Pester Tests — prod-health-monitor" -ForegroundColor Cyan
Write-Host "======================================================`n" -ForegroundColor Cyan

$result = Invoke-Pester -Configuration $config

# ── Summary ───────────────────────────────────────────────────────────────────
Write-Host "`n======================================================" -ForegroundColor Cyan
Write-Host "  RESULTS: Passed=$($result.PassedCount)  Failed=$($result.FailedCount)  Skipped=$($result.SkippedCount)" -ForegroundColor $(if ($result.FailedCount -gt 0) { "Red" } else { "Green" })
Write-Host "======================================================`n" -ForegroundColor Cyan

if ($result.FailedCount -gt 0) {
    Write-Host "Some tests failed. See output above for details." -ForegroundColor Red
    exit 1
}

Write-Host "All tests passed!" -ForegroundColor Green
exit 0
