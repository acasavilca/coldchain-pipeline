select
    reading_hour_utc,
    reading_date_utc,
    reading_hour_local,
    format_datetime('%b %d, %H:%M', reading_hour_local) as reading_hour_label,
    case div(extract(hour from reading_hour_local), 4)
      when 0 then 'Night'
      when 1 then 'Dawn'
      when 2 then 'Morning'
      when 3 then 'Afternoon'
      when 4 then 'Dusk'
      else 'Evening'
    end as time_of_day,
    site_name as location,
    location_id,
    region,
    country_name,
    iana_timezone,
    t_evap_c,
    t_cond_c,
    q_cooling_estimated_kw,
    compressor_power_kw,
    compressor_energy_kwh,
    cop,
    cooling_per_kg_kj,
    work_per_kg_kj,
    t_room_c,
    t_ambient_c,
    primary_refrigerant_name,
    primary_fruit_name,
    primary_fruit_label,
    is_refrigerant_transition_hour,
    is_fruit_transition_hour
from `fruit-packing-plant-simulator.coldchain_dev.rpt_compressor_envelope_hourly`
left join (select location_id, site_name from `fruit-packing-plant-simulator.coldchain_dev.dim_geographic_details`) using (location_id)
order by location_id, reading_hour_utc
