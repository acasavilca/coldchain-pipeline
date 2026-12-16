#!/usr/bin/env bash
# Full real-path test of the 2026-12-11 changes on CLONES in coldchain_test. coldchain_dev and coldchain_raw are only read.
set -uo pipefail
cd ~/projects/coldchain-pipeline
P=fruit-packing-plant-simulator; T=coldchain_test; DIR=dbt_project
L=logs/test_isolated; mkdir -p $L; S=$L/summary.txt; : > $S
BUDGET_GB=150
say(){ echo "$*" | tee -a $S; }
q(){ bq query --use_legacy_sql=false --format=csv --max_rows=1000 "$1"; }
die(){ say "FAIL: $*"; say "test dataset left in place for inspection; drop with: bq rm -r -f -d $P:$T"; exit 1; }

# ---------- 0. raw partitioning + positive raw detection (free metadata) ----------
say "== 0. raw checks"
q "select table_name, regexp_extract(ddl, r'PARTITION BY [^\n]*') p from \`$P.coldchain_raw.INFORMATION_SCHEMA.TABLES\` where table_name in ('telemetry','batch_sensors')" > $L/0.csv 2>&1; cat $L/0.csv >> $S
[ "$(grep -c 'PARTITION BY DATE(event_timestamp)' $L/0.csv)" = 2 ] || die "raw partitioning"
say "positive detection (macro query vs a pre-reload time, must return earliest raw day, not 2100):"
q "select table_name, min(partition_id) from \`$P.coldchain_raw.INFORMATION_SCHEMA.PARTITIONS\` where table_name in ('telemetry','batch_sensors') and partition_id not in ('__NULL__','__UNPARTITIONED__') and total_rows>0 and last_modified_time > timestamp('2026-12-09 00:00:00') group by 1" 2>&1 | tee -a $S

# ---------- 1. isolated dbt target ----------
PROFILE=$(grep -E "^profile:" $DIR/dbt_project.yml | sed -E "s/profile:[[:space:]]*['\"]?([^'\"]+)['\"]?/\1/")
PD=$L/profiles; mkdir -p $PD
python3 - "$PROFILE" "$PD/profiles.yml" "$T" <<'PY' || exit 1
import sys, yaml, os, copy
prof, out, ds = sys.argv[1:]
src = yaml.safe_load(open(os.path.expanduser('~/.dbt/profiles.yml')))
p = src[prof]; o = copy.deepcopy(p['outputs']['scratch'])
for k in ('dataset','schema'):
    if k in o: o[k] = ds
p['outputs']['test'] = o; p['target'] = 'test'
yaml.safe_dump({prof: p}, open(out, 'w'))
PY
D(){ ( cd $DIR && dbt "$@" --profiles-dir ../$PD --target test ); }
LOC=$(bq show --format=prettyjson $P:coldchain_dev | python3 -c "import sys,json;print(json.load(sys.stdin)['location'])")
if bq show $P:$T >/dev/null 2>&1; then REUSE=1; say "== 1. reusing existing clones in $P:$T"; else REUSE=0
bq mk --dataset --location=$LOC $P:$T > /dev/null || die "mk dataset"
say "== 1. created $P:$T ($LOC)"; fi

# ---------- 2. zero-cost clones of every dev table, views rebuilt in test ----------
if [ $REUSE = 0 ]; then
TABLES=$(q "select table_id from \`$P.coldchain_dev.__TABLES__\` where type=1 order by last_modified_time" | tail -n +2)
SQL=""; for t in $TABLES; do SQL+="create table \`$P.$T.$t\` clone \`$P.coldchain_dev.$t\`; "; done
q "$SQL" > $L/2_clone.log 2>&1 || die "clone (see $L/2_clone.log)"
say "cloned $(echo $TABLES | wc -w) tables"
D run -s config.materialized:view > $L/2_views.log 2>&1 || die "views (see $L/2_views.log)"
fi

# ---------- helpers ----------
compile_gate(){ # $1 tag, $2 selection, $3 extra args (vars)
  local tag=$1 sel=$2 extra=${3:-}; touch $L/.m_$tag; sleep 1
  eval D compile -s $sel --exclude tag:expensive $extra > $L/${tag}_compile.log 2>&1 || { grep -i error $L/${tag}_compile.log | head; die "compile $tag"; }
  local files=$(find $DIR/target/compiled -name '*.sql' -newer $L/.m_$tag)
  grep -l "coldchain_dev" $files > $L/${tag}_devrefs.txt && die "compiled SQL references coldchain_dev ($L/${tag}_devrefs.txt)"
  : > $L/${tag}_dry.txt
  printf "%s\n" $files | xargs -P 8 -I{} sh -c 'b=$(bq query --dry_run --use_legacy_sql=false < "{}" 2>&1); n=$(echo "$b" | grep -oE "[0-9]+ bytes" | grep -oE "[0-9]+"); if [ -n "$n" ]; then echo "$n {}"; else echo "DRYRUN_ERR {} :: $(echo $b | tr "\n" " ")"; fi' >> $L/${tag}_dry.txt
  grep DRYRUN_ERR $L/${tag}_dry.txt | tee -a $S | head -3 >/dev/null; grep -q DRYRUN_ERR $L/${tag}_dry.txt && die "dry-run errors in $tag (all listed above)"
  local tot=$(awk '{s+=$1} END{printf "%d", s}' $L/${tag}_dry.txt)
  say "[$tag] dry-run $((tot/1000000000)) GB (~\$$(awk "BEGIN{printf \"%.2f\",$tot/1099511627776*6.25}"))"
  [ $((tot/1000000000)) -le $BUDGET_GB ] || die "$tag over budget"
}
bounds(){ for m in $1; do f=$(find $DIR/target/compiled -name "$m.sql" | head -1)
  say "  $m: $(grep -oE "'20[0-9]{2}-[0-9]{2}-[0-9]{2}[ 0-9:+.]*'" "$f" | sort -u | tr '\n' ' ')"; done; }
