#!/usr/bin/env bash
# usage: mutate_check.sh <model> <dbt-test-name> "<DML using {T} for the table>"
# expects the test to FAIL on the mutated table. Always restores the table.
set -u
PROJ=fruit-packing-plant-simulator; DS=coldchain_dev
MODEL="$1"; TEST="$2"; DML="${3//\{T\}/\`$PROJ.$DS.$MODEL\`}"
TBL="$PROJ:$DS.$MODEL"; BAK="$PROJ:$DS.${MODEL}__mutbak"
restore() { bq cp -f "$BAK" "$TBL" >/dev/null && bq rm -f -t "$BAK" >/dev/null && echo "restored $MODEL"; }
bq cp -f "$TBL" "$BAK" >/dev/null || { echo "backup failed"; exit 1; }
trap restore EXIT
echo "mutating $MODEL: $DML"
bq query --use_legacy_sql=false "$DML" || { echo "mutation failed"; exit 1; }
cd ~/projects/coldchain-pipeline/dbt_project
OUT=$(dbt test -s "$TEST" 2>&1); echo "$OUT" | grep -E "Passed|Failed|error" | head
if echo "$OUT" | grep -q "Failed"; then echo ">>> MUTATION CAUGHT: test fails on bad data (good)"; else echo ">>> MUTATION MISSED: test still passes (the test is not checking what you think)"; fi
