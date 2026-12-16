#!/usr/bin/env bash
# Batched dbt backfill (15-day batches). Resumable: progress is stored in
# logs/backfill_next_start.txt, so rerunning continues from the last finished batch.
# Usage (from repo root, inside tmux):
#   bash bq/run_backfill.sh                      # start/resume at the saved date
#   START=2024-01-16 bash bq/run_backfill.sh     # force a start date
set -uo pipefail
cd "$(dirname "$0")/../dbt_project"
END="${END:-2026-11-28}"
STEP="${STEP_DAYS:-15}"
mkdir -p ../logs
STATE=../logs/backfill_next_start.txt
start="${START:-$( [[ -f $STATE ]] && cat $STATE || echo 2024-01-16 )}"
while [[ "$start" < "$END" ]]; do
  nxt=$(date -d "$start + $STEP days" +%F); [[ "$nxt" > "$END" ]] && nxt=$END
  echo "=== batch $start -> $nxt  ($(date '+%F %T'))"
  if dbt run -s "int_telemetry_derived+" --exclude path:models/marts \
       --vars "{batch_start: '$start', batch_end: '$nxt', min_ts_override: '$start'}" \
       >> ../logs/backfill_$start.log 2>&1; then
    start=$nxt; echo "$start" > $STATE
  else
    echo "FAILED at $start, see logs/backfill_$start.log"; exit 1
  fi
done
echo "backfill done through $END"
