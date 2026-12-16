select
    raw_telemetry_rows,
    n_locations,
    first_reading_date_utc,
    last_reading_date_utc,
    days_of_data
from `fruit-packing-plant-simulator.coldchain_dev.rpt_pipeline_stats`
