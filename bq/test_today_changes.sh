#!/usr/bin/env bash
# Cheap verification of the 2026-12-11 incremental-bound changes. Every step is gated; nothing over budget runs.
set -uo pipefail
cd ~/projects/coldchain-pipeline
P=fruit-packing-plant-simulator; L=logs/test_today; mkdir -p $L; S=$L/summary.txt; : > $S
BUDGET_GB=150   # ~ $0.86 at $6.25/TiB; abort above this
say(){ echo "$*" | tee -a $S; }
q(){ bq query --use_legacy_sql=false --format=csv "$1"; }
DIR=dbt_project

say "== 0. raw partitioning (must be DATE(event_timestamp) for telemetry and batch_sensors)"
q "select table_name, regexp_extract(ddl, r'PARTITION BY [^\n]*') p from \`$P.coldchain_raw.INFORMATION_SCHEMA.TABLES\` where table_name in ('telemetry','batch_sensors')" > $L/0_raw_part.csv 2>&1
cat $L/0_raw_part.csv | tee -a $S
[ "$(grep -c 'PARTITION BY DATE(event_timestamp)' $L/0_raw_part.csv)" = 2 ] || { say "FAIL: raw partitioning"; exit 1; }

CALLERS=$(grep -rl "first_changed_partition_day" $DIR/models | xargs -n1 basename | sed 's/\.sql$//' | sort -u | tr '\n' ' ')
MODELS="$CALLERS int_room_temperature_compliance_readings"
GF="int_telemetry_sensor_gap_filled int_batch_sensor_gap_filled int_telemetry_sparse_pivot int_batch_sensors_sparse_pivot"
say "models: $MODELS"

compile_and_dry(){ # $1=tag  $2=selection  $3=extra dbt args
  local tag=$1 sel=$2 extra=${3:-}; touch $L/.m_$tag; sleep 1
  ( cd $DIR && eval dbt compile -s $sel --exclude tag:expensive $extra ) > $L/${tag}_compile.log 2>&1 || { grep -iE "error" $L/${tag}_compile.log | head -20 | tee -a $S; say "FAIL: compile $tag"; exit 1; }
  local tot=0; : > $L/${tag}_dry.txt
  while IFS= read -r f; do
    b=$(bq query --dry_run --use_legacy_sql=false < "$f" 2>&1 | grep -oE "process [0-9]+ bytes" | grep -oE "[0-9]+")
    if [ -z "$b" ]; then echo "DRYRUN_ERR $f" >> $L/${tag}_dry.txt; bq query --dry_run --use_legacy_sql=false < "$f" >> $L/${tag}_dry.txt 2>&1; continue; fi
    echo "$b $f" >> $L/${tag}_dry.txt; tot=$((tot+b))
  done < <(find $DIR/target/compiled -name '*.sql' -newer $L/.m_$tag)
  sort -rn $L/${tag}_dry.txt | head -8 | tee -a $S
  local gb=$((tot/1000000000)); say "[$tag] total dry-run: $gb GB (~\$$(awk "BEGIN{printf \"%.2f\", $tot/1099511627776*6.25}"))"
  grep -q DRYRUN_ERR $L/${tag}_dry.txt && { say "FAIL: dry-run errors in $tag (see $L/${tag}_dry.txt)"; exit 1; }
  [ $gb -le $BUDGET_GB ] || { say "STOP: $tag over budget"; exit 1; }
}

bounds(){ # print the min_ts each compiled model ended up with
  for m in $1; do f=$(find $DIR/target/compiled -name "$m.sql" | head -1)
    say "  $m: $(grep -oE "(timestamp|least)\(.{0,40}'(20[0-9]{2}-[0-9]{2}-[0-9]{2}[^']*)'" "$f" | grep -oE "'20[0-9-]+[^']*'" | sort -u | tr '\n' ' ')"; done
}

say "== 1. compile all macro callers + tests, dry-run everything (no data written)"
compile_and_dry plain "$MODELS"
say "bounds (expect 2100-01-01 everywhere: nothing loaded since last build):"; bounds "$MODELS"

LAST=$(q "select format_date('%F', least(max(if(table_name='telemetry',parse_date('%Y%m%d',partition_id),null)), max(if(table_name='batch_sensors',parse_date('%Y%m%d',partition_id),null)))) from \`$P.coldchain_raw.INFORMATION_SCHEMA.PARTITIONS\` where table_name in ('telemetry','batch_sensors') and partition_id not in ('__NULL__','__UNPARTITIONED__') and total_rows>0" | tail -1)
say "== 2. real-path test: rebuild last raw day ($LAST) through gap_filled -> sparse_pivot (idempotent overwrite)"
VARS="{min_ts_override: '$LAST 00:00:00+00:00'}"
compile_and_dry override "$GF" "--vars \"$VARS\""
bounds "$GF"
( cd $DIR && dbt run -s $GF --vars "$VARS" ) > $L/2_run.log 2>&1 || { grep -iE "error" $L/2_run.log | head -20 | tee -a $S; say "FAIL: run"; exit 1; }
grep -E "Summary" $L/2_run.log | tail -2 | tee -a $S
( cd $DIR && dbt test -s $GF --exclude tag:expensive ) > $L/2_test.log 2>&1 || say "TEST FAILURES:"; grep -E "Summary|FAIL|ERROR" $L/2_test.log | tail -8 | tee -a $S
q "select '$LAST' d, (select count(*) from \`$P.coldchain_dev.int_telemetry_sensor_gap_filled\` where date(event_timestamp)='$LAST') gf_tel, (select count(*) from \`$P.coldchain_raw.telemetry\` where date(event_timestamp)='$LAST') raw_tel, (select count(*) from \`$P.coldchain_dev.int_batch_sensor_gap_filled\` where date(event_timestamp)='$LAST') gf_batch, (select count(*) from \`$P.coldchain_raw.batch_sensors\` where date(event_timestamp)='$LAST') raw_batch" 2>&1 | tee -a $S

say "== 3. change detection: plain compile again -> the 4 rebuilt models must be back to 2100-01-01"
compile_and_dry after "$GF"
bounds "$GF"
say "DONE"
