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

{% if is_incremental() and execute %}
    {% if var('min_ts_override', none) %}
        {% set min_ts = var('min_ts_override') %}
    {% else %}
        {% set min_ts = first_changed_partition_day(this, [ref('fct_compressor_performance_minutely')]) %}
    {% endif %}
{% endif %}

select
    location_id,
    timestamp_trunc(reading_minute_utc, hour) as reading_hour_utc,

    min(timestamp_trunc(reading_minute_local, hour)) as reading_hour_local,

    sum(sum_t_evap_c) / nullif(sum(n_t_evap_c), 0) as t_evap_c,
    sum(sum_t_cond_c) / nullif(sum(n_t_cond_c), 0) as t_cond_c,
    sum(sum_p_suction_line_bar) / nullif(sum(n_p_suction_line_bar), 0) as p_suction_line_bar,
    sum(sum_p_liquid_line_bar) / nullif(sum(n_p_liquid_line_bar), 0) as p_liquid_line_bar,
    sum(sum_h1_suction_kj_kg) / nullif(sum(n_h1_suction_kj_kg), 0) as h1_suction_kj_kg,
    sum(sum_h2a_discharge_kj_kg) / nullif(sum(n_h2a_discharge_kj_kg), 0) as h2a_discharge_kj_kg,
    sum(sum_h4_liquid_kj_kg) / nullif(sum(n_h4_liquid_kj_kg), 0) as h4_liquid_kj_kg,
    sum(sum_refrig_mass_flow_est_kg_s) / nullif(sum(n_refrig_mass_flow_est_kg_s), 0) as refrig_mass_flow_est_kg_s,
    sum(sum_q_cooling_estimated_w) / nullif(sum(n_q_cooling_estimated_w), 0) as q_cooling_estimated_w,
    sum(sum_compressor_power_w) / nullif(sum(n_compressor_power_w), 0) as compressor_power_w,
    sum(sum_q_cooling_estimated_w) / nullif(sum(sum_compressor_power_w), 0) as cop,
    sum(sum_ideal_cooling_w) / nullif(sum(sum_compressor_power_w), 0) as cop_carnot,
    sum(sum_q_cooling_estimated_w) / nullif(sum(sum_ideal_cooling_w), 0) as second_law_efficiency,

    -- Metadata & Partitions
    any_value(region) as region,
    any_value(country_name) as country_name,
    any_value(iana_timezone) as iana_timezone,
    max(ingested_at) as ingested_at,
    any_value(reading_date_utc) as reading_date_utc,
    current_timestamp() as dbt_updated_at
from {{ ref('fct_compressor_performance_minutely') }}
{% if is_incremental() %}
    where reading_minute_utc >= timestamp('{{ min_ts }}'){% if var('batch_end', none) %} and reading_minute_utc < timestamp('{{ var("batch_end") }}'){% endif %}
{% endif %}
group by 1, 2
