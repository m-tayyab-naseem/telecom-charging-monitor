# Telecom Charging Monitor

**A Linux operations toolkit for monitoring and troubleshooting a simulated telecom charging system:** Bash health checks, transaction log analysis, SQL investigations, Prometheus metrics and alerts, and a Grafana dashboard, all running as hardened Linux services.

![Linux](https://img.shields.io/badge/Linux-Ubuntu-E95420?logo=ubuntu&logoColor=white)
![Bash](https://img.shields.io/badge/Bash-scripting-4EAA25?logo=gnubash&logoColor=white)
![MySQL](https://img.shields.io/badge/MySQL-8-4479A1?logo=mysql&logoColor=white)
![Python](https://img.shields.io/badge/Python-Flask-3776AB?logo=python&logoColor=white)
![Prometheus](https://img.shields.io/badge/Prometheus-alerting-E6522C?logo=prometheus&logoColor=white)
![Grafana](https://img.shields.io/badge/Grafana-dashboards-F46800?logo=grafana&logoColor=white)

![Grafana operations dashboard](docs/screenshots/grafana-dashboard.png)

---

## The business problem

A mobile operator charges every call, SMS and data session **in real time** before allowing the service. When charging breaks, the business feels it immediately:

| What goes wrong | Business impact |
|---|---|
| Charges **FAILED** or stuck **PENDING** | **Revenue leakage**: service used but not billed |
| Charges wrongly **REJECTED** | Customers blocked despite having credit, leading to complaints |
| API or database **down** | Every transaction fails, which can mean thousands per minute |

This project builds the toolkit an **operations / NOC team** uses to **detect failures early, find the root cause, validate the data and report the impact**.

## Architecture

```mermaid
flowchart LR
    T["traffic_gen.sh<br/>simulated subscribers"] -->|"HTTP POST /charge, /recharge"| API
    subgraph Linux server
        API["Charging API<br/>Flask + gunicorn<br/>systemd service"] --> DB[("MySQL<br/>subscribers, transactions")]
        API --> LOG["app.log<br/>(logrotate)"]
        CRON[cron] --> MON["Bash monitoring<br/>health, txn, network"]
        MON --> LOG
        MON -->|read-only user| DB
        MON --> ALERTS["alerts.log"]
        EXP["export_metrics.sh"] -->|".prom file"| NE["node_exporter"]
        CRON --> EXP
        PROM["Prometheus<br/>11 alert rules"] -->|"scrape /metrics"| API
        PROM -->|scrape| NE
        GRAF["Grafana dashboard"] --> PROM
    end
```

## What it covers

| Ops responsibility | How this project does it |
|---|---|
| Monitor system health and scheduled jobs | `health_check.sh` (CPU, memory, disk, services, ports, API, log errors) run by **cron**; alerts if cron stops running |
| Investigate failed / pending / rejected transactions | `txn_report.sh` breaks transactions down by status and reason, flags stuck PENDING, and **reconciles logs against the database** by `txn_id` |
| Analyse application and system logs | Structured `key=value` logs parsed with `grep`, `awk`, `sort`, `uniq`, `join`; `journalctl` for the service |
| SQL to retrieve and validate data | 9 saved investigation queries (`tools/sql.sh`): JOINs, HAVING, window functions, data validation, EXPLAIN |
| Troubleshoot API and connectivity issues | `net_check.sh` tests bottom-up: gateway → ping → DNS → TCP → HTTPS with a DNS/TCP/TLS timing breakdown |
| Monitor traffic and performance | Prometheus metrics (throughput, failure rate, p95 latency) and a Grafana dashboard |
| Report irregularities | 11 Prometheus alert rules, each with a first-response command; Nagios-style exit codes (0/1/2) |

## Tech stack

**Linux (Ubuntu / WSL2)** · **Bash** · **systemd** · **cron** · **logrotate** · **MySQL 8** · **Python (Flask, gunicorn)** · **Prometheus** · **node_exporter** · **Grafana** · **curl**, **ss**, **ip**, **getent**

---

## Project structure

```
app/                  Charging API (Flask): /charge /recharge /balance /health /metrics
sql/schema.sql        Database schema + 50 test subscribers
sql/queries/          9 investigation queries (status, failures, stuck, traffic, validation...)
deploy/               install.sh, systemd unit, logrotate config
monitoring/           health_check.sh, txn_report.sh, net_check.sh, export_metrics.sh, cron schedule
observability/        Prometheus config + alert rules, Grafana provisioning + dashboard
tools/                traffic_gen.sh (load simulator), sql.sh (query runner)
```

## Quick start (Ubuntu or WSL2 with systemd enabled)

```bash
# 1. Prerequisites
sudo apt update && sudo apt install -y mysql-server python3-venv curl cron iputils-ping
git clone https://github.com/m-tayyab-naseem/telecom-charging-monitor.git
cd telecom-charging-monitor

# 2. Database
sudo mysql < sql/schema.sql
sudo mysql -e "CREATE USER 'charging_app'@'localhost' IDENTIFIED BY '<choose-a-password>';
               GRANT SELECT, INSERT, UPDATE ON charging.* TO 'charging_app'@'localhost';"
cp .env.example .env && nano .env        # set DB_PASSWORD
chmod 600 .env

# 3. Deploy the API as a systemd service
sudo ./deploy/install.sh

# 4. Monitoring (read-only DB user, report dir, cron)
sudo ./monitoring/setup_monitoring.sh
(crontab -l 2>/dev/null; cat monitoring/crontab.example) | crontab -

# 5. Prometheus + Grafana
sudo ./observability/setup_observability.sh
# Grafana: http://localhost:3000   Prometheus: http://localhost:9090
```

## Usage

```bash
./tools/traffic_gen.sh 5 60              # 5 requests/sec for 60 s
./monitoring/health_check.sh             # server + service health
./monitoring/txn_report.sh 15            # last 15 min of transactions, reconciled
./monitoring/net_check.sh                # network, bottom-up
./tools/sql.sh                           # list investigation queries
./tools/sql.sh 05 msisdn=923000000007    # customer complaint lookup
cat /var/log/charging-monitor/alerts.log # everything that was not OK
```

### Example: transaction report

```
=== Transaction report: last 15 min ===

--- From log: 20 charge requests ---
  SUCCESS          11
  REJECTED          8
  FAILED            1

--- Top reasons (non-success) ---
      3 UNKNOWN_SUBSCRIBER
      3 INSUFFICIENT_BALANCE
      2 SUBSCRIBER_SUSPENDED
      1 UPSTREAM_TIMEOUT

OK    System failure rate      5% (FAILED+ERROR / all)  | business success 55%
WARN  Stuck PENDING            3 older than 10 min
WARN  Reconciliation           1 status mismatches, 0 in DB but not in log
      txn_id  log_status  db_status
      66      SUCCESS     FAILED
Overall: WARN
```

### Example: network check

```
OK    Default gateway          172.30.224.1
OK    Ping 8.8.8.8             0% loss, avg 153.642 ms
OK    DNS google.com           2a00:1450:4018:80c::200e
OK    TCP 127.0.0.1:5000       open (4 ms)
OK    TCP 127.0.0.1:3306       open (2 ms)
OK    HTTPS                    HTTP 200  dns=8ms tcp=141ms tls=397ms total=1097ms
```

## Transaction statuses

| Status | Meaning | Whose problem? |
|---|---|---|
| `SUCCESS` | Charged | none |
| `REJECTED` | Unknown number, suspended account or insufficient balance | Business rule: correct behaviour |
| `FAILED` | Upstream timeout or database error | **System**: counts toward the failure rate |
| `PENDING` | Waiting on an upstream system | **System** if older than 10 min: escalate |

The **system failure rate** deliberately excludes REJECTED, so customers running out of credit don't trigger false alarms.

## Alerts

| Alert | Condition | First response |
|---|---|---|
| ChargingApiDown | Prometheus cannot scrape the API for 1 min | `systemctl status charging-api` |
| ChargingDatabaseDown | API cannot connect to MySQL for 1 min | `systemctl status mysql` |
| HighSystemFailureRate | > 10% FAILED/ERROR for 5 min | `./tools/sql.sh 02 minutes=15` |
| SlowChargingApi | p95 latency > 0.5 s for 5 min | check DB, `./tools/sql.sh 09` |
| NoChargingTraffic | zero charges for 10 min | check upstream / traffic source |
| StuckPendingTransactions | PENDING > 10 min old | `./tools/sql.sh 03`, escalate |
| DataValidationIssues | rows fail integrity checks | `./tools/sql.sh 07` |
| MonitoringCheckCritical | a cron check reports CRIT | `cat /var/log/charging-monitor/*_latest.txt` |
| MonitoringScriptsNotRunning | a check has not run for 30 min | `systemctl status cron` |
| DiskSpaceLow / HighMemoryUsage | > 85% disk / > 90% memory | `df -h`, `du -sh`, `free -h` |

## Security and reliability decisions

- **Least privilege:** the API runs as a `nologin` system user. Its code is owned by root, so the service cannot modify itself; it can only write its own log directory.
- **Secrets:** the DB password lives in `/etc/charging/charging.env` (mode `640`, `root:charging`), never in Git.
- **Read-only monitoring:** checks use a separate `monitor_ro` MySQL user with `SELECT` only. Its credentials are in a `600` option file, so they never appear in `ps`.
- **Self-healing:** systemd `Restart=always`, plus hardening (`NoNewPrivileges`, `ProtectSystem`).
- **No full disks:** logrotate with daily rotation, compression and 7-day retention; the app reopens rotated logs (`WatchedFileHandler`).
- **Safe config changes:** `promtool check config` runs before Prometheus is restarted.
- **Low-cardinality metrics:** no phone numbers or transaction IDs as Prometheus labels.

## Real issues found while building this

| Issue | Root cause | Fix |
|---|---|---|
| API stayed down after `pkill` | `Restart=on-failure` ignores a clean SIGTERM exit (code 0) | Changed to `Restart=always`; tested SIGTERM, SIGKILL and a manual stop |
| Monitoring could not read the app log | Group membership is only loaded at login | New login session; documented the check (`id`, `namei -l`) |
| PENDING rows saved without a reason | Status update skipped for PENDING | Fixed in code; **validation query 07 detected the old bad rows** |
| Cron paths would not resolve | cron does not expand `$VAR` in `NAME=value` lines | Used `$HOME` inside the commands instead |

## Roadmap

- [ ] Incident drills with written post-mortems (DB outage, full disk, permission errors, blocked port)
- [ ] Alertmanager to route alerts to email or Slack
- [ ] CDR batch-file ingestion job

## Screenshots

| Healthy | During a database outage |
|---|---|
| ![healthy](docs/screenshots/grafana-dashboard.png) | ![outage](docs/screenshots/grafana-db-outage.png) |

![Prometheus alerts](docs/screenshots/prometheus-alerts.png)
