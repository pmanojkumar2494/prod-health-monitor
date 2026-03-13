"""
db_checks.py — SQL diagnostic queries for Production Health Monitor
Connects to PostgreSQL and runs health checks using CTEs and window functions.
"""

import logging
from dataclasses import dataclass
from datetime import datetime
from typing import Optional

import psycopg2
import psycopg2.extras

from config import config

logger = logging.getLogger(__name__)


@dataclass
class DBCheckResult:
    check_name: str
    status: str          # "OK", "WARNING", "CRITICAL", "ERROR"
    value: float
    threshold: float
    unit: str
    message: str
    checked_at: datetime = None

    def __post_init__(self):
        if self.checked_at is None:
            self.checked_at = datetime.utcnow()

    @property
    def is_healthy(self) -> bool:
        return self.status == "OK"


def get_connection():
    """Create and return a PostgreSQL connection."""
    try:
        conn = psycopg2.connect(
            host=config.db.host,
            port=config.db.port,
            dbname=config.db.name,
            user=config.db.user,
            password=config.db.password,
            connect_timeout=10,
        )
        return conn
    except psycopg2.OperationalError as e:
        logger.error(f"Database connection failed: {e}")
        raise


def check_transaction_error_rate() -> DBCheckResult:
    """
    Query transaction error rate over the last 5 minutes.
    Uses a CTE to calculate total vs failed transactions.
    """
    query = """
        WITH recent_transactions AS (
            SELECT
                status,
                COUNT(*) AS tx_count
            FROM transactions
            WHERE created_at >= NOW() - INTERVAL '5 minutes'
            GROUP BY status
        ),
        summary AS (
            SELECT
                COALESCE(SUM(tx_count), 0)                          AS total,
                COALESCE(SUM(CASE WHEN status = 'FAILED'
                               THEN tx_count ELSE 0 END), 0)        AS failed
            FROM recent_transactions
        )
        SELECT
            total,
            failed,
            CASE
                WHEN total = 0 THEN 0
                ELSE ROUND((failed::NUMERIC / total) * 100, 2)
            END AS error_rate_pct
        FROM summary;
    """
    threshold = config.thresholds.max_error_rate_pct

    try:
        with get_connection() as conn:
            with conn.cursor(cursor_factory=psycopg2.extras.DictCursor) as cur:
                cur.execute(query)
                row = cur.fetchone()

        error_rate = float(row["error_rate_pct"])
        total = int(row["total"])
        failed = int(row["failed"])

        if error_rate >= threshold:
            status = "CRITICAL"
            message = (
                f"{error_rate}% error rate in last 5 mins "
                f"({failed}/{total} transactions failed). "
                f"Threshold: {threshold}%"
            )
        else:
            status = "OK"
            message = (
                f"Error rate healthy at {error_rate}% "
                f"({failed}/{total} transactions failed)."
            )

        return DBCheckResult(
            check_name="Transaction Error Rate",
            status=status,
            value=error_rate,
            threshold=threshold,
            unit="%",
            message=message,
        )

    except Exception as e:
        logger.error(f"check_transaction_error_rate failed: {e}")
        return DBCheckResult(
            check_name="Transaction Error Rate",
            status="ERROR",
            value=-1,
            threshold=threshold,
            unit="%",
            message=f"Check failed: {e}",
        )


