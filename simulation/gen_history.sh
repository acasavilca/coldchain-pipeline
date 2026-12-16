#!/usr/bin/env bash
# Regenerate the full history per location with the same seed/fruit/refrigerant/start/end as the OLD runs.
# Usage (from simulation/):  ./gen_history.sh OLD_RUNS_DIR ["1 2 3 4"] [SNAPSHOT_EVERY_N_CHUNKS]
# Safe to re-run: if runs/location_N/state.npz exists, run.py resumes from it.
set -u
cd "$(dirname "$0")"
OLD="$(realpath "$1")"; LOCS="${2:-1 2 3 4}"; SNAP_EVERY="${3:-30}"
mkdir -p logs

gen_one() {
  loc=$1
  RUN="runs/location_$loc"
  last=$(ls -d "$OLD/location_$loc"/raw_parquets/chunk_* 2>/dev/null | sort | tail -1)
  [ -z "$last" ] && { echo "L$loc: no old chunks found in $OLD"; return 1; }
  read -r seed fruit refrig start_local end_ms < <(python - "$OLD/location_$loc/run_meta.json" "$last/run_manifest.json" "$loc" <<'PY'
import json, sys
from datetime import datetime
from zoneinfo import ZoneInfo
sys.path.insert(0, ".")
from time_calendar import get_iana_timezone
meta, man, loc = json.load(open(sys.argv[1])), json.load(open(sys.argv[2])), sys.argv[3]
cfg = json.load(open("configs/facility_runtime_config.json"))["facility_location"]["locations"][loc]
tz = ZoneInfo(get_iana_timezone(cfg["latitude"], cfg["longitude"]))
start_local = datetime.fromisoformat(meta["start_utc"]).astimezone(tz).replace(tzinfo=None).isoformat(timespec="seconds")
print(meta["rng_seed"], meta["fruit"], meta["refrigerant"], start_local, man["end_epoch_ms"])
PY
)
  echo "L$loc: seed=$seed fruit=$fruit refrigerant=$refrig start(local)=$start_local target_end_ms=$end_ms"
  while true; do
    if [ -f "$RUN/state.npz" ]; then cold=(); else cold=(--seed "$seed" --start-date "$start_local" --fruit "$fruit" --refrigerant "$refrig"); fi
    python run.py --location "$loc" ${cold[@]+"${cold[@]}"} --days 1 --no-run-outputs || { echo "L$loc: FAILED"; return 1; }
    read -r cur idx < <(python - "$RUN" <<'PY'
import glob, json, sys
f = sorted(glob.glob(sys.argv[1] + "/raw_parquets/chunk_*/run_manifest.json"))[-1]
m = json.load(open(f)); print(m["end_epoch_ms"], m["chunk_index"])
PY
)
    if (( idx > 0 && idx % SNAP_EVERY == 0 )); then
      d="$RUN/state_snapshots/after_chunk_$(printf %04d "$idx")"; mkdir -p "$d"
      cp "$RUN/state.npz" "$RUN/rng_state.json" "$d"/
    fi
    (( cur >= end_ms )) && break
  done
  echo "L$loc: DONE at chunk $idx"
}

for loc in $LOCS; do gen_one "$loc" > "logs/gen_L${loc}.log" 2>&1 & done
wait
