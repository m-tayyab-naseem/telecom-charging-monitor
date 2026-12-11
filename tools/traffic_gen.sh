#!/usr/bin/env bash
# Simulates subscribers using the network: sends charge + recharge requests.
#
# Usage:  ./tools/traffic_gen.sh [requests_per_second] [duration_seconds] [api_url]
# Example: ./tools/traffic_gen.sh 5 120            # 5 req/s for 2 minutes
# Press Ctrl+C any time - a summary of HTTP codes is still printed.

set -euo pipefail

RPS="${1:-2}"
DURATION="${2:-60}"
API="${3:-http://127.0.0.1:5000}"

if ! [[ "$RPS" =~ ^[0-9]+$ && "$DURATION" =~ ^[0-9]+$ ]] || (( RPS < 1 )); then
    echo "Usage: $0 [requests_per_second>=1] [duration_seconds] [api_url]" >&2
    exit 1
fi

SERVICES=(VOICE SMS DATA)
declare -A CODES=()   # http_code -> count
SENT=0

summary() {
    echo
    echo "=== Traffic summary: $SENT requests to $API ==="
    for code in "${!CODES[@]}"; do
        printf "  HTTP %s : %d\n" "$code" "${CODES[$code]}"
    done | sort
    echo "  (000 = could not connect: is the API running?)"
}
trap 'summary; exit 0' INT TERM

post() {   # post <path> <json>  -> prints the HTTP status code
    curl -s -o /dev/null -w '%{http_code}' --max-time 5 \
         -X POST "$API$1" -H 'Content-Type: application/json' -d "$2" || true
}

echo "Sending ~$RPS req/s for ${DURATION}s to $API  (Ctrl+C to stop)"
END=$(( SECONDS + DURATION ))

while (( SECONDS < END )); do
    for (( i = 0; i < RPS; i++ )); do
        n=$(( RANDOM % 55 + 1 ))             # 51-55 do not exist -> UNKNOWN_SUBSCRIBER
        msisdn=$(printf "92300%07d" "$n")

        if (( RANDOM % 10 == 0 )); then      # ~10% of traffic is a top-up
            amount=$(( (RANDOM % 5 + 1) * 50 ))
            code=$(post /recharge "{\"msisdn\":\"$msisdn\",\"amount\":$amount}")
        else
            svc=${SERVICES[RANDOM % 3]}
            case $svc in
                VOICE) units=$(( RANDOM % 10 + 1 )) ;;   # minutes
                SMS)   units=$(( RANDOM % 3 + 1 ))  ;;   # messages
                DATA)  units=$(( RANDOM % 50 + 1 )) ;;   # MB
            esac
            code=$(post /charge "{\"msisdn\":\"$msisdn\",\"service_type\":\"$svc\",\"units\":$units}")
        fi

        [[ -z "$code" ]] && code=000
        CODES[$code]=$(( ${CODES[$code]:-0} + 1 ))
        SENT=$(( SENT + 1 ))
    done
    sleep 1
done

summary
