#!/usr/bin/env bash
# Batched rebuild of the telemetry marts over full history (they all honour batch_end).
# Resumable: progress is stored in logs/marts_chain_next_start.txt.
# Usage (from repo root): STEP_DAYS=60 bash bq/run_marts_chain.sh
#   START=2024-01-01 forces a start date. The first batch doubles as the schema check.
set -uo pipefail
cd "$(dirname "$0")/../dbt_project"
END="${END:-2026-11-28}"
STEP="${STEP_DAYS:-60}"
mkdir -p ../logs
STATE=../logs/marts_chain_next_start.txt
start="${START:-$( [[ -f $STATE ]] && cat $STATE || echo 2024-01-01 )}"
while [[ "$start" < "$END" ]]; do
  nxt=$(date -d "$start + $STEP days" +%F); [[ "$nxt" > "$END" ]] && nxt=$END
  echo "=== marts batch $start -> $nxt  ($(date '+%F %T'))"
  if dbt run -s fct_room_conditions_minutely agg_room_conditions_hourly fct_compressor_performance_minutely agg_compressor_performance_hourly \
       --vars "{batch_start: '$start', batch_end: '$nxt', min_ts_override: '$start'}" \
       >> ../logs/marts_chain_$start.log 2>&1; then
    start=$nxt; echo "$start" > $STATE
  else
    echo "FAILED at $start, see logs/marts_chain_$start.log"; exit 1
  fi
done
echo "marts chain done through $END"