def check_queue_depth() -> DBCheckResult:
    """
    Check for messages stuck in the processing queue.
    Uses a window function to show trend over last 3 intervals.
    """
    query = """
        WITH queue_snapshots AS (
            SELECT
                DATE_TRUNC('minute', created_at)    AS snapshot_minute,
                COUNT(*)                            AS queue_depth
            FROM message_queue
            WHERE
                status = 'PENDING'
                AND created_at >= NOW() - INTERVAL '15 minutes'
            GROUP BY DATE_TRUNC('minute', created_at)
        ),
        with_trend AS (
            SELECT
                snapshot_minute,
                queue_depth,
                LAG(queue_depth, 1) OVER (ORDER BY snapshot_minute) AS prev_depth,
                queue_depth - LAG(queue_depth, 1)
                    OVER (ORDER BY snapshot_minute)                  AS depth_delta
            FROM queue_snapshots
        )
        SELECT
            queue_depth,
            depth_delta,
            CASE
                WHEN depth_delta > 0 THEN 'GROWING'
                WHEN depth_delta < 0 THEN 'SHRINKING'
                ELSE 'STABLE'
            END AS trend
        FROM with_trend
        ORDER BY snapshot_minute DESC
        LIMIT 1;
    """
    threshold = config.thresholds.max_queue_depth

    try:
        with get_connection() as conn:
            with conn.cursor(cursor_factory=psycopg2.extras.DictCursor) as cur:
                cur.execute(query)
                row = cur.fetchone()

        if row is None:
            return DBCheckResult(
                check_name="Queue Depth",
                status="OK",
                value=0,
                threshold=threshold,
                unit="messages",
                message="Queue is empty.",
            )

        depth = int(row["queue_depth"])
        trend = row["trend"]
        delta = row["depth_delta"] or 0

        if depth >= threshold:
            status = "CRITICAL"
        elif depth >= threshold * 0.8:
            status = "WARNING"
        else:
            status = "OK"

        message = (
            f"Queue depth: {depth} messages (trend: {trend}, "
            f"delta: {delta:+d}). Threshold: {threshold}."
        )

        return DBCheckResult(
            check_name="Queue Depth",
            status=status,
            value=depth,
            threshold=threshold,
            unit="messages",
            message=message,
        )

    except Exception as e:
        logger.error(f"check_queue_depth failed: {e}")
        return DBCheckResult(
            check_name="Queue Depth",
            status="ERROR",
            value=-1,
            threshold=threshold,
            unit="messages",
            message=f"Check failed: {e}",
        )


def check_replication_lag() -> DBCheckResult:
    """
    Check PostgreSQL streaming replication lag in seconds.
    Only meaningful on a primary server with active standbys.
    """
    query = """
        SELECT
            client_addr,
            state,
            EXTRACT(EPOCH FROM (NOW() - write_lag))::INT   AS write_lag_sec,
            EXTRACT(EPOCH FROM (NOW() - replay_lag))::INT  AS replay_lag_sec
        FROM pg_stat_replication
        ORDER BY replay_lag DESC NULLS LAST
        LIMIT 1;
    """
    threshold = config.thresholds.max_replication_lag_seconds

    try:
        with get_connection() as conn:
            with conn.cursor(cursor_factory=psycopg2.extras.DictCursor) as cur:
                cur.execute(query)
                row = cur.fetchone()

        if row is None:
            return DBCheckResult(
                check_name="Replication Lag",
                status="OK",
                value=0,
                threshold=threshold,
                unit="seconds",
                message="No replication standbys found (standalone or check not applicable).",
            )

        lag = int(row["replay_lag_sec"] or 0)
        client = row["client_addr"]

        if lag >= threshold:
            status = "CRITICAL"
        elif lag >= threshold * 0.7:
            status = "WARNING"
        else:
            status = "OK"

        message = (
            f"Replication lag: {lag}s for standby {client}. "
            f"Threshold: {threshold}s."
        )

        return DBCheckResult(
            check_name="Replication Lag",
            status=status,
            value=lag,
            threshold=threshold,
            unit="seconds",
            message=message,
        )

    except Exception as e:
        logger.error(f"check_replication_lag failed: {e}")
        return DBCheckResult(
            check_name="Replication Lag",
            status="ERROR",
            value=-1,
            threshold=threshold,
            unit="seconds",
            message=f"Check failed: {e}",
        )


def run_all_db_checks() -> list[DBCheckResult]:
    """Run all database checks and return results."""
    logger.info("Running database health checks...")
    return [
        check_transaction_error_rate(),
        check_queue_depth(),
        check_replication_lag(),
    ]
