-- check_queue_depth.sql
-- Checks message queue backlog with trend analysis using LAG window function

WITH queue_snapshots AS (
    SELECT
        DATE_TRUNC('minute', created_at)    AS snapshot_minute,
        COUNT(*)                            AS queue_depth
    FROM message_queue
    WHERE
        status   = 'PENDING'
        AND created_at >= NOW() - INTERVAL '15 minutes'
    GROUP BY DATE_TRUNC('minute', created_at)
),
with_trend AS (
    SELECT
        snapshot_minute,
        queue_depth,
        LAG(queue_depth, 1) OVER (ORDER BY snapshot_minute)      AS prev_depth,
        queue_depth
            - LAG(queue_depth, 1) OVER (ORDER BY snapshot_minute) AS depth_delta
    FROM queue_snapshots
)
SELECT
    snapshot_minute,
    queue_depth,
    COALESCE(depth_delta, 0)                                      AS depth_delta,
    CASE
        WHEN depth_delta > 0  THEN 'GROWING'
        WHEN depth_delta < 0  THEN 'SHRINKING'
        ELSE                       'STABLE'
    END                                                           AS trend,
    NOW()                                                         AS checked_at
FROM with_trend
ORDER BY snapshot_minute DESC
LIMIT 5;
