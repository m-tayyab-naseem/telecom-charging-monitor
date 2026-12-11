#!/usr/bin/env bash
# Publishes database facts and monitoring-script results as Prometheus metrics.
#
# How: node_exporter's "textfile collector" reads every *.prom file in
# TEXTFILE_DIR and serves it with its own metrics. Cron runs this every minute.
#
# Why not in the app? The app only knows about requests it handles. "How many
# transactions are STUCK" or "did cron run my checks" can only be answered from
# outside, by looking at the database and the report logs.
#
# Usage: ./monitoring/export_metrics.sh     (prints where it wrote)
set -uo pipefail
source "$(dirname "$0")/lib.sh"

QUERY_DIR="$(cd "$LIB_DIR/.." && pwd)/sql/queries"
OUT="$TEXTFILE_DIR/charging.prom"

sql() { mysql --defaults-extra-file="$DB_DEFAULTS" --batch --skip-column-names -D "$DB_NAME" -e "$1"; }

# metric <name> <type> <help>  -> prints the HELP and TYPE header lines
metric() { printf '# HELP %s %s\n# TYPE %s %s\n' "$1" "$3" "$1" "$2"; }

# Write to a temp file first, then rename: rename is ATOMIC, so node_exporter
# never reads a half-written file.
TMP=$(mktemp "$TEXTFILE_DIR/.charging.prom.XXXXXX") || { echo "cannot write to $TEXTFILE_DIR" >&2; exit 2; }
trap 'rm -f "$TMP"' EXIT

{
    # ---- 1. Database facts ------------------------------------------------
    if sql "SELECT 1" > /dev/null 2>&1; then
        metric charging_exporter_db_ok gauge "1 if this exporter could query the database"
        echo "charging_exporter_db_ok 1"

        stuck=$(sql "SELECT COUNT(*) FROM transactions WHERE status = 'PENDING'
                     AND created_at < NOW() - INTERVAL $PENDING_STUCK_MIN MINUTE")
        metric charging_pending_stuck gauge "Transactions PENDING for more than $PENDING_STUCK_MIN minutes"
        echo "charging_pending_stuck $stuck"

        metric charging_revenue_at_risk_1h gauge "Amount of FAILED or PENDING charges in the last hour"
        sql "SELECT service_type, IFNULL(SUM(amount), 0) FROM transactions
             WHERE status IN ('FAILED', 'PENDING') AND created_at >= NOW() - INTERVAL 1 HOUR
             GROUP BY service_type" |
            while read -r svc amount; do echo "charging_revenue_at_risk_1h{service=\"$svc\"} $amount"; done

        # Re-use the Step 4 validation query: every row it returns is one problem
        issues=$(mysql --defaults-extra-file="$DB_DEFAULTS" --batch --skip-column-names "$DB_NAME" \
                 < "$QUERY_DIR/07_data_validation.sql" | wc -l)
        metric charging_data_validation_issues gauge "Rows failing the data validation checks (query 07)"
        echo "charging_data_validation_issues $issues"
    else
        metric charging_exporter_db_ok gauge "1 if this exporter could query the database"
        echo "charging_exporter_db_ok 0"
    fi

    # ---- 2. Results of the Step 3 monitoring scripts ----------------------
    metric charging_monitor_status gauge "Last result of each monitoring script: 0 OK, 1 WARN, 2 CRIT"
    for script in health_check txn_report net_check; do
        line=$(tail -n 1 "$REPORT_DIR/$script.log" 2>/dev/null)
        case "$line" in
            *status=OK*)   echo "charging_monitor_status{script=\"$script\"} 0" ;;
            *status=WARN*) echo "charging_monitor_status{script=\"$script\"} 1" ;;
            *status=CRIT*) echo "charging_monitor_status{script=\"$script\"} 2" ;;
        esac
    done

    metric charging_monitor_last_run_timestamp_seconds gauge "When each monitoring script last ran (Unix time)"
    for script in health_check txn_report net_check; do
        if [[ -f "$REPORT_DIR/$script.log" ]]; then
            echo "charging_monitor_last_run_timestamp_seconds{script=\"$script\"} $(stat -c %Y "$REPORT_DIR/$script.log")"
        fi
    done
} > "$TMP"

chmod 644 "$TMP"
mv "$TMP" "$OUT"
trap - EXIT
echo "wrote $(grep -vc '^#' "$OUT") metrics to $OUT"
