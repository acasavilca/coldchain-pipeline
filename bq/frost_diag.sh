#!/usr/bin/env bash
# Frost check: coil air velocity vs hours since the last defrost (normal running minutes only), plus coil temp, dew point, room RH, door and compressor time.
cd ~/projects/coldchain-pipeline
T='`fruit-packing-plant-simulator.coldchain_dev.fct_room_conditions_minutely`'
W="(reading_date_utc between '2026-08-15' and '2026-09-30' or reading_date_utc between '2026-02-01' and '2026-02-28')"
WIN="case when reading_date_utc between '2026-08-15' and '2026-09-30' then 'AugSep' else 'Feb' end"
bq query --use_legacy_sql=false --format=pretty --max_rows=200 "
with m as (
  select location_id, reading_minute_utc, $WIN win, n_defrost, n_downtime,
    safe_divide(sum_evap_air_velocity_m_s, n_evap_air_velocity_m_s) v,
    safe_divide(sum_t_coil_evap_c, n_t_coil_evap_c) t_coil,
    safe_divide(sum_t_dew_point_air_c, n_t_dew_point_air_c) t_dew,
    safe_divide(sum_rh_room_frac, n_rh_room_frac) rh,
    safe_divide(n_any_door_open, n_rows) door, safe_divide(n_compressor_on, n_rows) comp
  from $T where $W),
s as (select *, last_value(if(n_defrost > 0, reading_minute_utc, null) ignore nulls)
        over (partition by location_id, win order by reading_minute_utc rows between unbounded preceding and current row) last_def from m)
select win, location_id loc, div(timestamp_diff(reading_minute_utc, last_def, minute), 60) h_since_defrost,
  round(avg(v), 2) v_m_s, round(avg(t_coil), 2) t_coil_c, round(avg(t_dew), 2) t_dew_c, round(avg(rh) * 100, 1) rh_room_pct,
  round(avg(door) * 100, 1) door_pct, round(avg(comp) * 100, 1) comp_on_pct, count(*) minutes
from s where n_defrost = 0 and n_downtime = 0 and last_def is not null
group by 1, 2, 3 having h_since_defrost < 6 order by 1, 2, 3" > logs/frost_diag.txt 2>&1
cat logs/frost_diag.txt
