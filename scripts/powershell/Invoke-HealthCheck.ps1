<#
.SYNOPSIS
    Automated Production Health Monitor — Windows PowerShell Runner

.DESCRIPTION
    Windows-native equivalent of health_monitor.py.
    Runs DB checks, endpoint checks, and sends Slack alerts via REST API.
    Compatible with PowerShell 7+ (also runs on Linux/macOS with pwsh).

.PARAMETER DryRun
    Log results only — suppress Slack alerts.

.PARAMETER ConfigPath
    Path to a JSON config file. Defaults to .env values via environment variables.

.EXAMPLE
    .\Invoke-HealthCheck.ps1
    .\Invoke-HealthCheck.ps1 -DryRun
    .\Invoke-HealthCheck.ps1 -Verbose

.NOTES
    Author  : Manoj Kumar Purushothaman
    Purpose : SRE Portfolio — prod-health-monitor
#>

[CmdletBinding()]
param (
    [switch]$DryRun,
    [string]$ConfigPath = ""
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

# ── Import helper modules ─────────────────────────────────────────────────────
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
. "$ScriptDir\Get-DBMetrics.ps1"
. "$ScriptDir\Send-SlackAlert.ps1"

# ── Configuration from environment variables ──────────────────────────────────
$Config = @{
    SlackWebhookUrl    = $env:SLACK_WEBHOOK_URL
    Environment        = $env:ENVIRONMENT ?? "production"
    MaxErrorRatePct    = [double]($env:MAX_ERROR_RATE_PCT ?? "5.0")
    MaxQueueDepth      = [int]($env:MAX_QUEUE_DEPTH ?? "1000")
    MaxReplLagSec      = [int]($env:MAX_REPLICATION_LAG_SEC ?? "30")
    MaxResponseTimeMs  = [int]($env:MAX_RESPONSE_TIME_MS ?? "2000")
    HealthEndpoints    = ($env:HEALTH_ENDPOINTS ?? "") -split "," | Where-Object { $_ -ne "" }
    LogFile            = $env:LOG_FILE ?? "logs\health_monitor.log"
}

# ── Logging ───────────────────────────────────────────────────────────────────
function Write-Log {
    param([string]$Message, [string]$Level = "INFO")
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $line = "$timestamp  $($Level.PadRight(8))  Invoke-HealthCheck — $Message"
    Write-Verbose $line
    Write-Host $line
}

function Write-ResultLog {
    param([array]$Results)
    $logDir = Split-Path -Parent $Config.LogFile
    if ($logDir -and -not (Test-Path $logDir)) {
        New-Item -ItemType Directory -Path $logDir -Force | Out-Null
    }
    $entry = @{
        timestamp   = (Get-Date).ToUniversalTime().ToString("o")
        environment = $Config.Environment
        results     = $Results | ForEach-Object {
            @{
                check_name = $_.CheckName
                status     = $_.Status
                message    = $_.Message
                value      = $_.Value
                threshold  = $_.Threshold
                unit       = $_.Unit
            }
        }
    }
    $entry | ConvertTo-Json -Depth 5 | Add-Content -Path $Config.LogFile
    Write-Log "Results written to $($Config.LogFile)"
}

# ── Endpoint check ────────────────────────────────────────────────────────────
function Test-Endpoint {
    param([string]$Url)

    $result = @{
        CheckName      = "Endpoint: $Url"
        Url            = $Url
        Status         = "OK"
        StatusCode     = 0
        ResponseTimeMs = -1
        Threshold      = $Config.MaxResponseTimeMs
        Unit           = "ms"
        Message        = ""
    }

    try {
        $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
        $response = Invoke-WebRequest -Uri $Url -UseBasicParsing -TimeoutSec 10
        $stopwatch.Stop()

        $result.StatusCode     = $response.StatusCode
        $result.ResponseTimeMs = [math]::Round($stopwatch.Elapsed.TotalMilliseconds, 2)

        if ($response.StatusCode -ne 200) {
            $result.Status  = "CRITICAL"
            $result.Message = "Unexpected status $($response.StatusCode). Response: $($result.ResponseTimeMs)ms."
        } elseif ($result.ResponseTimeMs -gt $Config.MaxResponseTimeMs) {
            $result.Status  = "WARNING"
            $result.Message = "Slow response: $($result.ResponseTimeMs)ms (threshold: $($Config.MaxResponseTimeMs)ms)."
        } else {
            $result.Message = "Healthy. Status: $($response.StatusCode), Response: $($result.ResponseTimeMs)ms."
        }
    } catch {
        $result.Status  = "CRITICAL"
        $result.Message = "Request failed: $_"
    }

    return [PSCustomObject]$result
}

# ── Summary output ────────────────────────────────────────────────────────────
function Write-Summary {
    param([array]$Results)

    $icons = @{ OK = "✅"; WARNING = "⚠️ "; CRITICAL = "🚨"; ERROR = "❌" }
    $line  = "=" * 70

    Write-Host "`n$line"
    Write-Host "  PRODUCTION HEALTH MONITOR — $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') UTC"
    Write-Host $line

    foreach ($r in $Results) {
        $icon = $icons[$r.Status] ?? "❓"
        Write-Host "  $icon  $($r.CheckName.PadRight(35)) [$($r.Status)]"
        Write-Host "       $($r.Message)`n"
    }

    $allOk = ($Results | Where-Object { $_.Status -ne "OK" }).Count -eq 0
    $overall = if ($allOk) { "ALL CHECKS PASSED ✅" } else { "⚠️  ISSUES DETECTED — SEE ABOVE" }
    Write-Host ("-" * 70)
    Write-Host "  $overall"
    Write-Host "$line`n"
}

# ── Main ──────────────────────────────────────────────────────────────────────
Write-Log "Starting health monitor run (DryRun=$DryRun)..."

$allResults = @()

# Database checks
try {
    $dbResults = Get-DBMetrics -Config $Config
    $allResults += $dbResults
} catch {
    Write-Log "Database checks failed: $_" -Level "ERROR"
}

# Endpoint checks
foreach ($url in $Config.HealthEndpoints) {
    $allResults += Test-Endpoint -Url $url
}

if ($allResults.Count -eq 0) {
    Write-Log "No checks completed. Exiting." -Level "ERROR"
    exit 2
}

Write-Summary -Results $allResults
Write-ResultLog -Results $allResults

# Alert if any issues
$hasIssues = ($allResults | Where-Object { $_.Status -in @("WARNING", "CRITICAL", "ERROR") }).Count -gt 0

if ($hasIssues) {
    if ($DryRun) {
        Write-Log "[DRY RUN] Would send Slack alert (suppressed)."
    } else {
        Send-SlackAlert -Results $allResults -Config $Config
    }
    exit 1
}

Write-Log "All checks passed. No alert needed."
exit 0
