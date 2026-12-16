import glob, pandas as pd
for path in ("/tmp/l1_test","/mnt/data/shared/l1_bug"):
    df = pd.concat(pd.read_parquet(f) for f in sorted(glob.glob(f"{path}/raw_parquets/chunk_*/compressor_events.parquet")))
    df["day"] = pd.to_datetime(df.timestamp_ms, unit="ms").dt.date
    print(path, "compressor ON events per UTC day:"); print(df[df.is_active].groupby("day").size().to_string()); print()
