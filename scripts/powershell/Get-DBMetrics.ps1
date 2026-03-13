<#
.SYNOPSIS
    Get-DBMetrics — Database health checks via PowerShell

.DESCRIPTION
    Connects to PostgreSQL using the Npgsql .NET library and runs
    the same diagnostic queries as db_checks.py.
    Requires: Install-Package Npgsql (or use via Docker psql fallback below)

.NOTES
    Author  : Manoj Kumar Purushothaman
    Purpose : SRE Portfolio — prod-health-monitor
#>

function Get-DBMetrics {
    [CmdletBinding()]
    param (
        [hashtable]$Config
    )

    $results = @()

    # ── Connection string ─────────────────────────────────────────────────
    $connStr = "Host=$($env:DB_HOST ?? 'localhost');" +
               "Port=$($env:DB_PORT ?? '5432');" +
               "Database=$($env:DB_NAME ?? 'appdb');" +
               "Username=$($env:DB_USER ?? 'postgres');" +
               "Password=$($env:DB_PASSWORD ?? '');" +
               "Timeout=10;"

    function Invoke-PSQLQuery {
        param([string]$Query)
        # Fallback: use psql CLI if Npgsql is unavailable
        # Requires psql on PATH (available if PostgreSQL client tools installed)
        $env:PGPASSWORD = $env:DB_PASSWORD
        $output = $Query | psql `
            -h ($env:DB_HOST ?? "localhost") `
            -p ($env:DB_PORT ?? "5432") `
            -U ($env:DB_USER ?? "postgres") `
            -d ($env:DB_NAME ?? "appdb") `
            --csv --tuples-only --no-align 2>&1
        return $output
    }

    # ── Transaction error rate ────────────────────────────────────────────
    $errorRateQuery = @"
WITH recent_transactions AS (
    SELECT status, COUNT(*) AS tx_count
    FROM transactions
    WHERE created_at >= NOW() - INTERVAL '5 minutes'
    GROUP BY status
),
summary AS (
    SELECT
        COALESCE(SUM(tx_count),0) AS total,
        COALESCE(SUM(CASE WHEN status='FAILED' THEN tx_count ELSE 0 END),0) AS failed
    FROM recent_transactions
)
SELECT total, failed,
    CASE WHEN total=0 THEN 0
         ELSE ROUND((failed::NUMERIC/total)*100,2) END AS error_rate_pct
FROM summary;
"@

    try {
        $raw   = Invoke-PSQLQuery -Query $errorRateQuery
        $parts = ($raw | Select-Object -Last 1) -split ","
        $total     = [int]$parts[0]
        $failed    = [int]$parts[1]
        $errorRate = [double]$parts[2]
        $threshold = $Config.MaxErrorRatePct

        $status = if ($errorRate -ge $threshold) { "CRITICAL" } else { "OK" }
        $msg    = "$errorRate% error rate ($failed/$total transactions). Threshold: $threshold%."

        $results += [PSCustomObject]@{
            CheckName = "Transaction Error Rate"
            Status    = $status
            Value     = $errorRate
            Threshold = $threshold
            Unit      = "%"
            Message   = $msg
        }
    } catch {
        $results += [PSCustomObject]@{
            CheckName = "Transaction Error Rate"
            Status    = "ERROR"
            Value     = -1
            Threshold = $Config.MaxErrorRatePct
            Unit      = "%"
            Message   = "Check failed: $_"
        }
    }

    # ── Queue depth ───────────────────────────────────────────────────────
    $queueQuery = @"
SELECT COUNT(*) AS queue_depth
FROM message_queue
WHERE status = 'PENDING'
  AND created_at >= NOW() - INTERVAL '5 minutes';
"@

    try {
        $raw       = Invoke-PSQLQuery -Query $queueQuery
        $depth     = [int]($raw | Select-Object -Last 1).Trim()
        $threshold = $Config.MaxQueueDepth

        $status = if ($depth -ge $threshold)              { "CRITICAL" }
                  elseif ($depth -ge $threshold * 0.8)    { "WARNING"  }
                  else                                     { "OK"       }
        $msg = "Queue depth: $depth messages. Threshold: $threshold."

        $results += [PSCustomObject]@{
            CheckName = "Queue Depth"
            Status    = $status
            Value     = $depth
            Threshold = $threshold
            Unit      = "messages"
            Message   = $msg
        }
    } catch {
        $results += [PSCustomObject]@{
            CheckName = "Queue Depth"
            Status    = "ERROR"
            Value     = -1
            Threshold = $Config.MaxQueueDepth
            Unit      = "messages"
            Message   = "Check failed: $_"
        }
    }

    return $results
}
