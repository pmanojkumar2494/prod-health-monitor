"""
endpoint_checks.py — HTTP health check module for Production Health Monitor
Polls application endpoints and checks response codes and latency.
"""

import logging
import time
from dataclasses import dataclass
from datetime import datetime

import requests
from requests.exceptions import RequestException

from config import config

logger = logging.getLogger(__name__)


@dataclass
class EndpointCheckResult:
    check_name: str
    url: str
    status: str           # "OK", "WARNING", "CRITICAL", "ERROR"
    status_code: int
    response_time_ms: float
    threshold_ms: float
    message: str
    checked_at: datetime = None

    def __post_init__(self):
        if self.checked_at is None:
            self.checked_at = datetime.utcnow()

    @property
    def is_healthy(self) -> bool:
        return self.status == "OK"


def check_endpoint(url: str) -> EndpointCheckResult:
    """
    Perform a GET request to the given URL and evaluate:
    - HTTP status code (expected: 200)
    - Response time (threshold from config)
    """
    threshold_ms = config.thresholds.max_response_time_ms
    expected_code = config.thresholds.expected_status_code

    try:
        start = time.perf_counter()
        response = requests.get(url, timeout=10, allow_redirects=True)
        elapsed_ms = (time.perf_counter() - start) * 1000

        status_code = response.status_code
        response_time_ms = round(elapsed_ms, 2)

        # Determine health status
        if status_code != expected_code:
            status = "CRITICAL"
            message = (
                f"Unexpected status code {status_code} "
                f"(expected {expected_code}). "
                f"Response time: {response_time_ms}ms."
            )
        elif response_time_ms > threshold_ms:
            status = "WARNING"
            message = (
                f"Slow response: {response_time_ms}ms "
                f"(threshold: {threshold_ms}ms). "
                f"Status code: {status_code}."
            )
        else:
            status = "OK"
            message = (
                f"Healthy. Status: {status_code}, "
                f"Response time: {response_time_ms}ms."
            )

        return EndpointCheckResult(
            check_name=f"Endpoint: {url}",
            url=url,
            status=status,
            status_code=status_code,
            response_time_ms=response_time_ms,
            threshold_ms=threshold_ms,
            message=message,
        )

    except RequestException as e:
        logger.error(f"Endpoint check failed for {url}: {e}")
        return EndpointCheckResult(
            check_name=f"Endpoint: {url}",
            url=url,
            status="CRITICAL",
            status_code=0,
            response_time_ms=-1,
            threshold_ms=threshold_ms,
            message=f"Request failed: {e}",
        )


def run_all_endpoint_checks() -> list[EndpointCheckResult]:
    """Run health checks for all configured endpoints."""
    if not config.endpoints.urls:
        logger.warning("No endpoints configured. Set HEALTH_ENDPOINTS in .env")
        return []

    logger.info(f"Checking {len(config.endpoints.urls)} endpoint(s)...")
    return [check_endpoint(url) for url in config.endpoints.urls]
