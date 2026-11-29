select
    location_id,
    batch_id
from {{ ref('fct_batch_conditions') }}
where
    (in_band_msec + out_band_msec + unknown_msec) != timestamp_diff(
        last_temp_reading_ts,
        first_temp_reading_ts,
        millisecond
    )
