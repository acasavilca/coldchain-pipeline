select
    site_name as location,
    location_id,
    reading_date_local,
    date(timestamp(reading_date_local, iana_timezone)) as reading_date_utc,
    sum(compressor_energy_kwh) as energy_kwh,
    avg(pct_time_compressor_on) as duty_cycle_pct,
    logical_or(is_fruit_transition_hour) as is_fruit_transition_day,
    logical_or(is_refrigerant_transition_hour) as is_refrigerant_transition_day
from `fruit-packing-plant-simulator.coldchain_dev.agg_room_conditions_hourly`
left join (select location_id, site_name from `fruit-packing-plant-simulator.coldchain_dev.dim_geographic_details`) using (location_id)
group by location_id, site_name, reading_date_local, iana_timezone
having count(*) = timestamp_diff(
    timestamp(date_add(reading_date_local, interval 1 day), iana_timezone),
    timestamp(reading_date_local, iana_timezone),
    hour
)
