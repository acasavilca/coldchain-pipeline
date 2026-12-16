{{ config(
    materialized='incremental',
    incremental_strategy='insert_overwrite',
    partition_by={
      "field": "checkpoint_day",
      "data_type": "date",
      "granularity": "day"
    },
    cluster_by=["location_id"]
) }}

{% set sensor_tags = var('telemetry_sensor_tags') %}
{% set state_columns = var('state_columns') %}

{% set fill_status_cols = [] %}
{% for tag in sensor_tags %}
    {% do fill_status_cols.append(tag ~ '_fill_status') %}
{% endfor %}

{% if is_incremental() and execute %}
    {% if var('min_ts_override', none) %}
        {% set min_ts = var('min_ts_override') %}
    {% else %}
        {% set min_ts = first_changed_partition_day(this, [ref('int_telemetry_derived')]) %}
    {% endif %}
{% endif %}

select
    location_id,
    quantized_event_ts,
    {{ sensor_tags | join(', ') }},
    {{ fill_status_cols | join(', ') }},
    {{ state_columns | join(', ') }},
    date(quantized_event_ts) as checkpoint_day,
    ingested_at
from {{ ref('int_telemetry_derived') }}
{% if is_incremental() %}
    where
        quantized_event_ts >= timestamp('{{ min_ts }}')
        {% if var('batch_end', none) %}
            and quantized_event_ts < timestamp('{{ var("batch_end") }}')
        {% endif %}
{% endif %}
qualify row_number() over (partition by location_id, date(quantized_event_ts) order by quantized_event_ts desc) = 1
