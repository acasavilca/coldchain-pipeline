{{ config(
    materialized='incremental',
    incremental_strategy='insert_overwrite',
    partition_by={
      'field': 'state_day',
      'data_type': 'date',
      'granularity': 'day'
    },
    cluster_by=['location_id', 'batch_id']
) }}

{% set gap_limit_msec = (get_max_polling_interval_ms(var('batch_sensor_tags')) * var('sensor_gap_fill_multiplier')) | int %}

{% if is_incremental() and execute %}
    {% set watermark = ingest_watermark(this, 'state_day', hours=6, ts_type='date') %}
    {% set lower_bound_sql %}
        select cast(timestamp(date(min(quantized_event_ts))) as string) as min_ts
        from {{ ref('int_batch_sensors_with_room_conditions') }}
        where ingested_at >= timestamp('{{ watermark }}')
    {% endset %}
    {% set b = run_query(lower_bound_sql) %}
    {% set min_ts = b.columns[0].values()[0] %}
    {% if min_ts is none %}
        {% set min_ts = '2100-01-01 00:00:00+00:00' %}
    {% endif %}
    {% if var('min_ts_override', none) %}
        {% set min_ts = var('min_ts_override') %}
    {% endif %}
{% endif %}

with fruit_parameters as (
    select
        fruit_type_code,
        refrigeration_target_t_setpoint_c as setpoint,
        pulp_target_tolerance_c as tolerance,
        chilling_injury_threshold_c as chilling,
        freezing_injury_threshold_c as freezing,
        heat_risk_threshold_c as heat
    from {{ ref('dim_crop_variety') }}
),

pallet_history as (
    select
        location_id,
        batch_id,
        fruit_type_code
    from {{ ref('int_pallet_history_enriched') }}
    where dispatch_sequence_num = 1
),

source_slice as (
    select
        t.location_id,
        t.batch_id,
        t.pallet_slot,
        t.ingested_at,
        t.quantized_event_ts as ts,
        t.t_pulp_c,
        t.mass_kg,
        t.t_pulp_c_fill_status,
        t.mass_kg_fill_status,
        h.fruit_type_code,
        p.setpoint,
        -- t_room_c,
        -- rh_room_frac,
        -- co2_ppm,
        -- o2_pct,
        -- t_room_air_return_c,
        -- t_room_air_supply_c,
        -- t.*,
        -- p.* except (fruit_type_code),
        -- h.fruit_type_code,
        -- least(t.gap_msec, {{ gap_limit_msec }}) as credited,
        -- (t.gap_msec - least(t.gap_msec, {{ gap_limit_msec }})) as unknown_msec,
        -- abs(t.prev_t_pulp_c - p.setpoint) <= tolerance as in_band,
        -- t.prev_t_pulp_c > p.heat as above_heat,
        -- coalesce(t.prev_t_pulp_c < p.chilling, false) as below_chill,
        -- coalesce(t.prev_t_pulp_c < p.freezing, false) as below_freeze
    from {{ ref('int_batch_sensors_with_room_conditions') }} as t
    inner join pallet_history as h
        on
            t.location_id = h.location_id
            and t.batch_id = h.batch_id
    inner join fruit_parameters as p
        on h.fruit_type_code = p.fruit_type_code
    {% if is_incremental() %}
        where t.quantized_event_ts >= timestamp('{{ min_ts }}')
    {% endif %}
),

daily_source as (
    select
        location_id,
        batch_id,
        date(ts) as state_day,
        any_value(pallet_slot) as pallet_slot,
        any_value(fruit_type_code) as fruit_type_code,
        any_value(setpoint) as setpoint,
        -- min(ts) as first_reading_ts,
        max(ingested_at) as ingested_at
    from source_slice
    where
        t_pulp_c_fill_status = 'real'
        or mass_kg_fill_status = 'real'
    group by 1, 2, 3
),

