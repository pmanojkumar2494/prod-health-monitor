<#
.SYNOPSIS
    Pester tests for Send-SlackAlert.ps1

.DESCRIPTION
    Tests Slack alert formatting, payload structure, and error handling
    without making real HTTP calls (uses Pester mocking).

.NOTES
    Run with: Invoke-Pester tests/powershell/Send-SlackAlert.Tests.ps1 -Output Detailed
    Requires: Pester v5+  (Install-Module Pester -Force)
#>

BeforeAll {
    # Load the module under test
    . "$PSScriptRoot/../../scripts/powershell/Send-SlackAlert.ps1"

    # Helper: build a mock check result
    function New-MockResult {
        param(
            [string]$CheckName,
            [string]$Status,
            [double]$Value,
            [double]$Threshold,
            [string]$Unit,
            [string]$Message
        )
        return [PSCustomObject]@{
            CheckName = $CheckName
            Status    = $Status
            Value     = $Value
            Threshold = $Threshold
            Unit      = $Unit
            Message   = $Message
        }
    }

    # Shared config used across tests
    $script:BaseConfig = @{
        SlackWebhookUrl   = "https://hooks.slack.com/services/FAKE/WEBHOOK/URL"
        Environment       = "test"
        MaxErrorRatePct   = 5.0
        MaxQueueDepth     = 1000
        MaxReplLagSec     = 30
        MaxResponseTimeMs = 2000
        HealthEndpoints   = @()
        LogFile           = "logs/test.log"
    }
}

