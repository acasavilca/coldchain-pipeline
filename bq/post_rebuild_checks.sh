#!/usr/bin/env bash
# Step 3 after bq/run_excursion_rebuild.sh: comparison, full-history checks, room marts, tests.
# Everything is written to logs/post_rebuild_summary.txt (and the individual logs named below).
cd "$(dirname "$0")/.."
P=fruit-packing-plant-simulator.coldchain_dev
S=logs/post_rebuild_summary.txt
: > $S
bq query --use_legacy_sql=false --format=pretty "select location_id, count(distinct excursion_id) excursions, sum(total_phase_duration_msec) out_msec from \`$P.int_temperature_excursion_events_enriched\` where temperature_compliance_status='out_of_spec' group by 1 order by 1" > logs/excursions_after_rebuild.txt 2>/dev/null
if diff logs/excursions_before_rebuild.txt logs/excursions_after_rebuild.txt > /dev/null; then echo "EXCURSIONS IDENTICAL" >> $S; else echo "EXCURSIONS DIFFER:" >> $S; diff logs/excursions_before_rebuild.txt logs/excursions_after_rebuild.txt >> $S; fi
bq query --use_legacy_sql=false --format=pretty "select (select count(*) from (select location_id, date(quantized_event_ts) d, count(*) n from \`$P.int_telemetry_derived\` group by 1,2) where n != 864000) derived_bad_days, (select countif(n != 1) from (select location_id, excursion_id, count(distinct excursion_primary_cause) n from \`$P.int_temperature_excursion_events_enriched\` where temperature_compliance_status='out_of_spec' group by 1,2)) multi_cause_excursions" >> $S 2>/dev/null
cd dbt_project
dbt run -s fct_room_conditions_minutely agg_room_conditions_hourly --vars "{batch_start: '2024-01-01', batch_end: '2026-11-28', min_ts_override: '2024-01-01'}" > ../logs/room_marts_after_rebuild.log 2>&1
echo "--- room marts" >> ../$S; grep -E "Succeeded|Failed|Summary" ../logs/room_marts_after_rebuild.log >> ../$S
dbt test > ../logs/final_test_after_rebuild.log 2>&1
echo "--- dbt test (full suite)" >> ../$S; grep -E "Failed|Error|Summary" ../logs/final_test_after_rebuild.log >> ../$S
dbt test -s "path:models/intermediate" "path:models/checkpoints" "path:tests/intermediate" --vars "{test_full_history: true}" > ../logs/test_full_history_after_rebuild.log 2>&1
echo "--- dbt test (intermediate, full history)" >> ../$S; grep -E "Failed|Error|Summary" ../logs/test_full_history_after_rebuild.log >> ../$S
cd ..
echo "=== POST-REBUILD CHECKS DONE ===" >> $S
cat $S
