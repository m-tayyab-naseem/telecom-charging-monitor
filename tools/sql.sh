#!/usr/bin/env bash
# Runs a saved investigation query from sql/queries/ using the READ-ONLY login.
#
# Usage:
#   ./tools/sql.sh                                 list all queries
#   ./tools/sql.sh 03                              run sql/queries/03_*.sql
#   ./tools/sql.sh 05 msisdn=923000000007          pass parameters (become @msisdn in SQL)
#   ./tools/sql.sh 02 minutes=30 min_count=5
set -euo pipefail

QUERY_DIR="$(cd "$(dirname "$0")/.." && pwd)/sql/queries"
DB_LOGIN=/etc/charging/monitor.cnf
DB_NAME=charging

if (( $# == 0 )); then
    echo "Available queries:"
    for f in "$QUERY_DIR"/*.sql; do
        printf "  %-26s %s\n" "$(basename "$f" .sql)" "$(sed -n 's/^-- Purpose: *//p' "$f" | head -1)"
    done
    echo
    echo "Run: $0 <number> [name=value ...]"
    exit 0
fi

matches=("$QUERY_DIR/$1"_*.sql)
if [[ ! -f "${matches[0]}" ]]; then
    echo "No query starting with '$1' in $QUERY_DIR" >&2
    exit 1
fi
file=${matches[0]}
shift

# Turn  name=value  arguments into  SET @name = 'value';
params=""
for arg in "$@"; do
    name=${arg%%=*}
    value=${arg#*=}
    if [[ ! "$name" =~ ^[a-z_]+$ || "$arg" != *=* ]]; then
        echo "Bad parameter '$arg' - use name=value (lowercase name)" >&2
        exit 1
    fi
    value=${value//\'/\'\'}          # escape single quotes so the value can't break the SQL
    params+="SET @$name = '$value';"$'\n'
done

echo "-- $(basename "$file")  $*"
# --table draws boxes around results, like the interactive mysql prompt
{ printf '%s' "$params"; cat "$file"; } \
    | mysql --defaults-extra-file="$DB_LOGIN" --table "$DB_NAME"
