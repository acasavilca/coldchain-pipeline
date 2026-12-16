with days as (
    select
        site_name as location,
        location_id,
        reading_date_local,
        date(timestamp(reading_date_local, iana_timezone)) as reading_date_utc,
        logical_or(is_refrigerant_transition_hour) as is_transition_day,
        array_agg(primary_refrigerant_name order by reading_hour_utc asc limit 1)[offset(0)] as range_start,
        array_agg(primary_refrigerant_name order by reading_hour_utc desc limit 1)[offset(0)] as range_end
    from `fruit-packing-plant-simulator.coldchain_dev.agg_room_conditions_hourly`
    left join (select location_id, site_name from `fruit-packing-plant-simulator.coldchain_dev.dim_geographic_details`) using (location_id)
    group by location_id, site_name, reading_date_local, iana_timezone
    having count(*) = timestamp_diff(
        timestamp(date_add(reading_date_local, interval 1 day), iana_timezone),
        timestamp(reading_date_local, iana_timezone),
        hour
    )
)

select
    reading_date_utc,
    reading_date_local,
    location,
    location_id,
    concat(range_start, ' → ', range_end) as rotation_label
from days
where is_transition_day = true
