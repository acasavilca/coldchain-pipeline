with hours as (
    select
        reading_hour_utc,
        reading_date_utc,
        reading_hour_local,
        location_id,
        is_refrigerant_transition_hour,
        -- Neighbouring hours hold only the old / new value, so lag and lead give the rotation direction.
        lag(primary_refrigerant_name) over w as previous_value,
        lead(primary_refrigerant_name) over w as next_value
    from `fruit-packing-plant-simulator.coldchain_dev.agg_room_conditions_hourly`
    window w as (partition by location_id order by reading_hour_utc)
)

select
    reading_hour_utc,
    reading_date_utc,
    reading_hour_local,
    site_name as location,
    location_id,
    concat(coalesce(previous_value, '?'), ' → ', coalesce(next_value, '?')) as rotation_label
from hours
left join (select location_id, site_name from `fruit-packing-plant-simulator.coldchain_dev.dim_geographic_details`) using (location_id)
where is_refrigerant_transition_hour = true
