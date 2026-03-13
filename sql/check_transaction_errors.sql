-- check_transaction_errors.sql
-- Calculates transaction error rate over the last 5 minutes
-- Uses CTE for readability and window functions for trend analysis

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
        COALESCE(SUM(tx_count), 0)                              AS total,
        COALESCE(SUM(CASE WHEN status = 'FAILED'
                       THEN tx_count ELSE 0 END), 0)            AS failed
    FROM recent_transactions
)
SELECT
    total,
    failed,
    CASE
        WHEN total = 0 THEN 0
        ELSE ROUND((failed::NUMERIC / total) * 100, 2)
    END AS error_rate_pct,
    NOW() AS checked_at
FROM summary;
