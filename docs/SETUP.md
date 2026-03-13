# Setup Guide

## Local Setup (5 minutes)

### 1. Prerequisites
- Python 3.10+
- PostgreSQL (or Docker)
- Git

### 2. Clone and configure
```bash
git clone https://github.com/YOUR_USERNAME/prod-health-monitor.git
cd prod-health-monitor
cp .env.example .env
# Edit .env with your real values
```

### 3. Install Python dependencies
```bash
pip install -r requirements.txt
```

### 4. Start a local PostgreSQL with Docker (optional)
```bash
docker run -d \
  --name pg-health-monitor \
  -e POSTGRES_PASSWORD=test \
  -e POSTGRES_DB=appdb \
  -p 5432:5432 \
  postgres:15
```

### 5. Create database tables
```bash
psql -h localhost -U postgres -d appdb -f sql/create_metrics_table.sql
```

### 6. Run the monitor
```bash
cd scripts/python
python health_monitor.py --dry-run     # Test without Slack alerts
python health_monitor.py               # Full run
```

---

## GitHub Actions Setup

1. Go to your repo → **Settings → Secrets and variables → Actions**
2. Add each value from `.env.example` as a repository secret
3. The workflow in `.github/workflows/health-monitor.yml` runs automatically every 15 minutes
4. You can also trigger it manually from the **Actions** tab → **Run workflow**

---

## Slack Webhook Setup

1. Go to https://api.slack.com/apps → Create New App → From Scratch
2. Enable **Incoming Webhooks**
3. Add a new webhook to your workspace, select a channel (e.g. `#sre-alerts`)
4. Copy the webhook URL into your `.env` as `SLACK_WEBHOOK_URL`
