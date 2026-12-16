select
    site_name as location,
    location_id,
    cast(batch_id as string) as batch_id,
    fruit_name,
    -- reading_hour_utc,
    reading_date_utc as date_utc,
    -- reading_hour_local,
    -- reading_date_local,
    -- arrival_ts,
    hours_since_arrival,
    setpoint_c,
    -- tolerance_c,
    -- n_readings,
    -- n_pulp_real_readings,
    avg_pulp_temp_c,
    -- min_pulp_temp_c,
    -- max_pulp_temp_c,
    -- avg_pulp_minus_setpoint_c,
    -- avg_mass_kg,
    avg_room_temp_c
    -- avg_room_rh_frac,
    -- avg_co2_ppm,
    -- avg_o2_pct
    -- avg_return_air_temp_c,
    -- avg_supply_air_temp_c
from `fruit-packing-plant-simulator.coldchain_dev.agg_batch_conditions_hourly`
left join (select location_id, site_name from `fruit-packing-plant-simulator.coldchain_dev.dim_geographic_details`) using (location_id)
-- The 1-in-20 batch sample was removed: the table is ~770k rows / 16k batches, and only the columns above are shipped.
-- where mod(
--     abs(farm_fingerprint(concat(cast(location_id as string), '-', cast(batch_id as string)))),
--     20
-- ) = 0
