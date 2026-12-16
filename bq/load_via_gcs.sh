#!/usr/bin/env bash
# Bulk-loads one simulator run directory (one location) into BigQuery through Cloud Storage:
# uploads every chunk's parquets to a bucket, then loads each table with ONE wildcard load job per
# (location, table). Bucket layout (same Hive style as the old Kestra flows, plus the location):
#   gs://BUCKET/raw/<table>/location_id=<L>/year=YYYY/month=MM/day=DD/data.parquet     (day = the chunk's UTC day) BigQuery limits load jobs to 1,500 per table per day (failed ones count), so loading
# chunk by chunk (load_chunks_parallel.sh) needs 3+ days for 4 locations x 1062 chunks; this needs 14 jobs per location.
#
# Usage:  BUCKET=gs://my-staging-bucket bash bq/load_via_gcs.sh RUN_DIR
#         DRY_RUN=1 BUCKET=gs://my-staging-bucket bash bq/load_via_gcs.sh RUN_DIR     # verify + print the plan only
# Run from the repository root. Needs `gsutil` and `bq` authenticated. The bucket must be in the dataset's
# location (BigQuery requires it); the script stops if it is not.
# Env: PROJECT (default fruit-packing-plant-simulator), DATASET (default coldchain_raw), BUCKET (required),
#      JOBS (parallel table loads, default 4).
#
# Loads EVERY chunk found in RUN_DIR/raw_parquets, appending. The target tables must not already hold this
# location's rows (truncate them first, or you duplicate rows). Each load job has a deterministic id built from
# dataset, location, table and the chunks' checksums: rerunning after a success skips it, a failed job
# (atomic: it loads nothing) is retried with _rN. If you truncate a table after a successful load, use a new
# DATASET or set FORCE=1, because the old job id still says DONE.
set -euo pipefail
export PYTHONWARNINGS=ignore
PROJECT="${PROJECT:-fruit-packing-plant-simulator}"
DATASET="${DATASET:-coldchain_raw}"
BUCKET="${BUCKET:?set BUCKET=gs://your-staging-bucket}"; BUCKET="${BUCKET%/}"
JOBS="${JOBS:-4}"; FORCE="${FORCE:-0}"; DRY_RUN="${DRY_RUN:-0}"
RUN_DIR="${1:?usage: load_via_gcs.sh RUN_DIR}"
[[ -f "$RUN_DIR/run_meta.json" ]] || { echo "$RUN_DIR has no run_meta.json (not a run directory)" >&2; exit 1; }
TABLES=(telemetry batch_sensors compressor_events humidifier_events door_events crop_rotation_events
        refrigerant_rotation_events downtime_sequence_events lp_trip_events defrost_events
        inbound_orders outbound_orders inbound_pallet_history outbound_pallet_history)
SCHEMAS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/schemas"
PLAN="$(mktemp)"; STAGE="$(mktemp -d)"; trap 'rm -rf "$PLAN" "$STAGE"' EXIT

# Verify every chunk against its manifest first; write one line per table: table, job id suffix, chunk count.
python3 - "$RUN_DIR" "$SCHEMAS_DIR" "$PLAN" "${TABLES[*]}" "$STAGE" <<'PY'
import hashlib, json, sys
from pathlib import Path
import pyarrow.parquet as pq
run_dir, schemas_dir, plan, tables = Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3]), sys.argv[4].split()
stage = Path(sys.argv[5])
from datetime import datetime
SCHEMA_OF = {"inbound_orders": "orders", "outbound_orders": "orders",
             "inbound_pallet_history": "pallet_history", "outbound_pallet_history": "pallet_history"}
loc = json.loads((run_dir / "run_meta.json").read_text())["location_id"]
chunks = sorted((run_dir / "raw_parquets").glob("chunk_*"))
if not chunks: sys.exit("no chunks found")
if [c.name for c in chunks] != [f"chunk_{i:04d}" for i in range(len(chunks))]:
    sys.exit("chunk directories are not a gapless chunk_0000.. sequence")
acc = {t: hashlib.sha256() for t in tables}
for d in chunks:
    m = json.loads((d / "run_manifest.json").read_text())
    if m["location_id"] != loc: sys.exit(f"{d}: manifest location {m['location_id']} != {loc}")
    for t in tables:
        if t not in m["row_counts"]: sys.exit(f"{d}: table {t} missing from the manifest")
        f = d / f"{t}.parquet"
        if hashlib.sha256(f.read_bytes()).hexdigest() != m["sha256"][t]: sys.exit(f"{f}: checksum differs from the manifest")
        pf = pq.ParquetFile(f)
        if pf.metadata.num_rows != m["row_counts"][t]: sys.exit(f"{f}: row count differs from the manifest")
        cols = {c["name"] for c in json.loads((schemas_dir / f"{SCHEMA_OF.get(t, t)}.json").read_text())}
        extra = sorted(set(pf.schema_arrow.names) - cols)
        if extra: sys.exit(f"{f}: columns not in the BigQuery table schema: {extra}")
        acc[t].update(m["sha256"][t].encode())
        day = datetime.fromisoformat(m["start_utc"])
        link_dir = stage / t / f"location_id={loc}" / f"year={day:%Y}" / f"month={day:%m}" / f"day={day:%d}"
        if (link_dir / "data.parquet").exists(): sys.exit(f"{d}: two chunks map to the same UTC day {day:%Y-%m-%d}")
        link_dir.mkdir(parents=True, exist_ok=True)
        (link_dir / "data.parquet").symlink_to(f.resolve())
