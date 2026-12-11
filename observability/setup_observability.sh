#!/usr/bin/env bash
# Installs Prometheus, node_exporter and Grafana, and loads our config + dashboard.
# Run from the project root:   sudo ./observability/setup_observability.sh
#
# Ports afterwards (open them in your Windows browser):
#   Grafana      http://localhost:3000   (first login admin / admin, then change it)
#   Prometheus   http://localhost:9090
#   node_exporter http://localhost:9100/metrics
set -euo pipefail

[[ $EUID -eq 0 ]] || { echo "Please run with sudo: sudo $0" >&2; exit 1; }
[[ -n "${SUDO_USER:-}" && "$SUDO_USER" != root ]] || { echo "Run via sudo from your normal user" >&2; exit 1; }

HERE="$(cd "$(dirname "$0")" && pwd)"
step() { echo -e "\n==> $*"; }

step "1. Prometheus + node_exporter (from Ubuntu's own repository)"
apt-get update -q
apt-get install -y -q prometheus prometheus-node-exporter acl

step "2. Grafana (from Grafana's official repository)"
if ! command -v grafana-server > /dev/null; then
    apt-get install -y -q apt-transport-https wget gpg
    install -d -m 755 /etc/apt/keyrings
    # The GPG key lets apt verify that packages really come from Grafana
    wget -q -O - https://apt.grafana.com/gpg.key | gpg --dearmor --yes -o /etc/apt/keyrings/grafana.gpg
    echo "deb [signed-by=/etc/apt/keyrings/grafana.gpg] https://apt.grafana.com stable main" \
        > /etc/apt/sources.list.d/grafana.list
    apt-get update -q
    apt-get install -y -q grafana
else
    echo "already installed"
fi

step "3. Prometheus config + alert rules (validated BEFORE use)"
[[ -f /etc/prometheus/prometheus.yml.orig ]] || cp /etc/prometheus/prometheus.yml /etc/prometheus/prometheus.yml.orig
install -d -m 755 /etc/prometheus/rules
install -m 644 "$HERE/prometheus/rules/charging.rules.yml" /etc/prometheus/rules/charging.rules.yml
install -m 644 "$HERE/prometheus/prometheus.yml" /etc/prometheus/prometheus.yml
promtool check config /etc/prometheus/prometheus.yml

step "4. Let $SUDO_USER write metrics files for node_exporter (ACL)"
source "$HERE/../monitoring/monitor.conf"
install -d -m 755 "$TEXTFILE_DIR"
# An ACL adds ONE extra user's permissions without changing the owner or group
setfacl -m "u:$SUDO_USER:rwx" "$TEXTFILE_DIR"
getfacl --omit-header "$TEXTFILE_DIR"

step "5. Grafana data source + dashboard (provisioning)"
install -m 644 "$HERE/grafana/provisioning/datasources/prometheus.yaml" /etc/grafana/provisioning/datasources/prometheus.yaml
install -m 644 "$HERE/grafana/provisioning/dashboards/charging.yaml"   /etc/grafana/provisioning/dashboards/charging.yaml
install -d -o grafana -g grafana -m 755 /var/lib/grafana/dashboards
install -o grafana -g grafana -m 644 "$HERE/grafana/dashboards/charging-overview.json" /var/lib/grafana/dashboards/

step "6. Start everything and enable at boot"
systemctl enable --now prometheus-node-exporter grafana-server
systemctl restart prometheus grafana-server
sleep 5
for svc in prometheus prometheus-node-exporter grafana-server; do
    printf "  %-26s %s\n" "$svc" "$(systemctl is-active "$svc")"
done
echo
ss -ltnp | grep -E ':(3000|9090|9100|5000) ' || true

cat <<MSG

Done. Next:
  1. Add the metrics exporter to cron (see the instructions you were given)
  2. Open http://localhost:3000 in your Windows browser  (admin / admin)
  3. Dashboards -> Telecom Charging -> Operations Overview
MSG
