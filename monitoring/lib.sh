# shellcheck shell=bash
# Shared helpers for the monitoring scripts. It is "sourced", not run.
#
# Exit codes follow the Nagios convention so these scripts could plug into
# Nagios later:  0 = OK, 1 = WARNING, 2 = CRITICAL

LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=monitor.conf
source "${MONITOR_CONF:-$LIB_DIR/monitor.conf}"

WORST=0
STATUS_NAMES=(OK WARN CRIT)

# Colours only when a human is watching (not in cron)
if [[ -t 1 ]]; then
    GREEN=$'\e[32m' YELLOW=$'\e[33m' RED=$'\e[31m' RESET=$'\e[0m'
else
    GREEN="" YELLOW="" RED="" RESET=""
fi

# result <0|1|2> <check name> <message>   -> prints one line, remembers the worst
result() {
    local code=$1 name=$2 msg=$3 color
    case $code in
        0) color=$GREEN ;;
        1) color=$YELLOW ;;
        *) color=$RED; code=2 ;;
    esac
    printf "%s%-4s%s  %-24s %s\n" "$color" "${STATUS_NAMES[code]}" "$RESET" "$name" "$msg"
    if (( code > WORST )); then WORST=$code; fi
}

# level <value> <warn> <crit>   -> prints 0, 1 or 2 (whole numbers only)
level() {
    if   (( $1 >= $3 )); then echo 2
    elif (( $1 >= $2 )); then echo 1
    else echo 0
    fi
}

# finish <script name> <one-line summary>
#   appends a summary line to REPORT_DIR/<name>.log, adds to alerts.log if not OK,
#   then exits with the worst status code.
finish() {
    local name=$1 summary=$2 ts status
    ts=$(date '+%F %T')
    status=${STATUS_NAMES[WORST]}
    if [[ -d "$REPORT_DIR" && -w "$REPORT_DIR" ]]; then
        echo "$ts status=$status $summary" >> "$REPORT_DIR/$name.log"
        if (( WORST > 0 )); then
            echo "$ts ALERT script=$name status=$status $summary" >> "$REPORT_DIR/alerts.log"
        fi
    else
        echo "(note: $REPORT_DIR not writable - run setup_monitoring.sh; summary not saved)" >&2
    fi
    echo "Overall: $status"
    exit "$WORST"
}

# pct <part> <total>  -> whole-number percentage (0 if total is 0)
pct() { awk -v p="$1" -v t="$2" 'BEGIN { printf "%d", (t > 0 ? p * 100 / t : 0) }'; }
