"""
metrics_exporter.py — Prometheus metrics endpoint for Production Health Monitor

Exposes a /metrics HTTP endpoint that Prometheus can scrape.
Runs as a lightweight HTTP server alongside the main health monitor.

Usage:
    python metrics_exporter.py               # Starts on port 8000
    python metrics_exporter.py --port 9090   # Custom port

Prometheus scrape config (add to prometheus.yml):
    scrape_configs:
      - job_name: 'prod-health-monitor'
        static_configs:
          - targets: ['localhost:8000']
        scrape_interval: 60s
"""

import argparse
import logging
import sys
import time
from threading import Thread

from prometheus_client import (
    CollectorRegistry,
    Gauge,
    Counter,
    Info,
    start_http_server,
    REGISTRY,
)

from db_checks import run_all_db_checks
from endpoint_checks import run_all_endpoint_checks
from config import config

logger = logging.getLogger(__name__)

# ── Metric definitions ────────────────────────────────────────────────────────

# Gauges — current value at time of scrape
transaction_error_rate = Gauge(
    "phm_transaction_error_rate_pct",
    "Transaction error rate percentage in the last 5 minutes",
    ["environment"],
)

queue_depth = Gauge(
    "phm_queue_depth_messages",
    "Number of pending messages in the processing queue",
    ["environment"],
)

replication_lag = Gauge(
    "phm_replication_lag_seconds",
    "PostgreSQL streaming replication lag in seconds",
    ["environment"],
)

endpoint_up = Gauge(
    "phm_endpoint_up",
    "Whether the monitored endpoint is reachable (1 = up, 0 = down)",
    ["environment", "url"],
)

endpoint_response_time = Gauge(
    "phm_endpoint_response_time_ms",
    "HTTP endpoint response time in milliseconds",
    ["environment", "url"],
)

check_status = Gauge(
    "phm_check_status",
    "Health check status (0=OK, 1=WARNING, 2=CRITICAL, 3=ERROR)",
    ["environment", "check_name"],
)

# Counters — cumulative, never reset
total_checks_run = Counter(
    "phm_checks_total",
    "Total number of health check runs since startup",
    ["environment"],
)

total_alerts_fired = Counter(
    "phm_alerts_total",
    "Total number of Slack alerts fired since startup",
    ["environment", "severity"],
)

# Info — static labels about this instance
build_info = Info(
    "phm_build",
    "Build information for the health monitor",
)
build_info.info({
    "version": "1.0.0",
    "environment": config.alerts.environment,
    "project": "prod-health-monitor",
})

# Last scrape timestamp
last_scrape_timestamp = Gauge(
    "phm_last_scrape_timestamp_seconds",
    "Unix timestamp of the last successful metrics collection",
    ["environment"],
)

# ── Status mapping ────────────────────────────────────────────────────────────

STATUS_VALUE = {"OK": 0, "WARNING": 1, "CRITICAL": 2, "ERROR": 3}


def collect_metrics() -> None:
    """
    Run all health checks and update Prometheus gauges.
    Called on each collection cycle.
    """
    env = config.alerts.environment
    logger.info("Collecting metrics for Prometheus...")

    total_checks_run.labels(environment=env).inc()

    # ── Database checks ───────────────────────────────────────────────────
    try:
        db_results = run_all_db_checks()

        for result in db_results:
            status_val = STATUS_VALUE.get(result.status, 3)
            check_status.labels(
                environment=env,
                check_name=result.check_name,
            ).set(status_val)

            if result.check_name == "Transaction Error Rate" and result.value >= 0:
                transaction_error_rate.labels(environment=env).set(result.value)

            elif result.check_name == "Queue Depth" and result.value >= 0:
                queue_depth.labels(environment=env).set(result.value)

            elif result.check_name == "Replication Lag" and result.value >= 0:
                replication_lag.labels(environment=env).set(result.value)

            if result.status in ("CRITICAL", "ERROR"):
                total_alerts_fired.labels(
                    environment=env,
                    severity=result.status.lower(),
                ).inc()

    except Exception as e:
        logger.error(f"Failed to collect DB metrics: {e}")

    # ── Endpoint checks ───────────────────────────────────────────────────
    try:
        ep_results = run_all_endpoint_checks()

        for result in ep_results:
            is_up = 1 if result.status_code == 200 else 0
            endpoint_up.labels(environment=env, url=result.url).set(is_up)

            if result.response_time_ms >= 0:
                endpoint_response_time.labels(
                    environment=env,
                    url=result.url,
                ).set(result.response_time_ms)

            check_status.labels(
                environment=env,
                check_name=result.check_name,
            ).set(STATUS_VALUE.get(result.status, 3))

    except Exception as e:
        logger.error(f"Failed to collect endpoint metrics: {e}")

    last_scrape_timestamp.labels(environment=env).set(time.time())
    logger.info("Metrics collection complete.")


def run_collection_loop(interval_seconds: int = 60) -> None:
    """
    Background thread: collect metrics every `interval_seconds`.
    Prometheus will serve whatever the latest values are on each scrape.
    """
    while True:
        try:
            collect_metrics()
        except Exception as e:
            logger.error(f"Metrics collection loop error: {e}")
        time.sleep(interval_seconds)


def main() -> None:
    logging.basicConfig(
        level=logging.INFO,
        format="%(asctime)s  %(levelname)-8s  %(name)s — %(message)s",
        datefmt="%Y-%m-%d %H:%M:%S",
        handlers=[logging.StreamHandler(sys.stdout)],
    )

    parser = argparse.ArgumentParser(description="Prometheus metrics exporter")
    parser.add_argument(
        "--port", type=int, default=8000,
        help="Port to expose /metrics on (default: 8000)",
    )
    parser.add_argument(
        "--interval", type=int, default=60,
        help="Metrics collection interval in seconds (default: 60)",
    )
    args = parser.parse_args()

    logger.info(f"Starting Prometheus metrics exporter on port {args.port}...")
    logger.info(f"Collection interval: {args.interval}s")
    logger.info(f"Metrics available at: http://localhost:{args.port}/metrics")

    # Run an initial collection before starting the server
    collect_metrics()

    # Start background collection thread
    collector_thread = Thread(
        target=run_collection_loop,
        args=(args.interval,),
        daemon=True,
    )
    collector_thread.start()

    # Start Prometheus HTTP server (blocking)
    start_http_server(args.port)

    logger.info("Exporter running. Press Ctrl+C to stop.")
    try:
        while True:
            time.sleep(1)
    except KeyboardInterrupt:
        logger.info("Exporter stopped.")


if __name__ == "__main__":
    main()
