-- create_metrics_table.sql
-- Run this once to set up the health monitor metrics history table
-- This table powers the Grafana dashboard

CREATE TABLE IF NOT EXISTS health_check_metrics (
    id              SERIAL PRIMARY KEY,
    checked_at      TIMESTAMPTZ     NOT NULL DEFAULT NOW(),
    environment     VARCHAR(50)     NOT NULL DEFAULT 'production',
    check_name      VARCHAR(100)    NOT NULL,
    status          VARCHAR(20)     NOT NULL,   -- OK / WARNING / CRITICAL / ERROR
    value           NUMERIC(12, 4),
    threshold       NUMERIC(12, 4),
    unit            VARCHAR(30),
    message         TEXT
);

-- Index for time-series queries used by Grafana
CREATE INDEX IF NOT EXISTS idx_hcm_checked_at
    ON health_check_metrics (checked_at DESC);

CREATE INDEX IF NOT EXISTS idx_hcm_check_name
    ON health_check_metrics (check_name, checked_at DESC);

-- Sample data for testing your Grafana dashboard before going live
INSERT INTO health_check_metrics (check_name, status, value, threshold, unit, message)
VALUES
    ('Transaction Error Rate', 'OK',       1.2,  5.0,   '%',        'Error rate healthy at 1.2%'),
    ('Transaction Error Rate', 'WARNING',  4.8,  5.0,   '%',        'Error rate approaching threshold: 4.8%'),
    ('Transaction Error Rate', 'CRITICAL', 8.4,  5.0,   '%',        '8.4% error rate — threshold breached'),
    ('Queue Depth',            'OK',       42,   1000,  'messages', 'Queue depth healthy at 42 messages'),
    ('Queue Depth',            'CRITICAL', 1243, 1000,  'messages', 'Queue depth exceeded threshold: 1243 messages'),
    ('Replication Lag',        'OK',       2,    30,    'seconds',  'Replication lag healthy at 2s'),
    ('Replication Lag',        'CRITICAL', 67,   30,    'seconds',  'Replication lag critical: 67s');
