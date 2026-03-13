# On-Call Runbook — Production Health Monitor Alerts

## Transaction Error Rate — CRITICAL

**Trigger:** Error rate > 5% in the last 5 minutes

### Steps
1. Check the Slack alert message for the exact error rate and transaction counts
2. Connect to the application database and run:
   ```sql
   SELECT * FROM transactions
   WHERE status = 'FAILED'
     AND created_at >= NOW() - INTERVAL '10 minutes'
   ORDER BY created_at DESC
   LIMIT 50;
   ```
3. Look for common error codes or patterns
4. Check application logs for corresponding exceptions
5. If > 10% error rate: escalate to application team immediately
6. Raise an incident in ServiceNow / Jira

---

## Queue Depth — CRITICAL

**Trigger:** More than 1000 pending messages in the queue

### Steps
1. Check if the queue consumer is running:
   ```sql
   SELECT pid, state, query_start, query
   FROM pg_stat_activity
   WHERE state = 'active'
   ORDER BY query_start;
   ```
2. Check for locked rows blocking the consumer:
   ```sql
   SELECT * FROM pg_locks l
   JOIN pg_stat_activity a ON l.pid = a.pid
   WHERE NOT l.granted;
   ```
3. If consumer is down: restart the service
4. If lock is blocking: identify and resolve the blocking query

---

## Endpoint Down — CRITICAL

**Trigger:** Non-200 response from a monitored health URL

### Steps
1. Manually curl the endpoint from a different machine to confirm
2. Check load balancer health in AWS Console → EC2 → Target Groups
3. Check application server logs
4. If server is unreachable: check EC2 instance status
5. Initiate failover if primary is unrecoverable

---

## Replication Lag — CRITICAL

**Trigger:** Standby is > 30 seconds behind primary

### Steps
1. Check lag on primary:
   ```sql
   SELECT client_addr, state, replay_lag
   FROM pg_stat_replication;
   ```
2. Check network connectivity between primary and standby
3. If standby is significantly behind: monitor trend (growing or stabilising)
4. Do NOT failover unless primary shows signs of failure
