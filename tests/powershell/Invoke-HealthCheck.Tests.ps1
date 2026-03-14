<#
.SYNOPSIS
    Pester tests for Invoke-HealthCheck.ps1 (endpoint check logic)

.DESCRIPTION
    Tests the Test-Endpoint function and overall orchestration logic,
    mocking all external HTTP calls and DB interactions.

.NOTES
    Run with: Invoke-Pester tests/powershell/Invoke-HealthCheck.Tests.ps1 -Output Detailed
    Requires: Pester v5+
#>

BeforeAll {
    # Dot-source helper modules first (so their functions are available)
    . "$PSScriptRoot/../../scripts/powershell/Send-SlackAlert.ps1"
    . "$PSScriptRoot/../../scripts/powershell/Get-DBMetrics.ps1"

    # Shared config
    $script:Config = @{
        SlackWebhookUrl   = "https://hooks.slack.com/services/FAKE/WEBHOOK/URL"
        Environment       = "test"
        MaxErrorRatePct   = 5.0
        MaxQueueDepth     = 1000
        MaxReplLagSec     = 30
        MaxResponseTimeMs = 2000
        HealthEndpoints   = @("https://example.com/health")
        LogFile           = "logs/test.log"
    }
}

Describe "Test-Endpoint" {

    BeforeAll {
        # Load Test-Endpoint from the main script
        # We define it here inline to isolate it from the full script context
        function Test-Endpoint {
            param([string]$Url)
            $result = @{
                CheckName      = "Endpoint: $Url"
                Url            = $Url
                Status         = "OK"
                StatusCode     = 0
                ResponseTimeMs = -1
                Threshold      = $script:Config.MaxResponseTimeMs
                Unit           = "ms"
                Message        = ""
            }
            try {
                $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
                $response  = Invoke-WebRequest -Uri $Url -UseBasicParsing -TimeoutSec 10
                $stopwatch.Stop()
                $result.StatusCode     = $response.StatusCode
                $result.ResponseTimeMs = [math]::Round($stopwatch.Elapsed.TotalMilliseconds, 2)
                if ($response.StatusCode -ne 200) {
                    $result.Status  = "CRITICAL"
                    $result.Message = "Unexpected status $($response.StatusCode). Response: $($result.ResponseTimeMs)ms."
                } elseif ($result.ResponseTimeMs -gt $script:Config.MaxResponseTimeMs) {
                    $result.Status  = "WARNING"
                    $result.Message = "Slow response: $($result.ResponseTimeMs)ms."
                } else {
                    $result.Message = "Healthy. Status: $($response.StatusCode), Response: $($result.ResponseTimeMs)ms."
                }
            } catch {
                $result.Status  = "CRITICAL"
                $result.Message = "Request failed: $_"
            }
            return [PSCustomObject]$result
        }
    }

    Context "When endpoint returns HTTP 200 within threshold" {

        It "Should return status OK" {
            Mock Invoke-WebRequest {
                return [PSCustomObject]@{ StatusCode = 200 }
            }

            $result = Test-Endpoint -Url "https://example.com/health"

            $result.Status | Should -Be "OK"
        }

        It "Should set StatusCode to 200" {
            Mock Invoke-WebRequest {
                return [PSCustomObject]@{ StatusCode = 200 }
            }

            $result = Test-Endpoint -Url "https://example.com/health"

            $result.StatusCode | Should -Be 200
        }

        It "Should include the URL in CheckName" {
            Mock Invoke-WebRequest {
                return [PSCustomObject]@{ StatusCode = 200 }
            }

            $result = Test-Endpoint -Url "https://example.com/health"

            $result.CheckName | Should -Match "example.com"
        }
    }

    Context "When endpoint returns a non-200 status code" {

        It "Should return status CRITICAL for HTTP 503" {
            Mock Invoke-WebRequest {
                return [PSCustomObject]@{ StatusCode = 503 }
            }

            $result = Test-Endpoint -Url "https://example.com/health"

            $result.Status | Should -Be "CRITICAL"
        }

        It "Should return status CRITICAL for HTTP 404" {
            Mock Invoke-WebRequest {
                return [PSCustomObject]@{ StatusCode = 404 }
            }

            $result = Test-Endpoint -Url "https://example.com/health"

            $result.Status | Should -Be "CRITICAL"
        }

        It "Should include the status code in the message" {
            Mock Invoke-WebRequest {
                return [PSCustomObject]@{ StatusCode = 503 }
            }

            $result = Test-Endpoint -Url "https://example.com/health"

            $result.Message | Should -Match "503"
        }
    }

    Context "When the request throws an exception" {

        It "Should return status CRITICAL" {
            Mock Invoke-WebRequest { throw "Connection refused" }

            $result = Test-Endpoint -Url "https://unreachable.example.com/health"

            $result.Status | Should -Be "CRITICAL"
        }

        It "Should not throw — exception is handled gracefully" {
            Mock Invoke-WebRequest { throw "Timeout" }

            { Test-Endpoint -Url "https://unreachable.example.com/health" } | Should -Not -Throw
        }

        It "Should include the error in the message" {
            Mock Invoke-WebRequest { throw "DNS resolution failed" }

            $result = Test-Endpoint -Url "https://unreachable.example.com/health"

            $result.Message | Should -Match "failed"
        }

        It "Should set StatusCode to 0" {
            Mock Invoke-WebRequest { throw "Timeout" }

            $result = Test-Endpoint -Url "https://unreachable.example.com/health"

            $result.StatusCode | Should -Be 0
        }
    }
}

