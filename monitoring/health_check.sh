#!/usr/bin/env bash
# Server + service health check.
# Usage: ./monitoring/health_check.sh
# Exit:  0 OK, 1 WARN, 2 CRIT
#
# No "set -e" on purpose: one failing check must not stop the remaining checks.
set -uo pipefail
source "$(dirname "$0")/lib.sh"

echo "=== Health check: $(hostname) at $(date '+%F %T') ==="

# 1. CPU load: 1-minute load average compared to the number of CPUs
read -r load1 _ < /proc/loadavg
cpus=$(nproc)
load_pct=$(awk -v l="$load1" -v c="$cpus" 'BEGIN { printf "%d", l / c * 100 }')
result "$(level "$load_pct" "$LOAD_WARN_PCT" "$LOAD_CRIT_PCT")" "CPU load" \
       "load1=$load1 on $cpus CPUs (${load_pct}%)"

# 2. Memory: used = total - available (column 7 of `free`)
read -r mem_pct mem_used mem_total < <(free -m | awk '/^Mem:/ { printf "%d %d %d", ($2-$7)*100/$2, $2-$7, $2 }')
result "$(level "$mem_pct" "$MEM_WARN_PCT" "$MEM_CRIT_PCT")" "Memory" \
       "${mem_pct}% used (${mem_used}/${mem_total} MB)"

# 3. Disk usage per mount point
for mnt in $DISK_MOUNTS; do
    disk_pct=$(df -P "$mnt" | awk 'NR == 2 { gsub("%", "", $5); print $5 }')
    result "$(level "$disk_pct" "$DISK_WARN_PCT" "$DISK_CRIT_PCT")" "Disk $mnt" "${disk_pct}% used"
done

# 4. systemd services
for svc in $SERVICE $DB_SERVICE; do
    state=$(systemctl is-active "$svc" 2>/dev/null)
    if [[ "$state" == "active" ]]; then
        result 0 "Service $svc" "active"
    else
        result 2 "Service $svc" "${state:-unknown}  -> try: systemctl status $svc"
    fi
done

# 5. Is anything listening on the API port?
port=${API_URL##*:}; port=${port%%/*}
if ss -ltn "sport = :$port" | grep -q LISTEN; then
    result 0 "Port $port" "listening"
else
    result 2 "Port $port" "nothing listening"
fi

# 6. API health endpoint: status code + response time
read -r http_code secs < <(curl -s -o /dev/null -w '%{http_code} %{time_total}' --max-time 5 "$API_URL/health")
latency_ms=$(awk -v s="${secs:-0}" 'BEGIN { printf "%d", s * 1000 }')
case "$http_code" in
    200) result "$(level "$latency_ms" "$API_LATENCY_WARN_MS" "$API_LATENCY_CRIT_MS")" "API /health" \
                "HTTP 200 in ${latency_ms} ms" ;;
    503) result 2 "API /health" "HTTP 503: app is up but the DATABASE is down" ;;
    000) result 2 "API /health" "no connection: API process down or port blocked" ;;
    *)   result 2 "API /health" "unexpected HTTP $http_code" ;;
esac

# 7. ERROR lines in the application log in the last N minutes
if [[ -r "$APP_LOG" ]]; then
    since=$(date -d "-$LOG_WINDOW_MIN min" '+%F %T')
    # log lines start with "YYYY-MM-DD HH:MM:SS,mmm LEVEL", so a text comparison works
    errors=$(awk -v t="$since" '($1 " " $2) >= t && $3 == "ERROR"' "$APP_LOG" | wc -l)
    result "$(level "$errors" "$LOG_ERR_WARN" "$LOG_ERR_CRIT")" "App log errors" \
           "$errors ERROR lines in last ${LOG_WINDOW_MIN} min"
else
    errors="?"
    result 1 "App log errors" "cannot read $APP_LOG (missing, or you are not in group 'charging')"
fi

finish health_check "load=${load_pct}% mem=${mem_pct}% api=${http_code}/${latency_ms}ms log_errors=${errors}"
