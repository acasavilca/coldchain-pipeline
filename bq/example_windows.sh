#!/usr/bin/env bash
# Candidate example windows for the site-comparison charts: per site, fruit mix, coil factor, density, air mass flow, COP, ambient, time in spec.
cd ~/projects/coldchain-pipeline
P=fruit-packing-plant-simulator.coldchain_dev
bq query --use_legacy_sql=false --format=pretty --max_rows=100 "
with h as (
  select case when r.reading_date_utc between '2026-05-24' and '2026-07-19' then 'A winter May24-Jul19'
              when r.reading_date_utc between '2026-01-18' and '2026-02-01' then 'B summer Jan18-Feb01' end win,
    r.location_id, r.primary_fruit_name, r.pct_time_in_temp_spec, r.avg_ambient_temp_c, r.avg_ambient_rh_frac,
    c.q_cooling_estimated_w, c.compressor_power_w,
    r.pct_time_defrost = 0 and r.pct_time_temp_downtime = 0 normal,
    r.avg_evap_air_velocity_m_s / e.evap_rated_face_velocity_m_s factor,
    r.avg_ambient_pressure_pa / (287.05 * (r.avg_t_room_c + 273.15)) rho,
    r.avg_evap_air_velocity_m_s * e.evap_frontal_area_m2 * r.avg_ambient_pressure_pa / (287.05 * (r.avg_t_room_c + 273.15)) mdot
  from \`$P.agg_room_conditions_hourly\` r
  join \`$P.agg_compressor_performance_hourly\` c on r.location_id = c.location_id and r.reading_hour_utc = c.reading_hour_utc
  left join \`$P.dim_equipment_design\` e on r.location_id = e.location_id
  where r.reading_date_utc between '2026-05-24' and '2026-07-19' or r.reading_date_utc between '2026-01-18' and '2026-02-01')
select win, location_id loc,
  round(100 * countif(primary_fruit_name = 'Avocado') / count(*), 0) avocado_pct,
  round(avg(if(normal, factor, null)), 3) coil_factor, round(avg(rho), 3) rho,
  round(avg(if(normal, mdot, null)), 2) mdot_kg_s,
  round(sum(q_cooling_estimated_w) / sum(compressor_power_w), 2) cop,
  round(avg(avg_ambient_temp_c), 1) t_amb, round(100 * avg(avg_ambient_rh_frac), 0) rh_amb,
  round(avg(pct_time_in_temp_spec), 1) in_spec
from h group by 1, 2 order by 1, 2" > logs/example_windows.txt 2>&1
cat logs/example_windows.txt
