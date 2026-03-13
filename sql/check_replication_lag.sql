-- check_replication_lag.sql
-- Checks PostgreSQL streaming replication lag across all standbys

SELECT
    client_addr                                                         AS standby_host,
    state,
    sync_state,
    EXTRACT(EPOCH FROM write_lag)::INT                                  AS write_lag_sec,
    EXTRACT(EPOCH FROM flush_lag)::INT                                  AS flush_lag_sec,
    EXTRACT(EPOCH FROM replay_lag)::INT                                 AS replay_lag_sec,
    pg_wal_lsn_diff(sent_lsn, replay_lsn)                              AS bytes_behind,
    NOW()                                                               AS checked_at
FROM pg_stat_replication
ORDER BY replay_lag DESC NULLS LAST;
