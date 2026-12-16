#!/usr/bin/env bash
# Rebuild 2026-11-27 of fct_room_conditions_minutely in coldchain_test with the new ORDER BY, compare to prod. Prod is only read.
set -uo pipefail
cd ~/projects/coldchain-pipeline
P=fruit-packing-plant-simulator; T=coldchain_test; DAY=2026-11-27; L=logs/test_isolated; S=$L/arrayorder_summary.txt; : > $S
say(){ echo "$*" | tee -a $S; }
PD=$L/profiles; [ -f $PD/profiles.yml ] || { say "FAIL: test profile missing ($PD)"; exit 1; }
D(){ ( cd dbt_project && dbt "$@" --profiles-dir ../$PD --target test ); }
if ! bq show $P:$T >/dev/null 2>&1; then
  bq mk --dataset --location=US $P:$T >/dev/null || { say "FAIL: mk"; exit 1; }
  bq query --use_legacy_sql=false "create table \`$P.$T.int_telemetry_derived\` clone \`$P.coldchain_dev.int_telemetry_derived\`; create table \`$P.$T.dim_geographic_details\` clone \`$P.coldchain_dev.dim_geographic_details\`; create table \`$P.$T.fct_room_conditions_minutely\` clone \`$P.coldchain_dev.fct_room_conditions_minutely\`;" > $L/ao_clone.log 2>&1 || { say "FAIL: clone"; exit 1; }
  say "re-cloned 3 tables"
fi
V="{min_ts_override: '$DAY 00:00:00+00:00', batch_end: '$(date -d "$DAY +1 day" +%F) 00:00:00+00:00'}"
D compile -s fct_room_conditions_minutely --vars "$V" > $L/ao_compile.log 2>&1 || { say "FAIL: compile"; exit 1; }
F=$(find dbt_project/target/compiled -name fct_room_conditions_minutely.sql | head -1)
grep -q coldchain_dev $F && { say "FAIL: compiled SQL points at coldchain_dev"; exit 1; }
say "dry-run: $(bq query --dry_run --use_legacy_sql=false < $F 2>&1 | grep -oE '[0-9]+ bytes|rror.*')"
D run -s fct_room_conditions_minutely --vars "$V" > $L/ao_run.log 2>&1 || { grep -i error $L/ao_run.log | head; say "FAIL: run"; exit 1; }
say "run OK"
say "column diff vs prod for $DAY (expect only dbt_updated_at + float bit noise; arrays compared sorted):"
MODELS=fct_room_conditions_minutely bash bq/diff_columns.sh > $L/ao_diff_run.log 2>&1; cat $L/column_diff.txt | grep -v Waiting | tee -a $S
say "arrays in test copy that are NOT ascending (must be 0):"
bq query --use_legacy_sql=false --format=csv "select countif(to_json_string(internal_opening_ids)!=to_json_string(array(select x from unnest(internal_opening_ids) x order by x)) or to_json_string(external_opening_ids)!=to_json_string(array(select x from unnest(external_opening_ids) x order by x)) or to_json_string(defrost_cycle_ids)!=to_json_string(array(select x from unnest(defrost_cycle_ids) x order by x)) or to_json_string(low_p_trip_episode_ids)!=to_json_string(array(select x from unnest(low_p_trip_episode_ids) x order by x))) not_sorted, count(*) n_rows from \`$P.$T.fct_room_conditions_minutely\` where reading_date_utc='$DAY'" 2>&1 | tail -2 | tee -a $S
bq rm -r -f -d $P:$T && say "dropped $T"
