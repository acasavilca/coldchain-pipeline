-- min <= mean <= max, with a float tolerance for the merged running mean
select
    location_id,
    batch_id,
    min_temp,
    mean_temp,
    max_temp
from {{ ref('fct_batch_conditions') }}
where
    min_temp > mean_temp + 1e-9
    or mean_temp > max_temp + 1e-9
