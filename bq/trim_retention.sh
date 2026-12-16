#!/usr/bin/env bash
# Retention trim: for each big table, delete whole day-partitions older than
# (latest non-empty partition - N days). Cutoff is relative to the table's own
# latest partition, so it is safe after a backfill and in the daily job.
# Usage: DRY=1 bash bq/trim_retention.sh   (dry run, prints bytes)
#        bash bq/trim_retention.sh          (executes)
set -euo pipefail
P="${PROJECT:-fruit-packing-plant-simulator}"
N="${KEEP_DAYS:-14}"
# The raw table is not listed: it stays untrimmed until the history window is settled.
# int_telemetry_sparse_pivot (314 GiB) and int_state_transitions_timeline (0.2 GiB) are kept in
# full on purpose: with them, int_telemetry_derived can be rebuilt over all history with
# bq/run_backfill.sh. gap_filled and derived are the two big ones (3,249 of 3,563 GiB).
TABLES=(
  coldchain_dev.int_telemetry_sensor_gap_filled
  coldchain_dev.int_telemetry_derived
  coldchain_dev.ck_int_telemetry_derived
)
DRYFLAG=""; [[ "${DRY:-0}" == "1" ]] && DRYFLAG="--dry_run"
for T in "${TABLES[@]}"; do
  ds="${T%%.*}"; tb="${T##*.}"
  # partition column name and type (two plain CSV fields, no quoting)
  IFS=, read -r col typ <<< "$(bq query --nouse_legacy_sql --format=csv --quiet \
    "SELECT column_name, data_type FROM \`$P.$ds.INFORMATION_SCHEMA.COLUMNS\` WHERE table_name='$tb' AND is_partitioning_column='YES'" | tail -n1)"
  cutoff=$(bq query --nouse_legacy_sql --format=csv --quiet \
    "SELECT FORMAT_DATE('%F', PARSE_DATE('%Y%m%d', MAX(partition_id)) - $N) FROM \`$P.$ds.INFORMATION_SCHEMA.PARTITIONS\` WHERE table_name='$tb' AND total_rows > 0 AND partition_id NOT IN ('__NULL__','__UNPARTITIONED__')" | tail -n1)
  if [[ ! "$col" =~ ^[a-z_]+$ || ! "$cutoff" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]]; then echo "== $T: not found or empty, skipped"; continue; fi
  if [[ "$typ" == "DATE" ]]; then lit="DATE('$cutoff')"; else lit="TIMESTAMP('$cutoff')"; fi
  echo "== $T: delete $col < $cutoff"
  bq query --nouse_legacy_sql $DRYFLAG "DELETE FROM \`$P.$ds.$tb\` WHERE $col < $lit"
done
