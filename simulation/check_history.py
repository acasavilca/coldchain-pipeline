import glob, json, sys
import pandas as pd

RUNS = sys.argv[1] if len(sys.argv) > 1 else "runs"
LOW = 15  # a healthy day has roughly 40-65 compressor ON events

for L in (1, 2, 3, 4):
    files = sorted(glob.glob(f"{RUNS}/location_{L}/raw_parquets/chunk_*/compressor_events.parquet"))
    if not files:
        continue
    df = pd.concat(pd.read_parquet(f, columns=["timestamp_ms", "is_active"]) for f in files)
    df["day"] = pd.to_datetime(df.timestamp_ms, unit="ms").dt.normalize()
    days = pd.date_range(df.day.min(), df.day.max())
    on = df[df.is_active].groupby("day").size().reindex(days, fill_value=0)

    sch = json.load(open(f"configs/downtime_schedule_location_{L}.json"))
    expected = set()
    for w in sch["downtime_schedule"]:
        s, e = pd.Timestamp(w["start"]).normalize(), pd.Timestamp(w["end"]).normalize()
        expected.update(pd.date_range(s - pd.Timedelta(days=1), e + pd.Timedelta(days=2)))
    for key in ("crop_rotation_dates", "refrigerant_rotation_dates"):
        for t in sch.get(key, []):
            d = pd.Timestamp(t).normalize()
            expected.update(pd.date_range(d - pd.Timedelta(days=1), d + pd.Timedelta(days=2)))

    low = on[on < LOW]
    unexplained = [d for d in low.index if d not in expected]
    print(f"L{L}: {len(days)} days | median ON/day {int(on.median())} | "
          f"{len(low)} low days (<{LOW} ON) | {len(unexplained)} low days NOT near a scheduled window")
    for d in unexplained[:15]:
        print("   ", d.date(), "ON events:", int(on[d]))
