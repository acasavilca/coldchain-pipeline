select
    r.reading_hour_utc,
    r.reading_date_utc,
    r.reading_hour_local,
    r.reading_date_local,
    format_datetime('%b %d, %H:%M', r.reading_hour_local) as reading_hour_label,
    case div(extract(hour from r.reading_hour_local), 4)
      when 0 then 'Night'
      when 1 then 'Dawn'
      when 2 then 'Morning'
      when 3 then 'Afternoon'
      when 4 then 'Dusk'
      else 'Evening'
    end as time_of_day,
    g.site_name as location,
    r.location_id,
    r.region,
    r.country_name,
    r.iana_timezone,
    r.is_fruit_transition_hour,
    r.is_refrigerant_transition_hour,
    r.pct_time_in_temp_spec,
    r.primary_fruit_name,
    c.refrigeration_target_t_setpoint_c as setpoint_c,
    r.avg_t_room_c,
    r.avg_ambient_temp_c,
    r.avg_ambient_rh_frac * 100.0 as avg_ambient_rh_pct,
    r.compressor_energy_kwh,
    r.pct_time_compressor_on,
    r.total_temperature_excursion_duration_sec,
    r.temperature_excursion_duration_sec_defrost,
    r.temperature_excursion_duration_sec_door,
    r.temperature_excursion_duration_sec_low_p_trip,
    r.temperature_excursion_duration_sec_downtime,
    r.temperature_excursion_duration_sec_indeterminate,
    r.temperature_excursion_duration_sec_other,
    g.elevation_m,
    r.avg_evap_air_velocity_m_s,
    r.avg_ambient_pressure_pa,
    r.pct_time_defrost,
    r.pct_time_temp_downtime,
    -- coil airflow factor: measured face velocity / rated face velocity (1.0 = clean coil, fan at full speed)
    r.avg_evap_air_velocity_m_s / e.evap_rated_face_velocity_m_s as coil_airflow_factor,
    -- evaporator airflow: measured face velocity x coil frontal area (rated airflow / rated face velocity)
    r.avg_evap_air_velocity_m_s * e.evap_frontal_area_m2 as evap_airflow_m3_s,
    -- dry-air density at site pressure and room temperature (ideal gas, R = 287.05 J/kg/K)
    r.avg_ambient_pressure_pa / (287.05 * (r.avg_t_room_c + 273.15)) as air_density_kg_m3,
    r.avg_evap_air_velocity_m_s * e.evap_frontal_area_m2
        * r.avg_ambient_pressure_pa / (287.05 * (r.avg_t_room_c + 273.15)) as evap_air_mass_flow_kg_s
from `fruit-packing-plant-simulator.coldchain_dev.agg_room_conditions_hourly` as r
left join `fruit-packing-plant-simulator.coldchain_dev.dim_crop_variety` as c
    on r.primary_fruit_type_code = c.fruit_type_code
left join `fruit-packing-plant-simulator.coldchain_dev.dim_geographic_details` as g
    on r.location_id = g.location_id
left join `fruit-packing-plant-simulator.coldchain_dev.dim_equipment_design` as e
    on r.location_id = e.location_id
order by r.location_id, r.reading_hour_utc
