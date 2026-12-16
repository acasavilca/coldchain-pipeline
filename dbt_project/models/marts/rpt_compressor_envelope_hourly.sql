{{ config(materialized='table') }}

select
    c.location_id,
    c.reading_hour_utc,
    c.reading_date_utc,
    c.reading_hour_local,
    r.reading_date_local,
    r.region,
    r.country_name,
    r.iana_timezone,
    c.t_evap_c,
    c.t_cond_c,
    c.p_suction_line_bar,
    c.p_liquid_line_bar,
    c.h1_suction_kj_kg,
    c.h2a_discharge_kj_kg,
    c.h4_liquid_kj_kg,
    c.h1_suction_kj_kg - c.h4_liquid_kj_kg as cooling_per_kg_kj,
    c.h2a_discharge_kj_kg - c.h1_suction_kj_kg as work_per_kg_kj,
    c.q_cooling_estimated_w / 1000.0 as q_cooling_estimated_kw,
    c.compressor_power_w / 1000.0 as compressor_power_kw,
    c.cop,
    c.cop_carnot,
    c.second_law_efficiency,
    r.avg_t_room_c as t_room_c,
    r.avg_ambient_temp_c as t_ambient_c,
    r.compressor_energy_kwh,
    r.pct_power_known,
    r.primary_refrigerant_name,
    r.primary_fruit_name,
    concat(r.primary_fruit_name, ' (SP ', format('%.1f', crop.refrigeration_target_t_setpoint_c), ' °C)') as primary_fruit_label,
    r.is_refrigerant_transition_hour,
    r.is_fruit_transition_hour
from {{ ref('agg_compressor_performance_hourly') }} as c
inner join {{ ref('agg_room_conditions_hourly') }} as r
    on
        c.location_id = r.location_id
        and c.reading_hour_utc = r.reading_hour_utc
left join {{ ref('dim_crop_variety') }} as crop
    on r.primary_fruit_type_code = crop.fruit_type_code
