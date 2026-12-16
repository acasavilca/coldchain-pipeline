# bq/

Helpers for loading the simulator's raw parquet output into BigQuery (dataset `coldchain_raw`),
which is what `dbt_project` reads. They need the `bq` CLI, authenticated for the target project.
Project and dataset default to `fruit-packing-plant-simulator` / `coldchain_raw`; override with the
`PROJECT` and `DATASET` environment variables.

```bash
bash bq/create_tables.sh          # once: dataset + 15 partitioned/clustered tables (idempotent)
bash bq/load_chunks.sh simulation/runs/location_1 0 3   # append chunks 0..3 of location 1
bash bq/load_chunks.sh --weather 1                     # replace location 1's rows in weather_data
```

Each simulator run directory holds one location (`simulation/runs/location_<id>/`), so the loader
takes the run directory. Before loading anything it checks every requested chunk against its
`run_manifest.json` (row counts and file checksums) and that the manifest's location matches the run
directory; if one chunk fails, nothing is loaded. `--weather ID` deletes that location's weather rows
and appends the new file, so other locations' weather is untouched.

`schemas/` holds one BigQuery schema per table (orders and pallet history are shared by their
inbound/outbound tables). They must match `simulation/schemas/table_schemas.json` plus the
`event_timestamp` and `loaded_at` columns the pipeline adds, so update both together when a raw
table changes.

`create_tables.sh` never alters or recreates existing tables (`bq mk --force` skips them). After a
schema change (for example the `switch_reason` column on `compressor_events`), either add the column in
place, `ALTER TABLE <dataset>.compressor_events ADD COLUMN switch_reason INT64`, or drop the table and
rerun `bash bq/create_tables.sh`, then reload your chunks. To keep an existing dataset untouched, point
`DATASET` at a new one: create it first with `bq mk --dataset --location=<same as the other datasets>
<project>:<dataset>`, then run the two scripts with `DATASET=<dataset>`.

## Backfill and retention

```bash
bash bq/run_backfill.sh             # dbt in 15-day batches over the intermediate chain; resumes from logs/backfill_next_start.txt
START=2024-01-16 END=2026-11-28 bash bq/run_backfill.sh   # force a window
DRY=1 bash bq/trim_retention.sh     # print what the retention trim would delete
bash bq/trim_retention.sh           # delete day-partitions older than latest - KEEP_DAYS (default 14)
```