plan.write_text("".join(f"{t}\t{acc[t].hexdigest()[:12]}\t{len(chunks)}\t{loc}\n" for t in tables))
print(f"manifests ok: location {loc}, {len(chunks)} chunks, {len(tables)} tables", file=sys.stderr)
PY
LOC_ID="$(cut -f4 "$PLAN" | head -n1)"; NCHUNKS="$(cut -f3 "$PLAN" | head -n1)"
DEST="$BUCKET/raw"
echo "target: $PROJECT:$DATASET  staging: $DEST  ($NCHUNKS chunks, ${#TABLES[@]} load jobs)"
if [[ "$DRY_RUN" == "1" ]]; then cut -f1 "$PLAN"; exit 0; fi

LOCATION="$(bq --project_id="$PROJECT" show --format=prettyjson "$PROJECT:$DATASET" |
  python3 -c 'import sys, json; print(json.load(sys.stdin)["location"])')"
BUCKET_LOC="$(gsutil ls -L -b "$BUCKET" | awk -F: '/Location constraint/ {gsub(/[[:space:]]/,"",$2); print toupper($2)}')"
[[ -n "$LOCATION" && -n "$BUCKET_LOC" ]] || { echo "could not read dataset or bucket location" >&2; exit 1; }
if [[ "$LOCATION" != "$BUCKET_LOC" && "$LOCATION" != "US" && "$LOCATION" != "EU" ]] || \
   { [[ "$LOCATION" == "US" ]] && [[ "$BUCKET_LOC" != US* ]]; } || { [[ "$LOCATION" == "EU" ]] && [[ "$BUCKET_LOC" != EU* ]]; } ; then
  echo "bucket location $BUCKET_LOC does not match dataset location $LOCATION" >&2; exit 1
fi

echo "uploading parquets (checksum-compared, only changed files are sent) ..."
gsutil -m -q rsync -r "$STAGE" "$DEST"

job_state() {
  bq --project_id="$PROJECT" --location="$LOCATION" show --format=json -j "$1" 2>/dev/null |
    python3 -c '
import sys, json
try:
    s = json.load(sys.stdin)["status"]
    print("FAILED" if "errorResult" in s else ("DONE" if s["state"] == "DONE" else "RUNNING"))
except Exception:
    print("NONE")' || true
}
load_table() {
  local table="$1" sha="$2" base job state k
  base="ld_gcs_${DATASET}_loc${LOC_ID}_${table}_${sha}"; job="$base"
  if [[ "$FORCE" == "1" ]]; then job="${base}_f$(date +%s)"; else
    for k in $(seq 0 20); do
      [[ $k -gt 0 ]] && job="${base}_r$k"
      state="$(job_state "$job")"
      case "$state" in
        DONE)    echo "SKIP $table (already loaded: $job)"; return 0 ;;
        RUNNING) echo "SKIP $table (job still running: $job)"; return 0 ;;
        NONE)    break ;;
        FAILED)  continue ;;
      esac
    done
  fi
  if bq --project_id="$PROJECT" --location="$LOCATION" load --job_id="$job" --noreplace \
       --source_format=PARQUET "$DATASET.$table" "$DEST/$table/location_id=$LOC_ID/*" >/dev/null 2>"$PLAN.$table.err"; then
    echo "LOAD $table ($NCHUNKS chunks)"
  else
    echo "FAIL $table: $(tail -n 2 "$PLAN.$table.err" | tr '\n' ' ')" >&2; rm -f "$PLAN.$table.err"; return 1
  fi
  rm -f "$PLAN.$table.err"
}
export PROJECT DATASET LOCATION DEST LOC_ID NCHUNKS FORCE PLAN
export -f job_state load_table
fail=0
while IFS=$'\t' read -r table sha _n _loc; do
  while (( $(jobs -rp | wc -l) >= JOBS )); do wait -n || fail=1; done
  load_table "$table" "$sha" &
done < "$PLAN"
for p in $(jobs -rp); do wait "$p" || fail=1; done
[[ "$fail" -eq 0 ]] || { echo "some loads failed: fix the cause and rerun the same command (loaded tables are skipped)" >&2; exit 1; }
echo "location $LOC_ID done"
