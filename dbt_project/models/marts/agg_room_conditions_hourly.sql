{{ config(
    materialized='incremental',
    incremental_strategy='insert_overwrite',
    on_schema_change='sync_all_columns',
    partition_by={
        'field': 'reading_date_utc',
        'data_type': 'date',
        'granularity': 'day'
    },
    cluster_by=['location_id', 'primary_fruit_type_code']
) }}

{% set sensor_tags = var('telemetry_sensor_tags') %}
{% set min_interval_msec = get_min_polling_interval_ms(sensor_tags) %}

{% if is_incremental() and execute %}
    {% set watermark = ingest_watermark(this, 'reading_date_utc', hours=6, ts_type='date') %}
    {% set heavy_min_ts = first_changed_partition_day(this, [ref('fct_room_conditions_minutely')]) %}
    {% set lower_bound_sql %}
        select cast(timestamp(date(least(
            coalesce(min(ts), timestamp('2100-01-01')),
            timestamp('{{ heavy_min_ts }}')
        ))) as string) as min_ts
        from (
            select excursion_start_ts as ts
            from {{ ref('int_temperature_excursion_events_enriched') }}
            where ingested_at >= timestamp('{{ watermark }}')

            union all

            select door_close_ts as ts
            from {{ ref('int_door_recovery_events') }}
            where ingested_at >= timestamp('{{ watermark }}')

            union all

            select defrost_end_ts as ts
            from {{ ref('int_defrost_recovery_events') }}
            where ingested_at >= timestamp('{{ watermark }}')

            union all

            select lp_trip_switch_off_ts as ts
            from {{ ref('int_lp_trip_recovery_events') }}
            where ingested_at >= timestamp('{{ watermark }}')

            union all

            select event_timestamp as ts
            from {{ ref('stg_weather') }}
            where ingested_at >= timestamp('{{ watermark }}')
        )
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
{# batch backfills: the batch window applies on the first build too, so a fresh table is built batch by batch #}
{% set bounded = is_incremental() or var('min_ts_override', none) %}
{% if var('min_ts_override', none) %}{% set min_ts = var('min_ts_override') %}{% endif %}

with crop_variety as (
    select
        fruit_type_code,
        fruit_name
    from {{ ref('dim_crop_variety') }}
),

refrigerant_variety as (
    select distinct
        refrigerant_code,
        refrigerant_name
    from {{ ref('dim_operating_constants') }}
),

location_details as (
    select
        location_id,
        iana_timezone,
        region,
        country_name
    from {{ ref('dim_geographic_details') }}
),

minutely as (
    select *
    from {{ ref('fct_room_conditions_minutely') }}
    {% if bounded %}
        where reading_minute_utc >= timestamp('{{ min_ts }}'){% if var('batch_end', none) %} and reading_minute_utc < timestamp('{{ var("batch_end") }}'){% endif %}
    {% endif %}
),

temp_excursion_by_hour as (
    select
        location_id,
        timestamp_trunc(excursion_start_ts, hour) as excursion_hour_utc,
        sum(total_phase_duration_msec) / 1000.0 / count(distinct excursion_id) as avg_excursion_duration_sec,
        count(distinct excursion_id) as excursion_count,
        count(distinct if(excursion_primary_cause = 'defrost', excursion_id, null)) as excursion_count_defrost,
        count(distinct if(excursion_primary_cause = 'door', excursion_id, null)) as excursion_count_door,
        count(distinct if(excursion_primary_cause = 'low_p_trip', excursion_id, null)) as excursion_count_low_p_trip,
        count(distinct if(excursion_primary_cause = 'downtime', excursion_id, null)) as excursion_count_downtime,
        count(distinct if(excursion_primary_cause like 'indeterminate%', excursion_id, null)) as excursion_count_indeterminate,
        count(distinct if(excursion_primary_cause = 'other', excursion_id, null)) as excursion_count_other,
        max(ingested_at) as ingested_at
    from {{ ref('int_temperature_excursion_events_enriched') }}
    where
        temperature_compliance_status = 'out_of_spec'
        {% if bounded %}
            and excursion_start_ts >= timestamp('{{ min_ts }}'){% if var('batch_end', none) %} and excursion_start_ts < timestamp('{{ var("batch_end") }}'){% endif %}
        {% endif %}
    group by 1, 2
),

door_recovery_by_hour as (
    select
        location_id,
        timestamp_trunc(door_close_ts, hour) as recovery_hour_utc,
        avg(timestamp_diff(recovery_ts, door_close_ts, second)) as avg_setpoint_recovery_sec,
        count(*) as disruptive_door_close_count,
        countif(recovery_ts is not null) as door_close_with_recovery_count,
        max(ingested_at) as ingested_at
    from {{ ref('int_door_recovery_events') }}
    {% if bounded %}
        where door_close_ts >= timestamp('{{ min_ts }}'){% if var('batch_end', none) %} and door_close_ts < timestamp('{{ var("batch_end") }}'){% endif %}
    {% endif %}
    group by 1, 2
),

defrost_recovery_by_hour as (
    select
        location_id,
        timestamp_trunc(defrost_end_ts, hour) as recovery_hour_utc,
        avg(timestamp_diff(recovery_ts, defrost_end_ts, second)) as avg_setpoint_recovery_sec,
        count(*) as disruptive_defrost_end_count,
        countif(recovery_ts is not null) as defrost_end_with_recovery_count,
        max(ingested_at) as ingested_at
    from {{ ref('int_defrost_recovery_events') }}
    {% if bounded %}
        where defrost_end_ts >= timestamp('{{ min_ts }}'){% if var('batch_end', none) %} and defrost_end_ts < timestamp('{{ var("batch_end") }}'){% endif %}
    {% endif %}
    group by 1, 2
),

weather_by_hour as (
    select
        location_id,
        timestamp_trunc(event_timestamp, hour) as weather_hour_utc,
        avg(ambient_temp_c) as avg_ambient_temp_c,
        avg(ambient_rh_frac) as avg_ambient_rh_frac,
        avg(ambient_dewpoint_temp_c) as avg_ambient_dewpoint_temp_c,
        avg(shortwave_radiation_wm2) as avg_shortwave_radiation_wm2,
        avg(wind_speed_ms) as avg_wind_speed_ms,
        avg(ambient_pressure_pa) as avg_ambient_pressure_pa,
        avg(ground_temperature_c) as avg_ground_temperature_c,
        max(ingested_at) as ingested_at
    from {{ ref('stg_weather') }}
    {% if bounded %}
        where event_timestamp >= timestamp('{{ min_ts }}'){% if var('batch_end', none) %} and event_timestamp < timestamp('{{ var("batch_end") }}'){% endif %}
    {% endif %}
    group by 1, 2
),

lp_trip_recovery_by_hour as (
    select
        location_id,
        timestamp_trunc(lp_trip_switch_off_ts, hour) as recovery_hour_utc,
        avg(timestamp_diff(recovery_ts, lp_trip_switch_off_ts, second)) as avg_setpoint_recovery_sec,
        count(*) as disruptive_lp_trip_reset_count,
        countif(recovery_ts is not null) as lp_trip_reset_with_recovery_count,
        max(ingested_at) as ingested_at
    from {{ ref('int_lp_trip_recovery_events') }}
    {% if bounded %}
        where lp_trip_switch_off_ts >= timestamp('{{ min_ts }}'){% if var('batch_end', none) %} and lp_trip_switch_off_ts < timestamp('{{ var("batch_end") }}'){% endif %}
    {% endif %}
    group by 1, 2
),

fruit_by_hour as (
    select
        sub.location_id,
        sub.reading_hour_utc,
        array_agg(
            struct(sub.fruit_type_code, sub.fruit_name, sub.reading_count)
            order by sub.reading_count desc, sub.fruit_type_code asc
        ) as fruits_active
    from (
        select
            m.location_id,
            m.active_fruit_type_code as fruit_type_code,
            timestamp_trunc(m.reading_minute_utc, hour) as reading_hour_utc,
            f.fruit_name,
            sum(m.n_rows) as reading_count
        from minutely as m
        left join crop_variety as f
            on m.active_fruit_type_code = f.fruit_type_code
        group by 1, 2, 3, 4
    ) as sub
    group by 1, 2
),

refrigerant_by_hour as (
    select
        sub.location_id,
        sub.reading_hour_utc,
        array_agg(
            struct(sub.refrigerant_code, sub.refrigerant_name, sub.reading_count)
            order by sub.reading_count desc, sub.refrigerant_code asc
        ) as refrigerants_active
    from (
        select
            m.location_id,
            m.active_refrigerant_code as refrigerant_code,
            timestamp_trunc(m.reading_minute_utc, hour) as reading_hour_utc,
            r.refrigerant_name,
            sum(m.n_rows) as reading_count
        from minutely as m
        left join refrigerant_variety as r
            on m.active_refrigerant_code = r.refrigerant_code
        group by 1, 2, 3, 4
    ) as sub
    group by 1, 2
),

defrost_ids_by_hour as (
    select m.location_id, timestamp_trunc(m.reading_minute_utc, hour) as reading_hour_utc, count(distinct x) as n
    from minutely as m, unnest(m.defrost_cycle_ids) as x
    group by 1, 2
),

low_p_ids_by_hour as (
    select m.location_id, timestamp_trunc(m.reading_minute_utc, hour) as reading_hour_utc, count(distinct x) as n
    from minutely as m, unnest(m.low_p_trip_episode_ids) as x
    group by 1, 2
),

internal_ids_by_hour as (
    select m.location_id, timestamp_trunc(m.reading_minute_utc, hour) as reading_hour_utc, count(distinct x) as n
    from minutely as m, unnest(m.internal_opening_ids) as x
    group by 1, 2
),

external_ids_by_hour as (
    select m.location_id, timestamp_trunc(m.reading_minute_utc, hour) as reading_hour_utc, count(distinct x) as n
    from minutely as m, unnest(m.external_opening_ids) as x
    group by 1, 2
),

joined as (
    select
        m.location_id,
        loc.region,
        loc.country_name,
        loc.iana_timezone,
        timestamp_trunc(m.reading_minute_utc, hour) as reading_hour_utc,

        min(timestamp_trunc(m.reading_minute_local, hour)) as reading_hour_local,
        sum(m.n_rows) as total_reading_count,
        sum(m.sum_t_room_c) / nullif(sum(m.n_t_room_c), 0) as avg_t_room_c,
        sum(m.sum_rh_room_frac) / nullif(sum(m.n_rh_room_frac), 0) as avg_rh_room_frac,
        if(
            sum(m.n_rh_room_frac) > 1,
            sqrt(greatest(
                (sum(m.sumsq_rh_room_frac) - pow(sum(m.sum_rh_room_frac), 2) / sum(m.n_rh_room_frac))
                / (sum(m.n_rh_room_frac) - 1),
                0
            )),
            null
        ) as stddev_rh_room_frac,
        sum(m.sum_co2_ppm) / nullif(sum(m.n_co2_ppm), 0) as avg_co2_ppm,
        sum(m.sum_o2_pct) / nullif(sum(m.n_o2_pct), 0) as avg_o2_pct,
        sum(m.sum_return_supply_air_temp_delta_c) / nullif(sum(m.n_return_supply_air_temp_delta_c), 0) as avg_return_supply_air_temp_delta_c,
        sum(m.sum_t_coil_evap_c) / nullif(sum(m.n_t_coil_evap_c), 0) as avg_t_coil_evap_c,
        min(m.min_t_coil_evap_c) as min_t_coil_evap_c,
        max(m.max_t_coil_evap_c) as max_t_coil_evap_c,
        sum(m.sum_evap_air_velocity_m_s) / nullif(sum(m.n_evap_air_velocity_m_s), 0) as avg_evap_air_velocity_m_s,
        min(m.min_evap_air_velocity_m_s) as min_evap_air_velocity_m_s,
        safe_divide(sum(m.n_in_spec), sum(m.n_rows)) as frac_time_in_temp_spec,
        safe_divide(sum(m.n_in_spec_excl_defrost), sum(m.n_not_defrost)) as frac_time_in_temp_spec_excl_defrost,
        safe_divide(sum(m.n_in_spec_excl_downtime), sum(m.n_not_downtime)) as frac_time_in_temp_spec_excl_downtime,
        sum(m.n_unknown) / sum(m.n_rows) as frac_time_temp_unknown,
        sum(m.n_downtime) / sum(m.n_rows) as frac_time_temp_downtime,
        sum(m.n_defrost) / sum(m.n_rows) as frac_time_defrost,
        sum(m.n_compressor_on) / sum(m.n_rows) as frac_time_compressor_on,
        coalesce(any_value(dfi.n), 0) as defrost_cycles_per_hour,
        sum(m.n_low_p_switch_tripped) / sum(m.n_rows) as frac_time_low_p_switch_tripped,
        coalesce(any_value(lpi.n), 0) as low_p_trips_per_hour,
        sum(m.n_internal_door_open) / sum(m.n_rows) as frac_time_internal_door_open,
        sum(m.n_external_door_open) / sum(m.n_rows) as frac_time_external_door_open,
        coalesce(any_value(ii.n), 0) as internal_door_openings_per_hour,
        coalesce(any_value(ei.n), 0) as external_door_openings_per_hour,
        sum(m.n_any_door_open) / sum(m.n_rows) as frac_time_any_door_open,
        sum(m.n_temp_excursion) / sum(m.n_rows) as frac_time_temp_excursion,
        sum(m.n_temp_excursion_defrost) / sum(m.n_rows) as frac_time_defrost_temp_excursion,
        sum(m.n_temp_excursion_door) / sum(m.n_rows) as frac_time_door_temp_excursion,
        sum(m.n_temp_excursion_low_p_trip) / sum(m.n_rows) as frac_time_low_p_trip_temp_excursion,
        sum(m.n_temp_excursion_downtime) / sum(m.n_rows) as frac_time_downtime_temp_excursion,
        sum(m.n_temp_excursion_indeterminate) / sum(m.n_rows) as frac_time_indeterminate_temp_excursion,
        sum(m.n_temp_excursion_other) / sum(m.n_rows) as frac_time_other_temp_excursion,
        sum(m.sum_compressor_power_w) / nullif(sum(m.n_compressor_power_w), 0) as avg_compressor_power_w,
        sum(m.sum_compressor_power_w) / nullif(sum(m.n_compressor_power_w), 0)
            * sum(m.n_rows) * {{ min_interval_msec }} / 3600000.0 / 1000.0 as compressor_energy_kwh,
        sum(m.n_compressor_power_w) / sum(m.n_rows) as frac_power_known,
        max(m.ingested_at) as ingested_at
    from minutely as m
    inner join location_details as loc
        on m.location_id = loc.location_id
    left join defrost_ids_by_hour as dfi
        on m.location_id = dfi.location_id and timestamp_trunc(m.reading_minute_utc, hour) = dfi.reading_hour_utc
    left join low_p_ids_by_hour as lpi
        on m.location_id = lpi.location_id and timestamp_trunc(m.reading_minute_utc, hour) = lpi.reading_hour_utc
    left join internal_ids_by_hour as ii
        on m.location_id = ii.location_id and timestamp_trunc(m.reading_minute_utc, hour) = ii.reading_hour_utc
    left join external_ids_by_hour as ei
        on m.location_id = ei.location_id and timestamp_trunc(m.reading_minute_utc, hour) = ei.reading_hour_utc
    group by 1, 2, 3, 4, 5
)

select
    {{ dbt_utils.generate_surrogate_key(['j.location_id', 'j.reading_hour_utc']) }} as room_conditions_hk,
    j.location_id,
    j.reading_hour_utc,
    j.reading_hour_local,
    date(j.reading_hour_local) as reading_date_local,
    fh.fruits_active,
    fh.fruits_active[offset(0)].fruit_type_code as primary_fruit_type_code,
    fh.fruits_active[offset(0)].fruit_name as primary_fruit_name,
    array_length(fh.fruits_active) > 1 as is_fruit_transition_hour,
    rh.refrigerants_active,
    rh.refrigerants_active[offset(0)].refrigerant_code as primary_refrigerant_code,
    rh.refrigerants_active[offset(0)].refrigerant_name as primary_refrigerant_name,
    array_length(rh.refrigerants_active) > 1 as is_refrigerant_transition_hour,
    j.avg_t_room_c,
    j.avg_rh_room_frac,
    j.stddev_rh_room_frac,
    j.avg_co2_ppm,
    j.avg_o2_pct,
    j.avg_return_supply_air_temp_delta_c,
    j.avg_t_coil_evap_c,
    j.min_t_coil_evap_c,
    j.max_t_coil_evap_c,
    j.avg_evap_air_velocity_m_s,
    j.min_evap_air_velocity_m_s,
    j.avg_compressor_power_w,
    j.compressor_energy_kwh,
    j.frac_power_known * 100.0 as pct_power_known,
    wh.avg_ambient_temp_c,
    wh.avg_ambient_rh_frac,
    wh.avg_ambient_dewpoint_temp_c,
    wh.avg_shortwave_radiation_wm2,
    wh.avg_wind_speed_ms,
    wh.avg_ambient_pressure_pa,
    wh.avg_ground_temperature_c,
    j.frac_time_in_temp_spec * 100.0 as pct_time_in_temp_spec,
    j.frac_time_in_temp_spec_excl_defrost * 100.0 as pct_time_in_temp_spec_excl_defrost,
    j.frac_time_in_temp_spec_excl_downtime * 100.0 as pct_time_in_temp_spec_excl_downtime,
    j.frac_time_temp_unknown * 100.0 as pct_time_temp_unknown,
    j.frac_time_temp_downtime * 100.0 as pct_time_temp_downtime,
    j.frac_time_defrost * 100.0 as pct_time_defrost,
    j.frac_time_compressor_on * 100.0 as pct_time_compressor_on,
    j.defrost_cycles_per_hour,
    j.frac_time_low_p_switch_tripped * 100.0 as pct_time_low_p_switch_tripped,
    j.low_p_trips_per_hour,
    j.frac_time_internal_door_open * 100.0 as pct_time_internal_door_open,
    j.frac_time_external_door_open * 100.0 as pct_time_external_door_open,
    j.frac_time_any_door_open * 100.0 as pct_time_any_door_open,
    j.internal_door_openings_per_hour,
    j.external_door_openings_per_hour,
    (j.internal_door_openings_per_hour + j.external_door_openings_per_hour) as door_openings_per_hour,
    coalesce(eh.excursion_count, 0) as temperature_excursion_count,
    j.frac_time_temp_excursion * 3600.0 as total_temperature_excursion_duration_sec,
    eh.avg_excursion_duration_sec as avg_temperature_excursion_duration_sec,
    j.frac_time_defrost_temp_excursion * 3600.0 as temperature_excursion_duration_sec_defrost,
    j.frac_time_door_temp_excursion * 3600.0 as temperature_excursion_duration_sec_door,
    j.frac_time_low_p_trip_temp_excursion * 3600.0 as temperature_excursion_duration_sec_low_p_trip,
    j.frac_time_downtime_temp_excursion * 3600.0 as temperature_excursion_duration_sec_downtime,
    j.frac_time_indeterminate_temp_excursion * 3600.0 as temperature_excursion_duration_sec_indeterminate,
    j.frac_time_other_temp_excursion * 3600.0 as temperature_excursion_duration_sec_other,
    coalesce(eh.excursion_count_defrost, 0) as temperature_excursion_count_defrost,
    coalesce(eh.excursion_count_door, 0) as temperature_excursion_count_door,
    coalesce(eh.excursion_count_low_p_trip, 0) as temperature_excursion_count_low_p_trip,
    coalesce(eh.excursion_count_downtime, 0) as temperature_excursion_count_downtime,
    coalesce(eh.excursion_count_indeterminate, 0) as temperature_excursion_count_indeterminate,
    coalesce(eh.excursion_count_other, 0) as temperature_excursion_count_other,
    dh.avg_setpoint_recovery_sec as avg_setpoint_recovery_sec_after_door_close,
    coalesce(dh.disruptive_door_close_count, 0) as disruptive_door_close_count,
    coalesce(dh.door_close_with_recovery_count, 0) as door_close_with_recovery_count,
    dfh.avg_setpoint_recovery_sec as avg_setpoint_recovery_sec_after_defrost,
    coalesce(dfh.disruptive_defrost_end_count, 0) as disruptive_defrost_end_count,
    coalesce(dfh.defrost_end_with_recovery_count, 0) as defrost_end_with_recovery_count,
    lph.avg_setpoint_recovery_sec as avg_setpoint_recovery_sec_after_lp_trip_reset,
    coalesce(lph.disruptive_lp_trip_reset_count, 0) as disruptive_lp_trip_reset_count,
    coalesce(lph.lp_trip_reset_with_recovery_count, 0) as lp_trip_reset_with_recovery_count,
    j.total_reading_count as total_reading_count_per_hour,
    -- Metadata & Partitions
    j.region,
    j.country_name,
    j.iana_timezone,
    date(j.reading_hour_utc) as reading_date_utc,
    greatest(
        j.ingested_at,
        coalesce(eh.ingested_at, j.ingested_at),
        coalesce(dh.ingested_at, j.ingested_at),
        coalesce(dfh.ingested_at, j.ingested_at),
        coalesce(lph.ingested_at, j.ingested_at),
        coalesce(wh.ingested_at, j.ingested_at)
    ) as ingested_at,
    current_timestamp() as dbt_updated_at
from joined as j
left join temp_excursion_by_hour as eh
    on
        j.location_id = eh.location_id
        and j.reading_hour_utc = eh.excursion_hour_utc
left join door_recovery_by_hour as dh
    on
        j.location_id = dh.location_id
        and j.reading_hour_utc = dh.recovery_hour_utc
left join defrost_recovery_by_hour as dfh
    on
        j.location_id = dfh.location_id
        and j.reading_hour_utc = dfh.recovery_hour_utc
left join lp_trip_recovery_by_hour as lph
    on
        j.location_id = lph.location_id
        and j.reading_hour_utc = lph.recovery_hour_utc
left join weather_by_hour as wh
    on
        j.location_id = wh.location_id
        and j.reading_hour_utc = wh.weather_hour_utc
inner join fruit_by_hour as fh
    on
        j.location_id = fh.location_id
        and j.reading_hour_utc = fh.reading_hour_utc
inner join refrigerant_by_hour as rh
    on
        j.location_id = rh.location_id
        and j.reading_hour_utc = rh.reading_hour_utc