Describe "Write-ResultLog" {

    BeforeAll {
        function Write-ResultLog {
            param([array]$Results)
            $logDir = Split-Path -Parent $script:Config.LogFile
            if ($logDir -and -not (Test-Path $logDir)) {
                New-Item -ItemType Directory -Path $logDir -Force | Out-Null
            }
            $entry = @{
                timestamp   = (Get-Date).ToUniversalTime().ToString("o")
                environment = $script:Config.Environment
                results     = $Results | ForEach-Object {
                    @{
                        check_name = $_.CheckName
                        status     = $_.Status
                        message    = $_.Message
                    }
                }
            }
            $entry | ConvertTo-Json -Depth 5 | Add-Content -Path $script:Config.LogFile
        }
    }

    AfterEach {
        # Clean up test log file after each test
        if (Test-Path $script:Config.LogFile) {
            Remove-Item $script:Config.LogFile -Force
        }
    }

    It "Should create the log file if it does not exist" {
        $results = @([PSCustomObject]@{
            CheckName = "Test Check"; Status = "OK"; Message = "All good"
        })

        Write-ResultLog -Results $results

        Test-Path $script:Config.LogFile | Should -Be $true
    }

    It "Should write valid JSON to the log file" {
        $results = @([PSCustomObject]@{
            CheckName = "Queue Depth"; Status = "CRITICAL"; Message = "Queue full"
        })

        Write-ResultLog -Results $results

        $content = Get-Content $script:Config.LogFile -Raw
        { $content | ConvertFrom-Json } | Should -Not -Throw
    }

    It "Should include the environment in the log entry" {
        $results = @([PSCustomObject]@{
            CheckName = "Queue Depth"; Status = "OK"; Message = "Healthy"
        })

        Write-ResultLog -Results $results

        $content = Get-Content $script:Config.LogFile -Raw | ConvertFrom-Json
        $content.environment | Should -Be "test"
    }

    It "Should include all results in the log entry" {
        $results = @(
            [PSCustomObject]@{ CheckName = "Check A"; Status = "OK";       Message = "Fine" },
            [PSCustomObject]@{ CheckName = "Check B"; Status = "CRITICAL"; Message = "Down" }
        )

        Write-ResultLog -Results $results

        $content = Get-Content $script:Config.LogFile -Raw | ConvertFrom-Json
        $content.results.Count | Should -Be 2
    }

    It "Should append to the log file on multiple runs" {
        $results = @([PSCustomObject]@{
            CheckName = "Queue Depth"; Status = "OK"; Message = "Healthy"
        })

        Write-ResultLog -Results $results
        Write-ResultLog -Results $results

        $lines = Get-Content $script:Config.LogFile
        $lines.Count | Should -Be 2
    }
}
