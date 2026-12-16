#!/usr/bin/env bash
# Read-only test of the excursion slice across a batch boundary. Writes ONLY to a throwaway dataset
# coldchain_test (created and deleted here); no coldchain_dev table is modified.
#   A = slice for 2026-10-01 -> 2026-11-02, then its checkpoint built from A
#   B = slice for 2026-11-02 -> 2026-11-06, seeded from A's checkpoint (the seed carry under test)
#   C = one single pass 2026-10-01 -> 2026-11-06 (the reference)
# A followed by B, merged on phase_seq like the enriched table, must equal C phase by phase.
# Location 2 excursion 10266 (door -> downtime, Nov 1) is still open at the Nov 2 boundary.
set -euo pipefail
cd "$(dirname "$0")/../dbt_project"
T=fruit-packing-plant-simulator:coldchain_test
D=fruit-packing-plant-simulator.coldchain_test
C=target/compiled/coldchain_pipeline/models
OUT=../logs/test_seed_carry.txt
bq --location=US mk --dataset "$T" >/dev/null 2>&1 || true
nullseed() { sed -e 's/excursion_start_ts as seed_excursion_start_ts/cast(null as timestamp) as seed_excursion_start_ts/' \
                 -e 's/excursion_primary_cause as seed_excursion_primary_cause/cast(null as string) as seed_excursion_primary_cause/'; }
run_to() { bq query --quiet --use_legacy_sql=false --replace --destination_table "$1" < "$2" >/dev/null; }

echo "A: slice 2026-10-01 -> 2026-11-02"
dbt compile -s int_temperature_excursion_events_slice --vars "{min_ts_override: '2026-10-01', batch_end: '2026-11-02'}" > /tmp/tsc_compile.log 2>&1
nullseed < $C/intermediate/int_temperature_excursion_events_slice.sql > /tmp/slice_a.sql
run_to "$T.slice_a" /tmp/slice_a.sql

echo "A: checkpoint from A"
dbt compile -s ck_int_temperature_excursion_events_slice --vars "{min_ts_override: '2026-10-01', batch_end: '2026-11-02'}" >> /tmp/tsc_compile.log 2>&1
sed -E 's/coldchain_dev(`?)\.(`?)int_temperature_excursion_events_slice/coldchain_test\1.\2slice_a/g' $C/checkpoints/ck_int_temperature_excursion_events_slice.sql > /tmp/ck_a.sql
grep -q "coldchain_test" /tmp/ck_a.sql || { echo "ck_a not redirected to the test slice; aborting"; exit 1; }
run_to "$T.ck_a" /tmp/ck_a.sql

echo "B: slice 2026-11-02 -> 2026-11-06 seeded from A's checkpoint"
dbt compile -s int_temperature_excursion_events_slice --vars "{min_ts_override: '2026-11-02', batch_end: '2026-11-06'}" >> /tmp/tsc_compile.log 2>&1
sed -E 's/coldchain_dev(`?)\.(`?)ck_int_temperature_excursion_events_slice/coldchain_test\1.\2ck_a/g' $C/intermediate/int_temperature_excursion_events_slice.sql > /tmp/slice_b.sql
grep -q "coldchain_test" /tmp/slice_b.sql || { echo "slice_b not seeded from the test checkpoint; aborting"; exit 1; }
run_to "$T.slice_b" /tmp/slice_b.sql

echo "C: single pass 2026-10-01 -> 2026-11-06"
dbt compile -s int_temperature_excursion_events_slice --vars "{min_ts_override: '2026-10-01', batch_end: '2026-11-06'}" >> /tmp/tsc_compile.log 2>&1
nullseed < $C/intermediate/int_temperature_excursion_events_slice.sql > /tmp/slice_c.sql
run_to "$T.slice_c" /tmp/slice_c.sql

echo "compare (A then B, merged on phase_seq) vs C"
bq query --use_legacy_sql=false --format=pretty "
with ab as (
  select * from \`$D.slice_a\` a
  where not exists (select 1 from \`$D.slice_b\` b where b.location_id = a.location_id and b.phase_seq = a.phase_seq)
  union all select * from \`$D.slice_b\`
),
j as (
  select c.location_id, c.phase_seq, ab.phase_seq is null as missing,
    (ab.excursion_id is distinct from c.excursion_id
     or ab.phase_start_ts is distinct from c.phase_start_ts
     or ab.phase_end_ts is distinct from c.phase_end_ts
     or ab.temperature_compliance_status is distinct from c.temperature_compliance_status
     or ab.primary_cause is distinct from c.primary_cause
     or ab.excursion_primary_cause is distinct from c.excursion_primary_cause
     or ab.excursion_start_ts is distinct from c.excursion_start_ts) as differs
  from \`$D.slice_c\` c left join ab using (location_id, phase_seq)
)
select (select count(*) from ab) - (select count(*) from \`$D.slice_c\`) row_count_diff, countif(missing) missing_in_ab, countif(differs and not missing) differing_phases, count(*) phases_c from j" | tee $OUT

bq query --use_legacy_sql=false --format=pretty "select 'A' src, phase_seq, excursion_id, temperature_compliance_status s, primary_cause, excursion_primary_cause, excursion_start_ts, phase_start_ts, phase_end_ts from \`$D.slice_a\` where location_id=2 and excursion_id=10266 union all select 'B', phase_seq, excursion_id, temperature_compliance_status, primary_cause, excursion_primary_cause, excursion_start_ts, phase_start_ts, phase_end_ts from \`$D.slice_b\` where location_id=2 and excursion_id=10266 order by 1, 2" | tee -a $OUT

bq rm -r -f -d "$T"
echo "test dataset removed; output saved to logs/test_seed_carry.txt"