stage(){ # $1 tag, $2 selection, $3 extra
  compile_gate "$1" "$2" "${3:-}"; bounds "$2"
  eval D run -s $2 ${3:-} > $L/${1}_run.log 2>&1 || { grep -i error $L/${1}_run.log | head; die "run $1"; }
  grep -E "Summary|Done|PASS=|OK created" $L/${1}_run.log | tail -2 >> $S; }

# ---------- 3. plain compile of everything touched today: expect 2100 everywhere ----------
ALL="$(grep -rl --include='*.sql' first_changed_partition_day $DIR/models | grep -v '/ck_' | xargs -n1 basename | sed 's/\.sql$//' | sort -u | tr '\n' ' ') int_room_temperature_compliance_readings"
say "== 3. no-change compile: $ALL"
compile_gate plain "$ALL"; bounds "$ALL"

# ---------- 4. simulate a new raw day and propagate it ----------
LAST=$(q "select format_date('%F', least(max(if(table_name='telemetry',parse_date('%Y%m%d',partition_id),null)), max(if(table_name='batch_sensors',parse_date('%Y%m%d',partition_id),null)))) from \`$P.coldchain_raw.INFORMATION_SCHEMA.PARTITIONS\` where table_name in ('telemetry','batch_sensors') and partition_id not in ('__NULL__','__UNPARTITIONED__') and total_rows>0" | tail -1)
OV="--vars \"{min_ts_override: '$LAST 00:00:00+00:00'}\""
say "== 4. propagate $LAST (override only on the first stage; every later stage must detect it by itself)"
GF="int_telemetry_sensor_gap_filled int_batch_sensor_gap_filled"
SP="int_telemetry_sparse_pivot int_batch_sensors_sparse_pivot"
MARTS="fct_room_conditions_minutely fct_compressor_performance_minutely fct_compressor_cycles fct_defrost_cycles fct_lp_trip_episodes"
AGGS="agg_room_conditions_hourly agg_compressor_performance_hourly"
stage s1_gap_filled "$GF" "$OV"
stage s2_sparse "$SP"
compile_gate s3_probe "int_telemetry_derived"
if grep -q "2100-01-01" $(find $DIR/target/compiled -name int_telemetry_derived.sql | head -1); then
  say "  int_telemetry_derived does not use partition detection (not changed today) -> override for it"; stage s3_derived "int_telemetry_derived" "$OV"
else stage s3_derived "int_telemetry_derived"; fi
stage s4_marts "$MARTS"
stage s5_aggs "$AGGS"

# ---------- 5. outputs for $LAST must equal prod ----------
say "== 5. test vs prod for $LAST (rows_test, rows_prod, only_in_test, only_in_prod) — all diffs must be 0"
for m in $GF $SP int_telemetry_derived $MARTS $AGGS; do
  pc=$(q "select column_name from \`$P.$T.INFORMATION_SCHEMA.COLUMNS\` where table_name='$m' and is_partitioning_column='YES'" | tail -1)
  ex=$(q "select string_agg(column_name) from \`$P.$T.INFORMATION_SCHEMA.COLUMNS\` where table_name='$m' and (column_name in ('ingested_at','loaded_at') or data_type like '%STRUCT%' or data_type like 'ARRAY%')" | tail -1)
  sel="*"; [ -n "$ex" ] && sel="* except($ex)"
  r=$(q "with a as (select $sel from \`$P.$T.$m\` where date($pc)='$LAST'), b as (select $sel from \`$P.coldchain_dev.$m\` where date($pc)='$LAST') select (select count(*) from a),(select count(*) from b),(select count(*) from (select * from a except distinct select * from b)),(select count(*) from (select * from b except distinct select * from a))" 2>&1 | tail -1)
  say "  $m [$pc]: $r"
  echo "$r" | grep -qE "^[0-9]+,[0-9]+,0,0$" || say "  ^^^ MISMATCH"
done

# ---------- 6. tests on the test copies ----------
say "== 6. dbt test (non-expensive) on everything touched"
compile_gate tests "$GF $SP $MARTS $AGGS" ""
D test -s $GF $SP $MARTS $AGGS --exclude tag:expensive > $L/6_test.log 2>&1 || say "  TEST FAILURES"
grep -E "Summary|FAIL|ERROR" $L/6_test.log | tail -10 | tee -a $S

# ---------- 7. change detection after the writes: everything back to 2100 ----------
say "== 7. post-write compile: all must be 2100-01-01"
compile_gate after "$GF $SP $MARTS $AGGS"; bounds "$GF $SP $MARTS $AGGS"

# ---------- 8. cleanup ----------
bq rm -r -f -d $P:$T && say "dropped $P:$T"
say "DONE"
