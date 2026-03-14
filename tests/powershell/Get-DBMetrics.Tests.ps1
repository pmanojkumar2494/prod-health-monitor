<#
.SYNOPSIS
    Pester tests for Get-DBMetrics.ps1

.DESCRIPTION
    Tests the DB metric check logic, mocking the psql CLI so no real
    database connection is required during test runs.

.NOTES
    Run with: Invoke-Pester tests/powershell/Get-DBMetrics.Tests.ps1 -Output Detailed
    Requires: Pester v5+
#>

BeforeAll {
    . "$PSScriptRoot/../../scripts/powershell/Get-DBMetrics.ps1"

    $script:Config = @{
        SlackWebhookUrl   = ""
        Environment       = "test"
        MaxErrorRatePct   = 5.0
        MaxQueueDepth     = 1000
        MaxReplLagSec     = 30
        MaxResponseTimeMs = 2000
        HealthEndpoints   = @()
        LogFile           = "logs/test.log"
    }
}

Describe "Get-DBMetrics - Transaction Error Rate" {

    Context "When error rate is below threshold" {

        It "Should return status OK" {
            # Mock psql to return: total=100, failed=2, error_rate=2.00
            Mock psql { return "100,2,2.00" }

            $results = Get-DBMetrics -Config $script:Config
            $txResult = $results | Where-Object { $_.CheckName -eq "Transaction Error Rate" }

            $txResult.Status | Should -Be "OK"
        }

        It "Should return the correct error rate value" {
            Mock psql { return "100,2,2.00" }

            $results = Get-DBMetrics -Config $script:Config
            $txResult = $results | Where-Object { $_.CheckName -eq "Transaction Error Rate" }

            $txResult.Value | Should -Be 2.0
        }
    }

    Context "When error rate meets or exceeds threshold" {

        It "Should return status CRITICAL when rate equals threshold" {
            # 5% exactly equals the threshold of 5.0
            Mock psql { return "100,5,5.00" }

            $results = Get-DBMetrics -Config $script:Config
            $txResult = $results | Where-Object { $_.CheckName -eq "Transaction Error Rate" }

            $txResult.Status | Should -Be "CRITICAL"
        }

        It "Should return status CRITICAL when rate exceeds threshold" {
            Mock psql { return "100,9,9.00" }

            $results = Get-DBMetrics -Config $script:Config
            $txResult = $results | Where-Object { $_.CheckName -eq "Transaction Error Rate" }

            $txResult.Status | Should -Be "CRITICAL"
        }

        It "Should include the error rate in the message" {
            Mock psql { return "100,9,9.00" }

            $results = Get-DBMetrics -Config $script:Config
            $txResult = $results | Where-Object { $_.CheckName -eq "Transaction Error Rate" }

            $txResult.Message | Should -Match "9"
        }
    }

    Context "When the DB query fails" {

        It "Should return status ERROR without throwing" {
            Mock psql { throw "connection refused" }

            { $results = Get-DBMetrics -Config $script:Config } | Should -Not -Throw

            $results = Get-DBMetrics -Config $script:Config
            $txResult = $results | Where-Object { $_.CheckName -eq "Transaction Error Rate" }
            $txResult.Status | Should -Be "ERROR"
        }

        It "Should return value of -1 on failure" {
            Mock psql { throw "timeout" }

            $results = Get-DBMetrics -Config $script:Config
            $txResult = $results | Where-Object { $_.CheckName -eq "Transaction Error Rate" }

            $txResult.Value | Should -Be -1
        }
    }
}

Describe "Get-DBMetrics - Queue Depth" {

    Context "When queue depth is healthy" {

        It "Should return status OK when depth is well below threshold" {
            # First mock call returns error rate data, second returns queue depth
            $script:CallCount = 0
            Mock psql {
                $script:CallCount++
                if ($script:CallCount -eq 1) { return "100,1,1.00" }   # error rate
                else                          { return "42" }            # queue depth
            }

            $results = Get-DBMetrics -Config $script:Config
            $qResult = $results | Where-Object { $_.CheckName -eq "Queue Depth" }

            $qResult.Status | Should -Be "OK"
        }

        It "Should return the correct depth value" {
            $script:CallCount = 0
            Mock psql {
                $script:CallCount++
                if ($script:CallCount -eq 1) { return "100,1,1.00" }
                else                          { return "42" }
            }

            $results = Get-DBMetrics -Config $script:Config
            $qResult = $results | Where-Object { $_.CheckName -eq "Queue Depth" }

            $qResult.Value | Should -Be 42
        }
    }

    Context "When queue depth exceeds threshold" {

        It "Should return status CRITICAL" {
            $script:CallCount = 0
            Mock psql {
                $script:CallCount++
                if ($script:CallCount -eq 1) { return "100,1,1.00" }
                else                          { return "1500" }
            }

            $results = Get-DBMetrics -Config $script:Config
            $qResult = $results | Where-Object { $_.CheckName -eq "Queue Depth" }

            $qResult.Status | Should -Be "CRITICAL"
        }
    }

    Context "When queue depth is in warning zone (80-99% of threshold)" {

        It "Should return status WARNING" {
            $script:CallCount = 0
            Mock psql {
                $script:CallCount++
                if ($script:CallCount -eq 1) { return "100,1,1.00" }
                else                          { return "850" }   # 85% of 1000
            }

            $results = Get-DBMetrics -Config $script:Config
            $qResult = $results | Where-Object { $_.CheckName -eq "Queue Depth" }

            $qResult.Status | Should -Be "WARNING"
        }
    }
}

Describe "Get-DBMetrics - Result structure" {

    BeforeEach {
        $script:CallCount = 0
        Mock psql {
            $script:CallCount++
            if ($script:CallCount -eq 1) { return "100,1,1.00" }
            else                          { return "42" }
        }
    }

    It "Should return exactly 2 results (error rate + queue depth)" {
        $results = Get-DBMetrics -Config $script:Config
        $results.Count | Should -Be 2
    }

    It "Should include CheckName on every result" {
        $results = Get-DBMetrics -Config $script:Config
        $results | ForEach-Object {
            $_.CheckName | Should -Not -BeNullOrEmpty
        }
    }

    It "Should include a non-empty Message on every result" {
        $results = Get-DBMetrics -Config $script:Config
        $results | ForEach-Object {
            $_.Message | Should -Not -BeNullOrEmpty
        }
    }

    It "Should include a Threshold on every result" {
        $results = Get-DBMetrics -Config $script:Config
        $results | ForEach-Object {
            $_.Threshold | Should -Not -BeNullOrEmpty
        }
    }
}
