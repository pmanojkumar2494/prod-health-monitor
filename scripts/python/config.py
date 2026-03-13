"""
config.py — Configuration loader for Production Health Monitor
Reads settings from environment variables (set in .env or GitHub Actions secrets)
"""

import os
from dataclasses import dataclass, field
from typing import List
from dotenv import load_dotenv

load_dotenv()


@dataclass
class DatabaseConfig:
    host: str = os.getenv("DB_HOST", "localhost")
    port: int = int(os.getenv("DB_PORT", "5432"))
    name: str = os.getenv("DB_NAME", "appdb")
    user: str = os.getenv("DB_USER", "postgres")
    password: str = os.getenv("DB_PASSWORD", "")

    @property
    def connection_string(self) -> str:
        return (
            f"postgresql://{self.user}:{self.password}"
            f"@{self.host}:{self.port}/{self.name}"
        )


@dataclass
class AlertConfig:
    slack_webhook_url: str = os.getenv("SLACK_WEBHOOK_URL", "")
    alert_channel: str = os.getenv("SLACK_CHANNEL", "#sre-alerts")
    environment: str = os.getenv("ENVIRONMENT", "production")


@dataclass
class ThresholdConfig:
    # Transaction error rate — alert if above this % in the last 5 minutes
    max_error_rate_pct: float = float(os.getenv("MAX_ERROR_RATE_PCT", "5.0"))
    # Queue depth — alert if more than this many messages are stuck
    max_queue_depth: int = int(os.getenv("MAX_QUEUE_DEPTH", "1000"))
    # Replication lag — alert if behind by more than this many seconds
    max_replication_lag_seconds: int = int(os.getenv("MAX_REPLICATION_LAG_SEC", "30"))
    # HTTP endpoint — alert if response time exceeds this (ms)
    max_response_time_ms: int = int(os.getenv("MAX_RESPONSE_TIME_MS", "2000"))
    # HTTP endpoint — alert if status code is not 200
    expected_status_code: int = 200


@dataclass
class EndpointConfig:
    """
    Configure application endpoints to health-check.
    Format in .env:  HEALTH_ENDPOINTS=https://app1/health,https://app2/health
    """
    urls: List[str] = field(default_factory=lambda: [
        url.strip()
        for url in os.getenv("HEALTH_ENDPOINTS", "").split(",")
        if url.strip()
    ])


@dataclass
class AppConfig:
    db: DatabaseConfig = field(default_factory=DatabaseConfig)
    alerts: AlertConfig = field(default_factory=AlertConfig)
    thresholds: ThresholdConfig = field(default_factory=ThresholdConfig)
    endpoints: EndpointConfig = field(default_factory=EndpointConfig)
    log_file: str = os.getenv("LOG_FILE", "logs/health_monitor.log")
    dry_run: bool = os.getenv("DRY_RUN", "false").lower() == "true"


# Singleton — import this anywhere in the project
config = AppConfig()
