#!/usr/bin/env bash
# Rebuild of the excursion chain after phases were split at downtime boundaries (2026-12-10):
# int_temperature_excursion_events_slice and everything downstream of it (enriched, its checkpoint,
# timeline, derived, ck_int_telemetry_derived, batch models), marts excluded. Compliance is unchanged.
# Prerequisite (once, before the first batch): drop the slice, enriched and excursion checkpoint tables
# so batch 1 bootstraps from 2024-01-01 with no stale phase numbering.
# GATE after every batch (must be 0/0/0 or the loop stops before the next batch reads the state):
#   excursion_breaks: phases contiguous from 2024-01-01, no restarts or reordering
#   excursion_attr:   per excursion, one excursion_start_ts = start of its first out-of-spec phase,
#                     one excursion_primary_cause = cause of that phase (tests the seed carry at every boundary)
#   derived_bad_days: 864,000 rows per location-day in the batch
# Usage (repo root, tmux): STEP_DAYS=60 bash bq/run_excursion_rebuild.sh   (resumable)
set -uo pipefail
cd "$(dirname "$0")/../dbt_project"
P=fruit-packing-plant-simulator.coldchain_dev
END="${END:-2026-11-28}"
STEP="${STEP_DAYS:-60}"
mkdir -p ../logs
STATE=../logs/excursion_rebuild_next_start.txt
start="${START:-$( [[ -f $STATE ]] && cat $STATE || echo 2024-01-01 )}"

q() { bq query --quiet --use_legacy_sql=false --format=csv "$1" | tail -1; }

gate() {
  local b c d
  b=$(q "select countif(min_seq!=1 or n!=max_seq or n!=dseq or first_start!=timestamp('2024-01-01') or backwards>0) from (select location_id, min(phase_seq) min_seq, max(phase_seq) max_seq, count(*) n, count(distinct phase_seq) dseq, min(phase_start_ts) first_start, countif(bw) backwards from (select *, phase_start_ts < lag(phase_start_ts) over (partition by location_id order by phase_seq) bw from \`$P.int_temperature_excursion_events_enriched\`) group by 1)")
  c=$(q "select count(*) from (select location_id, excursion_id, min(phase_start_ts) st, min(excursion_start_ts) est_lo, max(excursion_start_ts) est_hi, count(distinct excursion_primary_cause) nc, array_agg(primary_cause order by phase_start_ts limit 1)[offset(0)] fc, any_value(excursion_primary_cause) ec from \`$P.int_temperature_excursion_events_enriched\` where temperature_compliance_status='out_of_spec' group by 1,2) where st != est_lo or est_lo != est_hi or nc != 1 or fc != ec")
  d=$(q "select count(*) from (select location_id, date(quantized_event_ts) d, count(*) n from \`$P.int_telemetry_derived\` where quantized_event_ts >= timestamp('$1') and quantized_event_ts < timestamp('$2') group by 1,2) where n != 864000")
  echo "  gate $1 -> $2: excursion_breaks=$b excursion_attr=$c derived_bad_days=$d"
  [[ "$b" == "0" && "$c" == "0" && "$d" == "0" ]]
}

while [[ "$start" < "$END" ]]; do
  nxt=$(date -d "$start + $STEP days" +%F); [[ "$nxt" > "$END" ]] && nxt=$END
  echo "=== excursion batch $start -> $nxt  ($(date '+%F %T'))"
  if dbt run -s "int_temperature_excursion_events_slice+" --exclude path:models/marts \
       --vars "{batch_start: '$start', batch_end: '$nxt', min_ts_override: '$start'}" \
       >> ../logs/excursion_rebuild_$start.log 2>&1 && gate "$start" "$nxt"; then
    start=$nxt; echo "$start" > $STATE
  else
    echo "STOPPED at $start (dbt error or gate failure), see logs/excursion_rebuild_$start.log"; exit 1
  fi
done
echo "excursion rebuild done through $END"
