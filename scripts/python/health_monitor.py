"""
health_monitor.py — Main orchestrator for Production Health Monitor
Run this script directly or let GitHub Actions schedule it every 15 minutes.

Usage:
    python health_monitor.py              # Normal run
    python health_monitor.py --dry-run   # Log results only, no Slack alert
"""

import argparse
import logging
import os
import sys
from datetime import datetime

from alert_engine import send_slack_alert, should_alert, write_log
from db_checks import run_all_db_checks
from endpoint_checks import run_all_endpoint_checks

# ── Logging setup ────────────────────────────────────────────────────────────
logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s  %(levelname)-8s  %(name)s — %(message)s",
    datefmt="%Y-%m-%d %H:%M:%S",
    handlers=[
        logging.StreamHandler(sys.stdout),
    ],
)
logger = logging.getLogger("health_monitor")


def print_summary(results: list) -> None:
    """Print a human-readable summary table to stdout."""
    width = 70
    print("\n" + "=" * width)
    print(f"  PRODUCTION HEALTH MONITOR — {datetime.utcnow().strftime('%Y-%m-%d %H:%M:%S UTC')}")
    print("=" * width)

    status_icons = {"OK": "✅", "WARNING": "⚠️ ", "CRITICAL": "🚨", "ERROR": "❌"}

    for r in results:
        icon = status_icons.get(r.status, "❓")
        print(f"  {icon}  {r.check_name:<35} [{r.status}]")
        print(f"       {r.message}")
        print()

    all_ok = all(r.status == "OK" for r in results)
    overall = "ALL CHECKS PASSED ✅" if all_ok else "⚠️  ISSUES DETECTED — SEE ABOVE"
    print("-" * width)
    print(f"  {overall}")
    print("=" * width + "\n")


def main() -> int:
    """
    Main entry point.
    Returns exit code: 0 = all healthy, 1 = issues detected, 2 = run error.
    """
    parser = argparse.ArgumentParser(description="Production Health Monitor")
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="Run checks and log results but do not send Slack alerts.",
    )
    args = parser.parse_args()

    if args.dry_run:
        os.environ["DRY_RUN"] = "true"
        logger.info("Dry run mode enabled — Slack alerts will be suppressed.")

    logger.info("Starting health monitor run...")

    all_results = []

    # ── Database checks ───────────────────────────────────────────────────
    try:
        db_results = run_all_db_checks()
        all_results.extend(db_results)
    except Exception as e:
        logger.error(f"Database checks failed entirely: {e}")

    # ── Endpoint checks ───────────────────────────────────────────────────
    try:
        endpoint_results = run_all_endpoint_checks()
        all_results.extend(endpoint_results)
    except Exception as e:
        logger.error(f"Endpoint checks failed entirely: {e}")

    if not all_results:
        logger.error("No checks were completed. Exiting.")
        return 2

    # ── Output ────────────────────────────────────────────────────────────
    print_summary(all_results)
    write_log(all_results)

    if should_alert(all_results):
        send_slack_alert(all_results)
        return 1

    logger.info("All checks passed. No alert needed.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
