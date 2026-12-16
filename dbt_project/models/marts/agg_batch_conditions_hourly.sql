{{ config(
    materialized='incremental',
    incremental_strategy='insert_overwrite',
    on_schema_change='sync_all_columns',
    partition_by={
        'field': 'reading_date_utc',
        'data_type': 'date',
        'granularity': 'day'
    },
    cluster_by=['location_id', 'batch_id']
) }}

{% if is_incremental() %}
    {% set watermark = ingest_watermark(this, 'reading_date_utc', hours=6, ts_type='date') %}
{% endif %}

with location_details as (
    select
        location_id,
        iana_timezone
    from {{ ref('dim_geographic_details') }}
),

batch_info as (
    select
        ph.location_id,
        ph.batch_id,
        ph.fruit_type_code,
        ph.arrival_ts,
        crop.fruit_name,
        crop.refrigeration_target_t_setpoint_c as setpoint_c,
        crop.pulp_target_tolerance_c as tolerance_c
    from {{ ref('int_pallet_history_enriched') }} as ph
    inner join {{ ref('dim_crop_variety') }} as crop
        on ph.fruit_type_code = crop.fruit_type_code
    where ph.dispatch_sequence_num = 1
),

new_rows as (
    select quantized_event_ts
    from {{ ref('int_batch_sensors_with_room_conditions') }}
    {% if is_incremental() %}
        where
            {% if var('min_ts_override', none) %}
                quantized_event_ts >= timestamp('{{ var("min_ts_override") }}')
                {% if var('batch_end', none) %}
                    and quantized_event_ts < timestamp('{{ var("batch_end") }}')
                {% endif %}
            {% else %}
                ingested_at >= timestamp('{{ watermark }}')
            {% endif %}
    {% endif %}
),

bounds as (
    select
        timestamp(date(min(quantized_event_ts))) as min_ts,
        timestamp(date_add(date(max(quantized_event_ts)), interval 1 day)) as max_ts
    from new_rows
),

readings as (
    select *
    from {{ ref('int_batch_sensors_with_room_conditions') }}
    {% if is_incremental() %}
        where
            quantized_event_ts >= (select min_ts from bounds)
            and quantized_event_ts < (select max_ts from bounds)
    {% endif %}
),

hourly as (
    select
        r.location_id,
        r.batch_id,
        timestamp_trunc(r.quantized_event_ts, hour) as reading_hour_utc,
        min(timestamp_trunc(datetime(r.quantized_event_ts, loc.iana_timezone), hour)) as reading_hour_local,
        any_value(b.fruit_type_code) as fruit_type_code,
        any_value(b.fruit_name) as fruit_name,
        any_value(b.arrival_ts) as arrival_ts,
        any_value(b.setpoint_c) as setpoint_c,
        any_value(b.tolerance_c) as tolerance_c,
        min(r.quantized_event_ts) as first_reading_ts,
        count(*) as n_readings,
        countif(r.t_pulp_c_fill_status = 'real') as n_pulp_real_readings,
        avg(r.t_pulp_c) as avg_pulp_temp_c,
        min(r.t_pulp_c) as min_pulp_temp_c,
        max(r.t_pulp_c) as max_pulp_temp_c,
        avg(r.mass_kg) as avg_mass_kg,
        avg(r.t_room_c) as avg_room_temp_c,
        avg(r.rh_room_frac) as avg_room_rh_frac,
        avg(r.co2_ppm) as avg_co2_ppm,
        avg(r.o2_pct) as avg_o2_pct,
        avg(r.t_room_air_return_c) as avg_return_air_temp_c,
        avg(r.t_room_air_supply_c) as avg_supply_air_temp_c,
        max(r.ingested_at) as ingested_at
    from readings as r
    inner join batch_info as b
        on
            r.location_id = b.location_id
            and r.batch_id = b.batch_id
    left join location_details as loc
        on r.location_id = loc.location_id
    group by 1, 2, 3
)

select
    {{ dbt_utils.generate_surrogate_key(['location_id', 'batch_id', 'reading_hour_utc']) }} as batch_hour_hk,
    location_id,
    batch_id,
    fruit_type_code,
    fruit_name,
    reading_hour_utc,
    date(reading_hour_utc) as reading_date_utc,
    reading_hour_local,
    date(reading_hour_local) as reading_date_local,
    arrival_ts,
    -- measured at the hour's first reading; clamped at 0 because readings are quantized and can land a few seconds before the recorded arrival
    greatest(timestamp_diff(first_reading_ts, arrival_ts, second), 0) / 3600.0 as hours_since_arrival,
    setpoint_c,
    tolerance_c,
    n_readings,
    n_pulp_real_readings,
    avg_pulp_temp_c,
    min_pulp_temp_c,
    max_pulp_temp_c,
    avg_pulp_temp_c - setpoint_c as avg_pulp_minus_setpoint_c,
    avg_mass_kg,
    avg_room_temp_c,
    avg_room_rh_frac,
    avg_co2_ppm,
    avg_o2_pct,
    avg_return_air_temp_c,
    avg_supply_air_temp_c,
    ingested_at,
    current_timestamp() as dbt_updated_at
from hourly