Describe "Send-SlackAlert" {

    Context "When SLACK_WEBHOOK_URL is not configured" {

        It "Should warn and return without making an HTTP call" {
            $config = $script:BaseConfig.Clone()
            $config.SlackWebhookUrl = ""

            $results = @(New-MockResult "Transaction Error Rate" "CRITICAL" 8.4 5.0 "%" "Error rate critical")

            # Invoke-RestMethod should never be called
            Mock Invoke-RestMethod {}

            Send-SlackAlert -Results $results -Config $config

            Should -Invoke Invoke-RestMethod -Times 0
        }
    }

    Context "When all checks are healthy" {

        BeforeEach {
            $script:CapturedPayload = $null
            Mock Invoke-RestMethod {
                param($Uri, $Method, $Body, $ContentType)
                $script:CapturedPayload = $Body | ConvertFrom-Json -Depth 10
                return "ok"
            }
        }

        It "Should call Invoke-RestMethod exactly once" {
            $results = @(
                New-MockResult "Transaction Error Rate" "OK" 1.2 5.0 "%" "Healthy at 1.2%"
                New-MockResult "Queue Depth"            "OK" 42  1000 "messages" "Queue healthy"
            )

            Send-SlackAlert -Results $results -Config $script:BaseConfig

            Should -Invoke Invoke-RestMethod -Times 1
        }

        It "Should send to the configured webhook URL" {
            $results = @(New-MockResult "Queue Depth" "OK" 42 1000 "messages" "Healthy")

            Send-SlackAlert -Results $results -Config $script:BaseConfig

            Should -Invoke Invoke-RestMethod -ParameterFilter {
                $Uri -eq $script:BaseConfig.SlackWebhookUrl
            } -Times 1
        }

        It "Should use POST method" {
            $results = @(New-MockResult "Queue Depth" "OK" 42 1000 "messages" "Healthy")

            Send-SlackAlert -Results $results -Config $script:BaseConfig

            Should -Invoke Invoke-RestMethod -ParameterFilter {
                $Method -eq "Post"
            } -Times 1
        }

        It "Should set overall status to HEALTHY in the payload" {
            $results = @(
                New-MockResult "Transaction Error Rate" "OK" 1.2 5.0 "%" "Healthy"
                New-MockResult "Queue Depth"            "OK" 42  1000 "messages" "Healthy"
            )

            Send-SlackAlert -Results $results -Config $script:BaseConfig

            $fields = $script:CapturedPayload.attachments[0].blocks |
                Where-Object { $_.type -eq "section" } |
                Select-Object -First 1 -ExpandProperty fields

            $overallField = $fields | Where-Object { $_.text -like "*Overall Status*" }
            $overallField.text | Should -Match "HEALTHY"
        }

        It "Should use green colour for healthy status" {
            $results = @(New-MockResult "Queue Depth" "OK" 42 1000 "messages" "Healthy"))

            Send-SlackAlert -Results $results -Config $script:BaseConfig

            $script:CapturedPayload.attachments[0].color | Should -Be "#36A64F"
        }
    }

    Context "When one or more checks are CRITICAL" {

        BeforeEach {
            $script:CapturedPayload = $null
            Mock Invoke-RestMethod {
                param($Uri, $Method, $Body, $ContentType)
                $script:CapturedPayload = $Body | ConvertFrom-Json -Depth 10
                return "ok"
            }
        }

        It "Should use red colour for critical status" {
            $results = @(
                New-MockResult "Transaction Error Rate" "CRITICAL" 8.4 5.0 "%" "Error rate critical"
                New-MockResult "Queue Depth"            "OK"       42  1000 "messages" "Healthy"
            )

            Send-SlackAlert -Results $results -Config $script:BaseConfig

            $script:CapturedPayload.attachments[0].color | Should -Be "#FF0000"
        }

        It "Should show DEGRADED as overall status" {
            $results = @(
                New-MockResult "Transaction Error Rate" "CRITICAL" 8.4 5.0 "%" "Error rate critical"
            )

            Send-SlackAlert -Results $results -Config $script:BaseConfig

            $fields = $script:CapturedPayload.attachments[0].blocks |
                Where-Object { $_.type -eq "section" } |
                Select-Object -First 1 -ExpandProperty fields

            $overallField = $fields | Where-Object { $_.text -like "*Overall Status*" }
            $overallField.text | Should -Match "DEGRADED"
        }

        It "Should include the check name in the message body" {
            $results = @(
                New-MockResult "Transaction Error Rate" "CRITICAL" 8.4 5.0 "%" "Error rate is 8.4%"
            )

            Send-SlackAlert -Results $results -Config $script:BaseConfig

            $textBlock = $script:CapturedPayload.attachments[0].blocks |
                Where-Object { $_.type -eq "section" -and $_.text } |
                Select-Object -Last 1

            $textBlock.text.text | Should -Match "Transaction Error Rate"
        }
    }

    Context "When one or more checks are WARNING" {

        BeforeEach {
            $script:CapturedPayload = $null
            Mock Invoke-RestMethod {
                param($Uri, $Method, $Body, $ContentType)
                $script:CapturedPayload = $Body | ConvertFrom-Json -Depth 10
                return "ok"
            }
        }

        It "Should use orange colour for warning status" {
            $results = @(
                New-MockResult "Queue Depth" "WARNING" 850 1000 "messages" "Queue approaching threshold"
            )

            Send-SlackAlert -Results $results -Config $script:BaseConfig

            $script:CapturedPayload.attachments[0].color | Should -Be "#FFA500"
        }

        It "Should show WARNING as overall status" {
            $results = @(
                New-MockResult "Queue Depth" "WARNING" 850 1000 "messages" "Approaching threshold"
            )

            Send-SlackAlert -Results $results -Config $script:BaseConfig

            $fields = $script:CapturedPayload.attachments[0].blocks |
                Where-Object { $_.type -eq "section" } |
                Select-Object -First 1 -ExpandProperty fields

            $overallField = $fields | Where-Object { $_.text -like "*Overall Status*" }
            $overallField.text | Should -Match "WARNING"
        }
    }

    Context "When the HTTP call fails" {

        It "Should write an error without throwing" {
            Mock Invoke-RestMethod { throw "Network timeout" }

            $results = @(New-MockResult "Queue Depth" "CRITICAL" 1500 1000 "messages" "Queue full"))

            # Should not throw — errors are handled internally
            { Send-SlackAlert -Results $results -Config $script:BaseConfig } | Should -Not -Throw
        }
    }

    Context "Payload structure" {

        BeforeEach {
            $script:CapturedPayload = $null
            Mock Invoke-RestMethod {
                param($Uri, $Method, $Body, $ContentType)
                $script:CapturedPayload = $Body | ConvertFrom-Json -Depth 10
                return "ok"
            }
        }

        It "Should include the environment name in the header" {
            $results = @(New-MockResult "Queue Depth" "OK" 42 1000 "messages" "Healthy"))

            Send-SlackAlert -Results $results -Config $script:BaseConfig

            $header = $script:CapturedPayload.attachments[0].blocks |
                Where-Object { $_.type -eq "header" } |
                Select-Object -First 1

            $header.text.text | Should -Match "TEST"
        }

        It "Should include a context block with the project URL" {
            $results = @(New-MockResult "Queue Depth" "OK" 42 1000 "messages" "Healthy"))

            Send-SlackAlert -Results $results -Config $script:BaseConfig

            $contextBlock = $script:CapturedPayload.attachments[0].blocks |
                Where-Object { $_.type -eq "context" } |
                Select-Object -First 1

            $contextBlock.elements[0].text | Should -Match "prod-health-monitor"
        }

        It "Should include a divider block" {
            $results = @(New-MockResult "Queue Depth" "OK" 42 1000 "messages" "Healthy"))

            Send-SlackAlert -Results $results -Config $script:BaseConfig

            $divider = $script:CapturedPayload.attachments[0].blocks |
                Where-Object { $_.type -eq "divider" }

            $divider | Should -Not -BeNullOrEmpty
        }

        It "Should send Content-Type as application/json" {
            $results = @(New-MockResult "Queue Depth" "OK" 42 1000 "messages" "Healthy"))

            Send-SlackAlert -Results $results -Config $script:BaseConfig

            Should -Invoke Invoke-RestMethod -ParameterFilter {
                $ContentType -eq "application/json"
            } -Times 1
        }
    }
}
