# 🩺 Automated Production Health Monitor

A production-grade SRE toolkit that automatically monitors application health, queries databases for anomalies, and fires Slack/email alerts when thresholds are breached — all orchestrated via a scheduled GitHub Actions pipeline.

> Built as part of my transition from **Senior Application Support Analyst → Site Reliability Engineer**
> Tech Stack: Python · PowerShell · SQL (PostgreSQL) · Grafana · GitHub Actions

---

## 📐 Architecture

```
┌─────────────────────────────────────────────────────────┐
│                   GitHub Actions (Cron)                 │
│              Runs every 15 minutes                      │
└───────────────────────┬─────────────────────────────────┘
                        │
          ┌─────────────▼──────────────┐
          │   Python Orchestrator      │
          │   health_monitor.py        │
          └──┬──────────┬─────────────┘
             │          │
   ┌──────────▼──┐  ┌───▼────────────────┐
   │ SQL Checks  │  │ HTTP Endpoint Checks│
   │ PostgreSQL  │  │ App health URLs     │
   └──────────┬──┘  └───┬────────────────┘
              │          │
          ┌───▼──────────▼──┐
          │  Alert Engine   │
          │  Slack Webhook  │
          │  Log to File    │
          └─────────────────┘
                        │
          ┌─────────────▼──────────────┐
          │  Grafana Dashboard         │
          │  (PostgreSQL data source)  │
          └────────────────────────────┘
```

---

## 📁 Project Structure

```
prod-health-monitor/
├── scripts/
│   ├── python/
│   │   ├── health_monitor.py        # Main orchestrator
│   │   ├── db_checks.py             # SQL diagnostic queries
│   │   ├── endpoint_checks.py       # HTTP health checks
│   │   ├── alert_engine.py          # Slack + log alerting
│   │   └── config.py                # Configuration loader
│   └── powershell/
│       ├── Invoke-HealthCheck.ps1   # PowerShell orchestrator (Windows)
│       ├── Get-DBMetrics.ps1        # DB health via PowerShell
│       └── Send-SlackAlert.ps1      # Slack REST API call
├── sql/
│   ├── check_transaction_errors.sql # Error rate query
│   ├── check_queue_depth.sql        # Queue backlog query
│   ├── check_replication_lag.sql    # Replication lag query
│   └── create_metrics_table.sql     # Setup: metrics history table
├── grafana/
│   └── dashboard.json               # Importable Grafana dashboard
├── docs/
│   ├── SETUP.md                     # Local setup guide
│   ├── RUNBOOK.md                   # On-call runbook
│   └── ARCHITECTURE.md              # Detailed architecture notes
├── .github/
│   └── workflows/
│       └── health-monitor.yml       # Scheduled GitHub Actions pipeline
├── .env.example                     # Environment variable template
├── requirements.txt                 # Python dependencies
└── README.md
```

---

## ⚙️ Features

- **SQL Diagnostics** — Queries PostgreSQL for transaction error rates, queue depths, and replication lag using CTEs and window functions
- **HTTP Health Checks** — Polls configurable application endpoints and checks response codes and latency
- **Slack Alerting** — Posts formatted alerts to a Slack channel via webhook when thresholds are breached
- **Structured Logging** — All results written to structured JSON logs for audit and analysis
- **Grafana Dashboard** — Pre-built importable dashboard visualising all metrics over time
- **PowerShell Runner** — Full Windows-compatible version using PowerShell 7+
- **GitHub Actions** — Fully automated scheduling with cron (every 15 minutes)
- **Pester Tests** — Unit tests for all PowerShell functions

---

## 🚀 Quick Start

### Prerequisites
- Python 3.10+
- PostgreSQL (or Docker: `docker run -p 5432:5432 -e POSTGRES_PASSWORD=test postgres`)
- PowerShell 7+ (optional, for Windows runner)
- Grafana (optional, for dashboards)

### 1. Clone the repo
```bash
git clone https://github.com/pmanojkumar2494/prod-health-monitor.git
cd prod-health-monitor
```

### 2. Install Python dependencies
```bash
pip install -r requirements.txt
```

### 3. Configure environment variables
```bash
cp .env.example .env
# Edit .env with your DB credentials, Slack webhook, and endpoints
```

### 4. Set up the database
```bash
psql -U postgres -f sql/create_metrics_table.sql
```

### 5. Run the monitor
```bash
python scripts/python/health_monitor.py
```

---

## 📊 Grafana Dashboard

1. Open Grafana → Import Dashboard
2. Upload `grafana/dashboard.json`
3. Select your PostgreSQL data source
4. Done — all panels auto-populate

---

## 🔔 Alert Example (Slack)

```
🚨 ALERT — Production Health Monitor
──────────────────────────────────────
Check     : Transaction Error Rate
Status    : ❌ CRITICAL
Value     : 8.4% errors in last 5 mins
Threshold : > 5%
Time      : 2026-03-13 14:32:01 UTC
Host      : prod-app-01
──────────────────────────────────────
Action    : Check logs · Create incident
```

---

## 📖 Documentation

| Document | Description |
|----------|-------------|
| [SETUP.md](docs/SETUP.md) | Full local and cloud setup guide |
| [RUNBOOK.md](docs/RUNBOOK.md) | On-call response runbook |
| [ARCHITECTURE.md](docs/ARCHITECTURE.md) | Detailed design decisions |

---

## 🗺️ Roadmap

- [x] Core Python health monitor
- [x] SQL diagnostic queries
- [x] Slack alerting
- [x] GitHub Actions pipeline
- [x] PowerShell runner
- [x] Grafana dashboard
- [ ] PagerDuty integration
- [ ] Prometheus metrics export endpoint
- [ ] Kubernetes deployment (CronJob)
- [ ] Email alerting via SendGrid
- [ ] Terraform: provision monitoring infra on AWS

---

## 👤 Author

**Manoj Kumar Purushothaman**
Senior Application Support Analyst | Transitioning to SRE
[LinkedIn](https://www.linkedin.com/in/manoj-kumar-p) · London, UK

---

## 📄 Licence

MIT — free to use, adapt, and learn from.