seed_rows as (
    {% if is_incremental() %}
        select
            location_id,
            batch_id,
            pallet_slot,
            fruit_type_code,
            ingested_at,
            first_temp_reading_ts,
            first_in_band_ts,
            max_temp,
            min_temp,
            n_temp,
            mean_temp,
            m2_temp,
            in_band_msec,
            out_band_msec,
            above_heat_msec,
            below_chill_msec,
            below_freeze_msec,
            unknown_msec,
            first_mass,
            last_mass,
            last_temp_reading_ts,
            last_temp
        from {{ this }}
        where state_day < date(timestamp('{{ min_ts }}'))
        qualify row_number() over (partition by location_id, batch_id order by state_day desc) = 1
    {% else %}
        select
            location_id,
            batch_id,
            pallet_slot,
            fruit_type_code,
            ingested_at,
            cast(null as timestamp) as first_temp_reading_ts,
            cast(null as timestamp) as first_in_band_ts,
            cast(null as float64) as max_temp,
            cast(null as float64) as min_temp,
            cast(null as int64)   as n_temp,
            cast(null as float64) as mean_temp,
            cast(null as float64) as m2_temp,
            cast(null as int64)   as in_band_msec,
            cast(null as int64)   as out_band_msec,
            cast(null as int64)   as above_heat_msec,
            cast(null as int64)   as below_chill_msec,
            cast(null as int64)   as below_freeze_msec,
            cast(null as int64)   as unknown_msec,
            cast(null as float64) as first_mass,
            cast(null as float64) as last_mass,
            cast(null as timestamp) as last_temp_reading_ts,
            cast(null as float64) as last_temp
        from source_slice
        where false
    {% endif %}
),

temperature_series as (
    select
        location_id,
        batch_id,
        pallet_slot,
        fruit_type_code,
        ingested_at,
        ts,
        t_pulp_c,
        t_pulp_c_fill_status,
        -- setpoint,
        -- tolerance,
        -- chilling,
        -- freezing,
        -- heat,
        false as is_seed
    from source_slice
    where t_pulp_c_fill_status = 'real'

    union all

    select
        location_id,
        batch_id,
        pallet_slot,
        fruit_type_code,
        ingested_at,
        last_temp_reading_ts as ts,
        last_temp as t_pulp_c,
        cast(null as string) as t_pulp_c_fill_status,
        -- cast(null as float64) as setpoint,
        -- cast(null as float64) as tolerance,
        -- cast(null as float64) as chilling,
        -- cast(null as float64) as freezing,
        -- cast(null as float64) as heat,
        true as is_seed
    from seed_rows
),

temperature_series_with_lag as (
    select
        *,
        lag(ts) over w as prev_ts,
        lag(t_pulp_c) over w as prev_t_pulp_c,
        timestamp_diff(
            ts,
            lag(ts) over w,
            millisecond
        ) as gap_msec
    from temperature_series
    qualify not is_seed
    window
        w as (partition by location_id, batch_id order by ts)
),

intervals as (
    select
        t.*,
        p.* except (fruit_type_code),
        least(t.gap_msec, {{ gap_limit_msec }}) as credited,
        (t.gap_msec - least(t.gap_msec, {{ gap_limit_msec }})) as unknown_msec,
        abs(t.prev_t_pulp_c - p.setpoint) <= tolerance as in_band,
        abs(t.prev_t_pulp_c - p.setpoint) > tolerance as out_band,
        t.prev_t_pulp_c > p.heat as above_heat,
        coalesce(t.prev_t_pulp_c < p.chilling, false) as below_chill,
        coalesce(t.prev_t_pulp_c < p.freezing, false) as below_freeze
    from temperature_series_with_lag as t
    inner join fruit_parameters as p
        on t.fruit_type_code = p.fruit_type_code
),

temperature_aggregate as (
    select
        location_id,
        batch_id,
        date(ts) as state_day,
        -- any_pallet(pallet_slot) as pallet_slot,
        min(ts) as first_temp_reading_ts,
        min(case when abs(t_pulp_c - setpoint) <= tolerance then ts end) as first_in_band_ts,
        max(ts) as last_temp_reading_ts,
        max_by(t_pulp_c, ts) as last_temp,
        count(*) as n_temp,
        min(t_pulp_c) as min_temp,
        max(t_pulp_c) as max_temp,
        avg(t_pulp_c) as mean_temp,
        var_pop(t_pulp_c) * count(*) as m2_temp,
        -- any_value(t_pulp_c_fill_status) as t_pulp_c_fill_status,
        sum(if(in_band, credited, 0))      as in_band_msec,
        sum(if(out_band, credited, 0))     as out_band_msec,
        sum(if(above_heat, credited, 0))   as above_heat_msec,
        sum(if(below_chill, credited, 0))  as below_chill_msec,
        sum(if(below_freeze, credited, 0)) as below_freeze_msec,
        sum(unknown_msec) as unknown_msec
    from intervals
    group by 1, 2, 3
),

