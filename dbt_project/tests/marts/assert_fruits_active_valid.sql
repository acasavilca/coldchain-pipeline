select
    h.location_id,
    h.reading_hour_utc,
    h.total_reading_count_per_hour,
    f.fruit_type_code,
    f.fruit_name,
    f.reading_count
from {{ ref('fct_room_conditions_hourly') }} as h
cross join unnest(h.fruits_active) as f
left join {{ ref('dim_crop_variety') }} as dim
    on f.fruit_type_code = dim.fruit_type_code
qualify
    sum(f.reading_count) over (partition by h.location_id, h.reading_hour_utc) != h.total_reading_count_per_hour
    or dim.fruit_type_code is null
