with dwell as (
    select
        location_id,
        batch_id,
        safe_divide(
            sum(pallet_dwell_time_hours * dispatched_net_fruit_mass_est_kg),
            sum(dispatched_net_fruit_mass_est_kg)
        ) as mean_dwell_hours
    from `fruit-packing-plant-simulator.coldchain_dev.fct_pallet_movements`
    group by 1, 2
)

select
    geo.site_name as location,
    b.location_id,
    b.batch_id,
    b.fruit_name,
    b.arrival_ts as arrival_ts_utc,
    b.arrival_date_utc as date_utc,
    b.arrival_local_dt as arrival_ts_local,
    date(b.arrival_local_dt) as arrival_date_local,
    b.incoming_pulp_temperature_c,
    b.time_to_band_sec,
    b.mean_temp,
    b.max_temp,
    c.refrigeration_target_t_setpoint_c as setpoint_c,
    c.pulp_target_tolerance_c as band_upper_c,
    -c.pulp_target_tolerance_c as band_lower_c,
    b.incoming_pulp_temperature_c - c.refrigeration_target_t_setpoint_c as incoming_minus_setpoint_c,
    b.max_temp - c.refrigeration_target_t_setpoint_c as peak_minus_setpoint_c,
    -- Mean pulp temperature in units of the fruit's tolerance (0 = setpoint, +/-1 = band edge), binned to 0.25 for a histogram.
    round(safe_divide(b.mean_temp - c.refrigeration_target_t_setpoint_c, c.pulp_target_tolerance_c) * 4) / 4 as mean_dev_bin,
    -- Same values as incoming_minus_setpoint_c, under a second name so the dashboard can draw the no-change diagonal.
    b.incoming_pulp_temperature_c - c.refrigeration_target_t_setpoint_c as no_change_c,
    -- Pulp time accounting. in_band_msec + out_band_msec + unknown_msec spans first to last pulp reading.
    -- Intervals between readings are booked to the earlier reading's state; gaps beyond the trust window go to unknown_msec.
    b.in_band_msec,
    b.out_band_msec,
    b.unknown_msec,
    safe_divide(b.in_band_msec, b.in_band_msec + b.out_band_msec) * 100.0 as pct_time_in_band,
    b.is_batch_closed_out,
    b.has_spoilage_dump,
    b.spoiled_net_fruit_mass_est_kg,
    b.spoiled_pct_of_arrival,
    if(b.is_batch_closed_out, d.mean_dwell_hours, null) as mean_dwell_hours,
    if(
        b.is_batch_closed_out,
        safe_divide(b.batch_total_net_mass_loss_est_kg, b.arrival_net_fruit_mass_est_kg) * 100,
        null
    ) as loss_pct,
    coalesce(c.chilling_injury_threshold_c, c.freezing_injury_threshold_c) as low_temp_injury_threshold_c,
    if(b.chill_threshold_applicable, 'chilling', 'freezing') as low_temp_injury_type,
    if(b.chill_threshold_applicable, b.below_chill_msec, b.below_freeze_msec) as below_low_temp_msec,
    safe_divide(if(b.chill_threshold_applicable, b.below_chill_msec, b.below_freeze_msec), b.in_band_msec + b.out_band_msec) * 100.0 as pct_time_below_low_temp,
    c.heat_risk_threshold_c,
    b.above_heat_msec,
    safe_divide(b.above_heat_msec, b.in_band_msec + b.out_band_msec) * 100.0 as pct_time_above_heat
from `fruit-packing-plant-simulator.coldchain_dev.fct_batch_conditions` as b
left join dwell as d
    on
        b.location_id = d.location_id
        and b.batch_id = d.batch_id
left join `fruit-packing-plant-simulator.coldchain_dev.dim_crop_variety` as c
    on b.fruit_type_code = c.fruit_type_code
left join (select location_id, site_name from `fruit-packing-plant-simulator.coldchain_dev.dim_geographic_details`) as geo
    on b.location_id = geo.location_id
