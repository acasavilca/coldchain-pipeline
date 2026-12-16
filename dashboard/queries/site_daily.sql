-- One row per site per UTC day: weather, COP, temperature control and evaporator airflow.
-- Airflow figures use only hours with no defrost and no downtime (fan running normally).
with h as (
    select
        r.location_id,
        g.site_name,
        g.elevation_m,
        r.reading_date_utc,
        r.primary_fruit_name,
        r.pct_time_in_temp_spec,
        r.avg_ambient_temp_c,
        c.q_cooling_estimated_w,
        c.compressor_power_w,
        r.pct_time_defrost = 0 and r.pct_time_temp_downtime = 0 as is_normal_running,
        r.avg_evap_air_velocity_m_s / e.evap_rated_face_velocity_m_s as coil_airflow_factor,
        r.avg_ambient_pressure_pa / (287.05 * (r.avg_t_room_c + 273.15)) as air_density_kg_m3,
        r.avg_evap_air_velocity_m_s * e.evap_frontal_area_m2
            * r.avg_ambient_pressure_pa / (287.05 * (r.avg_t_room_c + 273.15)) as evap_air_mass_flow_kg_s
    from `fruit-packing-plant-simulator.coldchain_dev.agg_room_conditions_hourly` as r
    inner join `fruit-packing-plant-simulator.coldchain_dev.agg_compressor_performance_hourly` as c
        on r.location_id = c.location_id
        and r.reading_hour_utc = c.reading_hour_utc
    left join `fruit-packing-plant-simulator.coldchain_dev.dim_equipment_design` as e
        on r.location_id = e.location_id
    left join `fruit-packing-plant-simulator.coldchain_dev.dim_geographic_details` as g
        on r.location_id = g.location_id
)

select
    site_name as location,
    location_id,
    concat(site_name, ' (', format('%d', cast(elevation_m as int64)), ' masl)') as location_elev,
    reading_date_utc,
    format_date('%b %d, %Y', reading_date_utc) as reading_date_label,
    approx_top_count(primary_fruit_name, 1)[offset(0)].value as primary_fruit_name,
    avg(pct_time_in_temp_spec) as pct_time_in_temp_spec,
    avg(avg_ambient_temp_c) as t_ambient_c,
    sum(q_cooling_estimated_w) / nullif(sum(compressor_power_w), 0) as cop,
    avg(if(is_normal_running, coil_airflow_factor, null)) as coil_airflow_factor,
    avg(air_density_kg_m3) as air_density_kg_m3,
    avg(if(is_normal_running, evap_air_mass_flow_kg_s, null)) as evap_air_mass_flow_kg_s
from h
group by location_id, site_name, elevation_m, reading_date_utc
order by location_id, reading_date_utc
