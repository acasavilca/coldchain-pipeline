{{ config(
    materialized='incremental',
    incremental_strategy='insert_overwrite',
    on_schema_change='sync_all_columns',
    partition_by={
        'field': 'reading_date_utc',
        'data_type': 'date',
        'granularity': 'day'
    },
    cluster_by=['location_id']
) }}

{# metric name -> expression on int_telemetry_derived. Each gets sum_<name>, n_<name>, and a convenience mean. #}
{% set metrics = {
    't_evap_c': 't_evap_c',
    't_cond_c': 't_cond_c',
    't_suction_line_c': 't_suction_line_c',
    't_liquid_line_c': 't_liquid_line_c',
    'superheat_k': 'superheat_k',
    'p_suction_line_bar': 'p_suction_line_bar',
    'p_liquid_line_bar': 'p_liquid_line_bar',
    'compressor_pressure_ratio': 'compressor_pressure_ratio',
    'compressor_eta_volumetric': 'compressor_eta_volumetric',
    'rho_suction': 'rho_suction',
    'h1_suction_kj_kg': 'h1_suction_j_kg / 1000.0',
    'h2a_discharge_kj_kg': 'h2a_discharge_j_kg / 1000.0',
    'h4_liquid_kj_kg': 'h4_liquid_j_kg / 1000.0',
    'refrig_mass_flow_est_kg_s': 'refrig_mass_flow_est_kg_s',
    'q_cooling_estimated_w': 'q_cooling_estimated_w',
    'compressor_power_w': 'compressor_power_w',
    'ideal_cooling_w': 'case when t_cond_c > t_evap_c then compressor_power_w * (t_evap_c + 273.15) / (t_cond_c - t_evap_c) end',
    't_room_air_return_c': 't_room_air_return_c',
    't_room_air_supply_c': 't_room_air_supply_c',
    'return_supply_air_temp_delta_c': 't_room_air_return_c - t_room_air_supply_c',
    't_coil_evap_c': 't_coil_evap_c',
    'evap_air_velocity_m_s': 'evap_air_velocity_m_s',
    'airflow_ratio': 'airflow_ratio',
    'velocity_over_trip_ratio': 'velocity_over_trip_ratio'
} %}

{% if is_incremental() and execute %}
    {% if var('min_ts_override', none) %}
        {% set min_ts = var('min_ts_override') %}
    {% else %}
        {% set min_ts = first_changed_partition_day(this, [ref('int_telemetry_derived')]) %}
    {% endif %}
{% endif %}

with location_details as (
    select
        location_id,
        region,
        country_name,
        iana_timezone
    from {{ ref('dim_geographic_details') }}
),

steady_state as (
    select
        location_id,
        quantized_event_ts as reading_ts,
        active_refrigerant_code,
        active_fruit_type_code,
        compressor_model_code,
        cop,
        ingested_at,
        {% for name, expr in metrics.items() %}
            ({{ expr }}) as {{ name }}{% if not loop.last %},{% endif %}
        {% endfor %}
    from {{ ref('int_telemetry_derived') }}
    where
        compressor_status = 'steady_state'
        and cop is not null
        {% if is_incremental() %}
            and quantized_event_ts >= timestamp('{{ min_ts }}'){% if var('batch_end', none) %} and quantized_event_ts < timestamp('{{ var("batch_end") }}'){% endif %}
        {% endif %}
)

select
    t.location_id,
    timestamp_trunc(t.reading_ts, minute) as reading_minute_utc,
    t.active_refrigerant_code,
    t.active_fruit_type_code,
    t.compressor_model_code,

    min(timestamp_trunc(datetime(t.reading_ts, loc.iana_timezone), minute)) as reading_minute_local,
    count(*) as n_rows,

    {% for name in metrics.keys() %}
        sum(t.{{ name }}) as sum_{{ name }},
        count(t.{{ name }}) as n_{{ name }},
    {% endfor %}

    min(t.t_evap_c) as min_t_evap_c,
    max(t.t_evap_c) as max_t_evap_c,
    min(t.t_cond_c) as min_t_cond_c,
    max(t.t_cond_c) as max_t_cond_c,
    min(t.compressor_power_w) as min_compressor_power_w,
    max(t.compressor_power_w) as max_compressor_power_w,
    min(t.cop) as min_cop,
    max(t.cop) as max_cop,

    {% for name in metrics.keys() %}
        sum(t.{{ name }}) / nullif(count(t.{{ name }}), 0) as {{ name }},
    {% endfor %}
    sum(t.q_cooling_estimated_w) / nullif(sum(t.compressor_power_w), 0) as cop,

    -- Metadata & Partitions
    any_value(loc.region) as region,
    any_value(loc.country_name) as country_name,
    any_value(loc.iana_timezone) as iana_timezone,
    date(timestamp_trunc(t.reading_ts, minute)) as reading_date_utc,
    max(t.ingested_at) as ingested_at,
    current_timestamp() as dbt_updated_at
from steady_state as t
left join location_details as loc
    on t.location_id = loc.location_id
group by
    t.location_id,
    reading_minute_utc,
    t.active_refrigerant_code,
    t.active_fruit_type_code,
    t.compressor_model_code,
    reading_date_utc
