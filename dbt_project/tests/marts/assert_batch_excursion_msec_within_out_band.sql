-- above_heat / below_chill / below_freeze are subsets of the out-of-band time,
-- and below_freeze is a subset of below_chill (freezing threshold < chilling threshold).
select
    location_id,
    batch_id
from {{ ref('fct_batch_conditions') }}
where
    (above_heat_msec + below_chill_msec) > out_band_msec
    or (above_heat_msec + below_freeze_msec) > out_band_msec
    or below_freeze_msec > below_chill_msec
