#!/usr/bin/env bash
# Per-column diff test-vs-prod for one day, to see WHICH columns differ (float noise vs real logic change).
cd ~/projects/coldchain-pipeline
P=fruit-packing-plant-simulator; T=coldchain_test; D=2026-11-27; O=logs/test_isolated/column_diff.txt; : > $O
bq show $P:$T >/dev/null 2>&1 || { echo "coldchain_test is gone" | tee $O; exit 1; }
for m in ${MODELS:-fct_room_conditions_minutely agg_room_conditions_hourly}; do
  pc=$(bq query --use_legacy_sql=false --format=csv "select column_name from \`$P.$T.INFORMATION_SCHEMA.COLUMNS\` where table_name='$m' and is_partitioning_column='YES'" | tail -1)
  cols=$(bq query --use_legacy_sql=false --format=csv --max_rows=500 "select column_name||'|'||replace(data_type,' ','~') from \`$P.$T.INFORMATION_SCHEMA.COLUMNS\` where table_name='$m' order by ordinal_position" | tail -n +2 | tr -d '"')
  parts=""
  for cd in $cols; do c=${cd%%|*}; t=${cd#*|}; t=${t//\~/ }
    case "$t" in FLOAT64) e="round($c, 6)";; ARRAY*) e="to_json_string(array(select to_json_string(x) from unnest($c) x order by 1))";; STRUCT*|JSON) e="to_json_string($c)";; *) e="$c";; esac
    parts+="select '$c' col, '$t' typ, (select count(*) from (select $e v from \`$P.$T.$m\` where date($pc)='$D' except distinct select $e from \`$P.coldchain_dev.$m\` where date($pc)='$D')) n_diff"
    [ "$t" = FLOAT64 ] && parts+=", (select count(*) from (select $c v from \`$P.$T.$m\` where date($pc)='$D' except distinct select $c from \`$P.coldchain_dev.$m\` where date($pc)='$D')) n_diff_exact" || parts+=", null n_diff_exact"
    parts+=" union all "
  done
  echo "== $m (n_diff: floats rounded to 6 dp, arrays compared SORTED; n_diff_exact: bit-exact floats)" | tee -a $O
  bq query --use_legacy_sql=false --format=pretty --max_rows=500 "select * from (${parts% union all }) where n_diff > 0 or n_diff_exact > 0 order by n_diff desc" 2>&1 | tee -a $O
done
