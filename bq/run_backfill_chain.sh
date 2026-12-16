#!/usr/bin/env bash
# Batched dbt backfill over the WHOLE chain (upstream and downstream of int_telemetry_derived), marts excluded.
# bq/run_backfill.sh selects "int_telemetry_derived+" only, so it never builds the upstream chain
# (gap_filled, sparse_pivot, labeled, compliance, excursion slice/enriched, timeline); this script does.
#
# NOTE: ck_int_temperature_excursion_events_slice must be in the selector: it is not an ancestor or descendant of
# int_telemetry_derived, so "+int_telemetry_derived+" alone never builds it and every batch starts with no excursion state.
#
# Prerequisite: batch 1 (2024-01-01 -> 2024-01-16) was run by hand with --full-refresh, and the
# excursion checkpoint was dropped first, so the first batches recreate every table:
#   bq rm -f -t fruit-packing-plant-simulator:coldchain_dev.ck_int_temperature_excursion_events_slice
#   dbt run --full-refresh -s "+int_telemetry_derived+" --exclude path:models/marts \
#     --vars "{batch_start: '2024-01-01', batch_end: '2024-01-16', min_ts_override: '2024-01-01'}"
# and batch 2 (2024-01-16 -> 2024-01-31) as a plain incremental run with the same selector.
#
# Resumable: progress is stored in logs/backfill_chain_next_start.txt (separate from run_backfill.sh's file).
# Usage (from repo root, inside tmux):
#   bash bq/run_backfill_chain.sh                      # start/resume (first start: 2024-01-31)
#   START=2024-03-01 bash bq/run_backfill_chain.sh     # force a start date
set -uo pipefail
cd "$(dirname "$0")/../dbt_project"
END="${END:-2026-11-28}"
STEP="${STEP_DAYS:-15}"
# Event tables depend only on the raw event tables (no batch vars) and are already built for the full
# history. Rebuilding them every batch rewrites ~1000 daily partitions each time and exhausts BigQuery's
# fixed per-table daily partition-modification quota (it cannot be raised), so they are excluded here.
EXCL_EVENTS="int_defrost_events_enriched int_door_events_enriched int_humidifier_events_enriched int_compressor_events_detailed int_compressor_events_enriched int_lp_trip_events_enriched int_downtime_windows int_downtime_enriched int_crop_rotation_events_enriched int_refrigerant_rotation_events_enriched"
mkdir -p ../logs
STATE=../logs/backfill_chain_next_start.txt
start="${START:-$( [[ -f $STATE ]] && cat $STATE || echo 2024-01-31 )}"
while [[ "$start" < "$END" ]]; do
  nxt=$(date -d "$start + $STEP days" +%F); [[ "$nxt" > "$END" ]] && nxt=$END
  echo "=== batch $start -> $nxt  ($(date '+%F %T'))"
  if dbt run -s "+int_telemetry_derived+" ck_int_temperature_excursion_events_slice --exclude path:models/marts $EXCL_EVENTS \
       --vars "{batch_start: '$start', batch_end: '$nxt', min_ts_override: '$start'}" \
       >> ../logs/backfill_chain_$start.log 2>&1; then
    start=$nxt; echo "$start" > $STATE
  else
    echo "FAILED at $start, see logs/backfill_chain_$start.log"; exit 1
  fi
done
echo "chain backfill done through $END"
