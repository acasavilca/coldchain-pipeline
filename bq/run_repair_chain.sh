#!/usr/bin/env bash
# Repair rebuild after the 2026-12-09 loop: ck_int_room_temperature_compliance_readings (and the recovery
# models) were never in the loop selector, so compliance was seeded from the previous run's checkpoint.
# History before 2024-04-30 was verified correct; this rebuilds 2024-04-30 -> END for every model that
# descends from int_room_temperature_compliance_readings (raw-scan models are unaffected and not rerun).
#
# GATE: after every batch three checks must return 0, otherwise the loop stops before the next batch
# can read a bad seed. Batch k+1 is seeded from the checkpoint of batch k's last day, and that checkpoint
# is verified row-for-row against the readings before batch k+1 starts.
#
# Usage (repo root, tmux): STEP_DAYS=60 bash bq/run_repair_chain.sh   (resumable)
set -uo pipefail
cd "$(dirname "$0")/../dbt_project"
P=fruit-packing-plant-simulator.coldchain_dev
END="${END:-2026-11-28}"
STEP="${STEP_DAYS:-60}"
mkdir -p ../logs
STATE=../logs/repair_chain_next_start.txt
start="${START:-$( [[ -f $STATE ]] && cat $STATE || echo 2024-04-30 )}"

q() { bq query --quiet --use_legacy_sql=false --format=csv "$1" | tail -1; }

gate() {  # $1 = first day, $2 = end day (exclusive)
  local a b c
  a=$(q "select count(*) from (select location_id, date(event_timestamp) d, event_timestamp, temperature_compliance_status, carried_decisive_status from \`$P.int_room_temperature_compliance_readings\` where event_timestamp >= timestamp('$1') and event_timestamp < timestamp('$2') qualify row_number() over (partition by location_id, date(event_timestamp) order by event_timestamp desc)=1) s full outer join (select * from \`$P.ck_int_room_temperature_compliance_readings\` where checkpoint_day >= '$1' and checkpoint_day < '$2') c on s.location_id=c.location_id and s.d=c.checkpoint_day where s.location_id is null or c.location_id is null or s.event_timestamp != c.event_timestamp or s.temperature_compliance_status is distinct from c.temperature_compliance_status or s.carried_decisive_status is distinct from c.carried_decisive_status")
  b=$(q "select countif(min_seq!=1 or n!=max_seq or n!=dseq or first_start!=timestamp('2024-01-01') or backwards>0) from (select location_id, min(phase_seq) min_seq, max(phase_seq) max_seq, count(*) n, count(distinct phase_seq) dseq, min(phase_start_ts) first_start, countif(bw) backwards from (select *, phase_start_ts < lag(phase_start_ts) over (partition by location_id order by phase_seq) bw from \`$P.int_temperature_excursion_events_enriched\`) group by 1)")
  c=$(q "select count(*) from (select location_id, date(quantized_event_ts) d, count(*) n from \`$P.int_telemetry_derived\` where quantized_event_ts >= timestamp('$1') and quantized_event_ts < timestamp('$2') group by 1,2) where n != 864000")
  echo "  gate $1 -> $2: ck_mismatch=$a excursion_breaks=$b derived_bad_days=$c"
  [[ "$a" == "0" && "$b" == "0" && "$c" == "0" ]]
}

# Seed check before the first batch: the checkpoint of the day before START must match the readings.
prev=$(date -d "$start - 1 day" +%F)
gate "$prev" "$start" || { echo "SEED CHECK FAILED for $prev: do not run the loop"; exit 1; }

while [[ "$start" < "$END" ]]; do
  nxt=$(date -d "$start + $STEP days" +%F); [[ "$nxt" > "$END" ]] && nxt=$END
  echo "=== repair batch $start -> $nxt  ($(date '+%F %T'))"
  if dbt run -s "int_room_temperature_compliance_readings+" --exclude path:models/marts \
       --vars "{batch_start: '$start', batch_end: '$nxt', min_ts_override: '$start'}" \
       >> ../logs/repair_chain_$start.log 2>&1 && gate "$start" "$nxt"; then
    start=$nxt; echo "$start" > $STATE
  else
    echo "STOPPED at $start (dbt error or gate failure), see logs/repair_chain_$start.log"; exit 1
  fi
done
echo "repair chain done through $END"
