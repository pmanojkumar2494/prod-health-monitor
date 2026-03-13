<#
.SYNOPSIS
    Send-SlackAlert — Posts health check results to Slack via REST API

.DESCRIPTION
    Builds a formatted Slack Block Kit message and POSTs it to a
    configured incoming webhook URL using Invoke-RestMethod.

.NOTES
    Author  : Manoj Kumar Purushothaman
    Purpose : SRE Portfolio — prod-health-monitor
#>

function Send-SlackAlert {
    [CmdletBinding()]
    param (
        [array]$Results,
        [hashtable]$Config
    )

    if (-not $Config.SlackWebhookUrl) {
        Write-Warning "SLACK_WEBHOOK_URL not configured — skipping Slack alert."
        return
    }

    $environment = $Config.Environment.ToUpper()
    $timestamp   = (Get-Date).ToUniversalTime().ToString("yyyy-MM-dd HH:mm:ss UTC")

    # Status counts
    $counts = @{ OK = 0; WARNING = 0; CRITICAL = 0; ERROR = 0 }
    foreach ($r in $Results) { $counts[$r.Status]++ }

    # Overall health
    $overall = if ($counts["CRITICAL"] -gt 0 -or $counts["ERROR"] -gt 0) { "🚨 DEGRADED" }
               elseif ($counts["WARNING"] -gt 0)                          { "⚠️ WARNING"  }
               else                                                         { "✅ HEALTHY"  }

    $colour  = if ($counts["CRITICAL"] -gt 0 -or $counts["ERROR"] -gt 0) { "#FF0000" }
               elseif ($counts["WARNING"] -gt 0)                          { "#FFA500" }
               else                                                         { "#36A64F" }

    $icons = @{ OK = "✅"; WARNING = "⚠️"; CRITICAL = "🚨"; ERROR = "❌" }

    # Build check lines
    $checkLines = ($Results | ForEach-Object {
        "$($icons[$_.Status]) *$($_.CheckName)*: $($_.Message)"
    }) -join "`n"

    $payload = @{
        attachments = @(
            @{
                color  = $colour
                blocks = @(
                    @{
                        type = "header"
                        text = @{ type = "plain_text"; text = "Production Health Monitor — $environment" }
                    },
                    @{
                        type   = "section"
                        fields = @(
                            @{ type = "mrkdwn"; text = "*Overall Status:*`n$overall" },
                            @{ type = "mrkdwn"; text = "*Checked At:*`n$timestamp" },
                            @{ type = "mrkdwn"; text = "*Checks Run:*`n$($Results.Count)" },
                            @{ type = "mrkdwn"; text = "*Summary:*`n✅ $($counts['OK'])  ⚠️ $($counts['WARNING'])  🚨 $($counts['CRITICAL'])  ❌ $($counts['ERROR'])" }
                        )
                    },
                    @{ type = "divider" },
                    @{
                        type = "section"
                        text = @{ type = "mrkdwn"; text = $checkLines }
                    },
                    @{
                        type     = "context"
                        elements = @(
                            @{ type = "mrkdwn"; text = "Automated by prod-health-monitor · github.com/YOUR_USERNAME/prod-health-monitor" }
                        )
                    }
                )
            }
        )
    }

    try {
        $body = $payload | ConvertTo-Json -Depth 10 -Compress
        $response = Invoke-RestMethod `
            -Uri    $Config.SlackWebhookUrl `
            -Method Post `
            -Body   $body `
            -ContentType "application/json"

        Write-Host "Slack alert sent successfully. Response: $response"
    } catch {
        Write-Error "Failed to send Slack alert: $_"
    }
}
