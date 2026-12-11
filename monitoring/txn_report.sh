#!/usr/bin/env bash
# Transaction report for the last N minutes, from the app log AND the database,
# then a reconciliation: does every transaction have the same status in both?
#
# Usage: ./monitoring/txn_report.sh [minutes]      (default 15)
# Exit:  0 OK, 1 WARN, 2 CRIT
set -uo pipefail
source "$(dirname "$0")/lib.sh"

WIN="${1:-15}"
[[ "$WIN" =~ ^[0-9]+$ ]] || { echo "Usage: $0 [minutes]" >&2; exit 3; }

since=$(date -d "-$WIN min" '+%F %T')
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# Run a query using the read-only login (password never appears in `ps`)
sql() {
    mysql --defaults-extra-file="$DB_DEFAULTS" --batch --skip-column-names -D "$DB_NAME" -e "$1"
}

echo "=== Transaction report: last $WIN min (since $since) ==="

# ------------------------------------------------------------------ 1. LOGS
if [[ ! -r "$APP_LOG" ]]; then
    result 2 "App log" "cannot read $APP_LOG (missing, or you are not in group 'charging' -> run: id)"
    finish txn_report "log unreadable"
fi
awk -v t="$since" '($1 " " $2) >= t && /event=(charge|reconcile) /' "$APP_LOG" > "$TMP/window.log"

count() { grep -c "status=$1 " "$TMP/window.log"; }
total=$(grep -c 'event=charge ' "$TMP/window.log")
ok=$(count SUCCESS); rejected=$(count REJECTED); failed=$(count FAILED)
pending=$(count PENDING); errors=$(count ERROR); bad=$(count BAD_REQUEST)

echo
echo "--- From log: $total charge requests ---"
printf "  %-12s %6s\n" SUCCESS "$ok" REJECTED "$rejected" FAILED "$failed" \
                      PENDING "$pending" ERROR "$errors" BAD_REQUEST "$bad"

echo
echo "--- Top reasons (non-success) ---"
grep -o 'reason=[A-Z_]\+' "$TMP/window.log" | cut -d= -f2 | sort | uniq -c | sort -rn | head -5

echo
echo "--- Numbers with most problems ---"
grep -v 'status=SUCCESS' "$TMP/window.log" | grep -o 'msisdn=[0-9]\+' | cut -d= -f2 \
    | sort | uniq -c | sort -rn | head -5

echo
if (( total == 0 )); then
    # In a real network, zero traffic is itself an alarm
    result 1 "Traffic" "no charge requests in $WIN min - is traffic reaching us?"
    fail_rate=0; success_rate=0
else
    fail_rate=$(pct $(( failed + errors )) "$total")
    success_rate=$(pct "$ok" "$total")
    result "$(level "$fail_rate" "$FAIL_RATE_WARN_PCT" "$FAIL_RATE_CRIT_PCT")" "System failure rate" \
           "${fail_rate}% (FAILED+ERROR / all)  | business success ${success_rate}%"
fi

# -------------------------------------------------------------- 2. DATABASE
if ! sql "SELECT 1" > /dev/null 2>"$TMP/sql.err"; then
    result 2 "Database" "cannot query: $(head -1 "$TMP/sql.err")"
    finish txn_report "total=$total fail_rate=${fail_rate}% db=DOWN"
fi

echo
echo "--- From database: last $WIN min ---"
sql "SELECT status, COUNT(*) FROM transactions
     WHERE created_at >= NOW() - INTERVAL $WIN MINUTE
     GROUP BY status ORDER BY 2 DESC" | awk '{ printf "  %-12s %6s\n", $1, $2 }'

read -r stuck oldest_date oldest_time < <(sql "SELECT COUNT(*), IFNULL(MIN(created_at), '- -')
     FROM transactions
     WHERE status = 'PENDING' AND created_at < NOW() - INTERVAL $PENDING_STUCK_MIN MINUTE")
echo
result "$(level "$stuck" "$PENDING_STUCK_WARN" "$PENDING_STUCK_CRIT")" "Stuck PENDING" \
       "$stuck older than ${PENDING_STUCK_MIN} min (oldest: ${oldest_date} ${oldest_time%.*})"

# --------------------------------------------------------- 3. RECONCILIATION
# Last known status of each txn_id according to the log
awk '{
        id = ""; st = ""
        for (i = 4; i <= NF; i++) {
            split($i, kv, "=")
            if (kv[1] == "txn_id") id = kv[2]
            if (kv[1] == "status") st = kv[2]
        }
        if (id ~ /^[0-9]+$/) last[id] = st
     }
     END { for (id in last) print id, last[id] }' "$TMP/window.log" | sort -k1,1 > "$TMP/log_status"

if [[ -s "$TMP/log_status" ]]; then
    min_id=$(sort -n "$TMP/log_status" | head -1 | cut -d' ' -f1)
    max_id=$(sort -n "$TMP/log_status" | tail -1 | cut -d' ' -f1)
    sql "SELECT txn_id, status FROM transactions WHERE txn_id BETWEEN $min_id AND $max_id" \
        | sort -k1,1 > "$TMP/db_status"

    join "$TMP/log_status" "$TMP/db_status" | awk '$2 != $3' > "$TMP/mismatch"   # id log db
    join -v2 "$TMP/log_status" "$TMP/db_status" > "$TMP/not_logged"              # in DB only

    mism=$(wc -l < "$TMP/mismatch"); notlog=$(wc -l < "$TMP/not_logged")
    if (( mism + notlog == 0 )); then
        result 0 "Reconciliation" "log and DB agree on $(wc -l < "$TMP/log_status") transactions"
    else
        result 1 "Reconciliation" "$mism status mismatches, $notlog in DB but not in log"
        if (( mism > 0 )); then
            echo "      txn_id  log_status  db_status"
            sort -n "$TMP/mismatch" | head -10 | awk '{ printf "      %-7s %-11s %s\n", $1, $2, $3 }'
        fi
    fi
else
    mism=0
    result 0 "Reconciliation" "nothing to reconcile in this window"
fi

finish txn_report "window=${WIN}m total=$total fail_rate=${fail_rate}% success=${success_rate}% stuck_pending=$stuck mismatches=$mism"
