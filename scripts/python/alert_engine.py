"""
alert_engine.py — Alerting module for Production Health Monitor
Sends formatted Slack alerts and writes structured JSON logs.
"""

import json
import logging
import os
from datetime import datetime
from pathlib import Path
from typing import Union

import requests

from config import config

logger = logging.getLogger(__name__)

# Type alias for any check result dataclass
CheckResult = Union[object]

STATUS_EMOJI = {
    "OK":       "✅",
    "WARNING":  "⚠️",
    "CRITICAL": "🚨",
    "ERROR":    "❌",
}


def format_slack_message(results: list) -> dict:
    """
    Build a Slack Block Kit message payload from a list of check results.
    Returns a dict ready to POST to a Slack webhook.
    """
    environment = config.alerts.environment.upper()
    timestamp = datetime.utcnow().strftime("%Y-%m-%d %H:%M:%S UTC")

    # Count statuses
    counts = {"OK": 0, "WARNING": 0, "CRITICAL": 0, "ERROR": 0}
    for r in results:
        counts[r.status] = counts.get(r.status, 0) + 1

    # Overall health
    if counts["CRITICAL"] > 0 or counts["ERROR"] > 0:
        overall = "🚨 DEGRADED"
        header_colour = "#FF0000"
    elif counts["WARNING"] > 0:
        overall = "⚠️ WARNING"
        header_colour = "#FFA500"
    else:
        overall = "✅ HEALTHY"
        header_colour = "#36A64F"

    # Build individual check lines
    check_lines = []
    for r in results:
        emoji = STATUS_EMOJI.get(r.status, "❓")
        check_lines.append(f"{emoji} *{r.check_name}*: {r.message}")

    checks_text = "\n".join(check_lines)

    payload = {
        "attachments": [
            {
                "color": header_colour,
                "blocks": [
                    {
                        "type": "header",
                        "text": {
                            "type": "plain_text",
                            "text": f"Production Health Monitor — {environment}",
                        },
                    },
                    {
                        "type": "section",
                        "fields": [
                            {"type": "mrkdwn", "text": f"*Overall Status:*\n{overall}"},
                            {"type": "mrkdwn", "text": f"*Checked At:*\n{timestamp}"},
                            {"type": "mrkdwn", "text": f"*Checks Run:*\n{len(results)}"},
                            {
                                "type": "mrkdwn",
                                "text": (
                                    f"*Summary:*\n"
                                    f"✅ {counts['OK']}  "
                                    f"⚠️ {counts['WARNING']}  "
                                    f"🚨 {counts['CRITICAL']}  "
                                    f"❌ {counts['ERROR']}"
                                ),
                            },
                        ],
                    },
                    {"type": "divider"},
                    {
                        "type": "section",
                        "text": {"type": "mrkdwn", "text": checks_text},
                    },
                    {
                        "type": "context",
                        "elements": [
                            {
                                "type": "mrkdwn",
                                "text": "Automated by prod-health-monitor · github.com/YOUR_USERNAME/prod-health-monitor",
                            }
                        ],
                    },
                ],
            }
        ]
    }

    return payload


def send_slack_alert(results: list) -> bool:
    """
    Post the health check results to Slack.
    Returns True if successful, False otherwise.
    """
    webhook_url = config.alerts.slack_webhook_url

    if not webhook_url:
        logger.warning("SLACK_WEBHOOK_URL not configured — skipping Slack alert.")
        return False

    if config.dry_run:
        logger.info("[DRY RUN] Would send Slack alert (skipped).")
        return True

    payload = format_slack_message(results)

    try:
        response = requests.post(
            webhook_url,
            json=payload,
            timeout=10,
        )
        response.raise_for_status()
        logger.info("Slack alert sent successfully.")
        return True
    except requests.RequestException as e:
        logger.error(f"Failed to send Slack alert: {e}")
        return False


def write_log(results: list) -> None:
    """
    Append a structured JSON log entry for all check results.
    Creates the log directory if it doesn't exist.
    """
    log_path = Path(config.log_file)
    log_path.parent.mkdir(parents=True, exist_ok=True)

    log_entry = {
        "timestamp": datetime.utcnow().isoformat(),
        "environment": config.alerts.environment,
        "results": [
            {
                "check_name": r.check_name,
                "status": r.status,
                "message": r.message,
                "value": getattr(r, "value", None),
                "threshold": getattr(r, "threshold", None),
                "unit": getattr(r, "unit", None),
                "response_time_ms": getattr(r, "response_time_ms", None),
            }
            for r in results
        ],
    }

    with open(log_path, "a") as f:
        f.write(json.dumps(log_entry) + "\n")

    logger.info(f"Results written to {log_path}")


def should_alert(results: list) -> bool:
    """
    Returns True if any check is in WARNING, CRITICAL or ERROR state.
    Used to decide whether to send a Slack notification.
    """
    return any(r.status in ("WARNING", "CRITICAL", "ERROR") for r in results)
