#!/usr/bin/env bash
# Installs the charging API as a proper Linux service.
# Run from the project root:   sudo ./deploy/install.sh
# Safe to run again after you change the code (it redeploys and restarts).
#
# Final layout:
#   /opt/charging/app            code        root:root          755 (service can't modify its own code)
#   /opt/charging/venv           python env  root:root
#   /etc/charging/charging.env   secrets     root:charging      640 (service can read, others can't)
#   /var/log/charging/           logs        charging:charging  750

set -euo pipefail

[[ $EUID -eq 0 ]] || { echo "Please run with sudo: sudo $0" >&2; exit 1; }

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_USER=charging
INSTALL_DIR=/opt/charging
CONF_DIR=/etc/charging
LOG_DIR=/var/log/charging

step() { echo -e "\n==> $*"; }

[[ -f "$PROJECT_DIR/.env" ]] || { echo "Missing $PROJECT_DIR/.env (copy .env.example and set DB_PASSWORD)" >&2; exit 1; }

step "1. System user '$APP_USER' (no login shell, no home)"
if id "$APP_USER" &>/dev/null; then
    echo "already exists"
else
    useradd --system --no-create-home --shell /usr/sbin/nologin "$APP_USER"
fi
id "$APP_USER"

step "2. Directories and ownership"
install -d -o root        -g root        -m 755 "$INSTALL_DIR"
install -d -o root        -g "$APP_USER" -m 750 "$CONF_DIR"
install -d -o "$APP_USER" -g "$APP_USER" -m 750 "$LOG_DIR"

step "3. Copy application code"
rm -rf "$INSTALL_DIR/app"
cp -r "$PROJECT_DIR/app" "$INSTALL_DIR/app"
rm -rf "$INSTALL_DIR/app/logs" "$INSTALL_DIR/app/__pycache__"
chown -R root:root "$INSTALL_DIR/app"
chmod -R u=rwX,go=rX "$INSTALL_DIR/app"

step "4. Python virtual environment"
[[ -d "$INSTALL_DIR/venv" ]] || python3 -m venv "$INSTALL_DIR/venv"
"$INSTALL_DIR/venv/bin/pip" install -q --upgrade pip
"$INSTALL_DIR/venv/bin/pip" install -q -r "$INSTALL_DIR/app/requirements.txt"

step "5. Config file (logs go to $LOG_DIR)"
sed -e "s|^LOG_DIR=.*|LOG_DIR=$LOG_DIR|" "$PROJECT_DIR/.env" > "$CONF_DIR/charging.env"
chown root:"$APP_USER" "$CONF_DIR/charging.env"
chmod 640 "$CONF_DIR/charging.env"

step "6. Log rotation"
install -o root -g root -m 644 "$PROJECT_DIR/deploy/logrotate-charging" /etc/logrotate.d/charging

step "7. Let your user read the logs (group membership)"
if [[ -n "${SUDO_USER:-}" && "$SUDO_USER" != root ]]; then
    usermod -aG "$APP_USER" "$SUDO_USER"
    echo "added $SUDO_USER to group $APP_USER (open a new terminal for it to apply)"
fi

step "8. systemd service"
if [[ "$(ps -p 1 -o comm=)" == "systemd" ]]; then
    install -o root -g root -m 644 "$PROJECT_DIR/deploy/charging-api.service" /etc/systemd/system/charging-api.service
    systemctl daemon-reload
    systemctl enable charging-api
    systemctl restart charging-api
    sleep 2
    systemctl --no-pager --lines=5 status charging-api || true
else
    echo "WARNING: systemd is not PID 1 (enable it in /etc/wsl.conf). Service NOT installed." >&2
    exit 1
fi

step "Done. Try:  curl -s localhost:\$(grep APP_PORT $CONF_DIR/charging.env | cut -d= -f2)/health"
