#!/usr/bin/env bash
# One-time setup for the monitoring scripts.
# Run from the project root:   sudo ./monitoring/setup_monitoring.sh
#
# Creates:
#   /var/log/charging-monitor/     report + alert logs, owned by you
#   MySQL user monitor_ro          SELECT-only (monitoring must never change data)
#   /etc/charging/monitor.cnf      its login, random password, readable only by you (600)
#   /etc/logrotate.d/charging-monitor
set -euo pipefail

[[ $EUID -eq 0 ]] || { echo "Please run with sudo: sudo $0" >&2; exit 1; }
[[ -n "${SUDO_USER:-}" && "$SUDO_USER" != root ]] || { echo "Run via sudo from your normal user" >&2; exit 1; }

source "$(dirname "$0")/monitor.conf"
OWNER=$SUDO_USER

echo "==> 1. Report directory $REPORT_DIR (owner: $OWNER)"
install -d -o "$OWNER" -g "$OWNER" -m 755 "$REPORT_DIR"

echo "==> 2. Read-only database user 'monitor_ro'"
PW=$(openssl rand -base64 18 | tr -d '/+=')
mysql <<SQL
CREATE USER IF NOT EXISTS 'monitor_ro'@'localhost' IDENTIFIED BY '$PW';
ALTER USER 'monitor_ro'@'localhost' IDENTIFIED BY '$PW';
GRANT SELECT ON $DB_NAME.* TO 'monitor_ro'@'localhost';
SQL

echo "==> 3. Login file $DB_DEFAULTS (mode 600)"
umask 077
cat > "$DB_DEFAULTS" <<CNF
[client]
user=monitor_ro
password=$PW
host=localhost
CNF
chown "$OWNER:$OWNER" "$DB_DEFAULTS"
chmod 600 "$DB_DEFAULTS"

echo "==> 4. Log rotation for monitoring logs"
cat > /etc/logrotate.d/charging-monitor <<ROT
$REPORT_DIR/*.log {
    weekly
    rotate 4
    compress
    missingok
    notifempty
    su $OWNER $OWNER
}
ROT
chmod 644 /etc/logrotate.d/charging-monitor

echo "==> 5. Make sure cron is running"
if [[ "$(ps -p 1 -o comm=)" == systemd ]]; then
    systemctl enable --now cron
    systemctl is-active cron
fi

echo
echo "Done. Test with:  ./monitoring/health_check.sh"