mass_aggregate as (
    select
        location_id,
        batch_id,
        date(ts) as state_day,
        -- any_pallet(pallet_slot) as pallet_slot,
        min_by(mass_kg, ts) as first_mass,
        max_by(mass_kg, ts) as last_mass
        -- any_value(mass_kg_fill_status) as mass_kg_fill_status
    from source_slice
    where mass_kg_fill_status = 'real'
    group by 1, 2, 3
),

joined_aggregate as (
    select
        d.*,
        t.* except (location_id, batch_id, state_day),
        m.* except (location_id, batch_id, state_day)
    from daily_source as d
    left join temperature_aggregate as t
        on
            d.location_id = t.location_id
            and d.batch_id = t.batch_id
            and d.state_day = t.state_day
    left join mass_aggregate as m
        on
            d.location_id = m.location_id
            and d.batch_id = m.batch_id
            and d.state_day = m.state_day
),

cumulative as (
    select
        agg.location_id,
        agg.batch_id,
        agg.state_day,
        agg.pallet_slot,
        agg.fruit_type_code,
        agg.setpoint,
        agg.ingested_at,
        -- TEMPERATURE COLUMNS
        -- Accumulators
        coalesce(s.in_band_msec, 0) + coalesce(sum(agg.in_band_msec) over w, 0) as in_band_msec,
        coalesce(s.out_band_msec, 0) + coalesce(sum(agg.out_band_msec) over w, 0) as out_band_msec,
        coalesce(s.above_heat_msec, 0) + coalesce(sum(agg.above_heat_msec) over w, 0) as above_heat_msec,
        coalesce(s.below_chill_msec, 0) + coalesce(sum(agg.below_chill_msec) over w, 0) as below_chill_msec,
        coalesce(s.below_freeze_msec, 0) + coalesce(sum(agg.below_freeze_msec) over w, 0) as below_freeze_msec,
        coalesce(s.unknown_msec, 0) + coalesce(sum(agg.unknown_msec) over w, 0) as unknown_msec,
        coalesce(s.n_temp, 0) + coalesce(sum(agg.n_temp) over w, 0) as n_temp,
        (
            coalesce(s.n_temp * s.mean_temp, 0)
            + coalesce(sum(agg.n_temp * agg.mean_temp) over w, 0)
        ) / nullif(
            coalesce(s.n_temp, 0) + coalesce(sum(agg.n_temp) over w, 0),
            0
        ) as mean_temp,
        coalesce(s.m2_temp + s.n_temp * pow(s.mean_temp - agg.setpoint, 2), 0) + coalesce(sum(agg.m2_temp + agg.n_temp * pow(agg.mean_temp - agg.setpoint, 2)) over w, 0) as tss_temp,
        -- Edges
        coalesce(s.first_temp_reading_ts, first_value(agg.first_temp_reading_ts ignore nulls) over w) as first_temp_reading_ts,
        coalesce(last_value(agg.last_temp_reading_ts ignore nulls) over w, s.last_temp_reading_ts) as last_temp_reading_ts,
        coalesce(s.first_in_band_ts, first_value(agg.first_in_band_ts ignore nulls) over w) as first_in_band_ts,
        coalesce(last_value(agg.last_temp ignore nulls) over w, s.last_temp) as last_temp,
        coalesce(least(s.min_temp, min(agg.min_temp) over w), s.min_temp, min(agg.min_temp) over w) as min_temp,
        coalesce(greatest(s.max_temp, max(agg.max_temp) over w), s.max_temp, max(agg.max_temp) over w) as max_temp,
        -- MASS COLUMNS
        coalesce(s.first_mass, first_value(agg.first_mass ignore nulls) over w) as first_mass,
        coalesce(last_value(agg.last_mass ignore nulls) over w, s.last_mass) as last_mass
     from joined_aggregate as agg
    left join seed_rows as s
        on
            agg.location_id = s.location_id
            and agg.batch_id = s.batch_id
    window
        w as (
            partition by agg.location_id, agg.batch_id
            order by agg.state_day
            rows between unbounded preceding and current row
        )
)

select
    * except (tss_temp, setpoint),
    tss_temp - n_temp * pow(mean_temp - setpoint, 2) as m2_temp
from cumulative
