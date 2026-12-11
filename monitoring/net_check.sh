#!/usr/bin/env bash
# Network connectivity check, from the bottom up:
#   gateway -> internet (ping) -> DNS -> TCP ports -> HTTPS
# The first layer that fails usually tells you where the problem is.
#
# Usage: ./monitoring/net_check.sh
# Exit:  0 OK, 1 WARN, 2 CRIT
set -uo pipefail
source "$(dirname "$0")/lib.sh"

echo "=== Network check at $(date '+%F %T') ==="

# 1. Default gateway (the router your traffic leaves through)
gw=$(ip route | awk '/^default/ { print $3; exit }')
if [[ -n "$gw" ]]; then
    result 0 "Default gateway" "$gw"
else
    result 2 "Default gateway" "no default route -> no way out of this machine"
fi

# 2. Ping: packet loss and average round-trip time
if ! command -v ping > /dev/null; then
    result 1 "Ping" "ping not installed -> sudo apt install iputils-ping"
    PING_TARGETS=""; gw_ping=""
else
    gw_ping=${gw:-}
fi
for target in $gw_ping $PING_TARGETS; do
    out=$(ping -c 3 -W 2 "$target" 2>&1)
    loss=$(grep -o '[0-9]*% packet loss' <<< "$out" | cut -d% -f1)
    avg=$(awk -F/ '/rtt|round-trip/ { print $5 }' <<< "$out")
    if [[ -z "$loss" ]]; then
        result 2 "Ping $target" "ping failed: $(head -1 <<< "$out")"
    elif (( loss == 100 )); then
        result 2 "Ping $target" "100% packet loss"
    elif (( loss > 0 )); then
        result 1 "Ping $target" "${loss}% packet loss, avg ${avg} ms"
    else
        result 0 "Ping $target" "0% loss, avg ${avg} ms"
    fi
done

# 3. DNS: can we turn names into IP addresses?
for name in $DNS_NAMES; do
    ip=$(getent hosts "$name" | awk '{ print $1; exit }')
    if [[ -n "$ip" ]]; then
        result 0 "DNS $name" "$ip"
    else
        result 2 "DNS $name" "does not resolve -> check /etc/resolv.conf"
    fi
done

# 4. TCP ports: can we open a connection? (uses bash's built-in /dev/tcp, no extra tools)
for hp in $TCP_CHECKS; do
    host=${hp%:*}; port=${hp##*:}
    start=$(date +%s%N)
    if timeout 3 bash -c "exec 3<>/dev/tcp/$host/$port" 2>/dev/null; then
        ms=$(( ($(date +%s%N) - start) / 1000000 ))
        result 0 "TCP $hp" "open (${ms} ms)"
    else
        result 2 "TCP $hp" "closed/refused or filtered (firewall?)"
    fi
done

# 5. HTTPS: full request incl. TLS handshake, with a timing breakdown
read -r code dns tcp tls total < <(curl -s -o /dev/null --max-time 10 \
    -w '%{http_code} %{time_namelookup} %{time_connect} %{time_appconnect} %{time_total}' "$HTTPS_URL")
to_ms() { awk -v s="${1:-0}" 'BEGIN { printf "%d", s * 1000 }'; }
if [[ "$code" =~ ^[23] ]]; then
    result 0 "HTTPS" "HTTP $code  dns=$(to_ms "$dns")ms tcp=$(to_ms "$tcp")ms tls=$(to_ms "$tls")ms total=$(to_ms "$total")ms"
else
    result 2 "HTTPS" "HTTP ${code:-000} from $HTTPS_URL (000 = no connection / TLS error)"
fi

finish net_check "gateway=${gw:-none} https=${code:-000}"
