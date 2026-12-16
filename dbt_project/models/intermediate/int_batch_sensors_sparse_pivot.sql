{{ config(
    materialized='incremental',
    incremental_strategy='insert_overwrite',
    partition_by={
      'field': 'quantized_event_ts',
      'data_type': 'timestamp',
      'granularity': 'day',
      'copy_partitions': true
    },
    cluster_by=['location_id', 'batch_id']
) }}

{% set sensor_tags = var('batch_sensor_tags') %}
{% set min_interval_msec = get_min_polling_interval_ms(sensor_tags) %}

{% if is_incremental() and execute %}
    {# {% set watermark = ingest_watermark(this, 'quantized_event_ts', hours=6) %} #}
    {% if var('min_ts_override', none) %}
        {% set min_ts = var('min_ts_override') %}
    {% else %}
        {% set min_ts = first_changed_partition_day(this, [ref('int_batch_sensor_gap_filled')]) %}
    {% endif %}
{% endif %}

select
    location_id,
    batch_id,
    pallet_slot,
    {{ quantize_timestamp_ms('event_timestamp', min_interval_msec) }} as quantized_event_ts,
    max(ingested_at) as ingested_at,
    {{ get_sensor_fill_columns(sensor_tags) }}
    {% for tag in sensor_tags %}
        , any_value(case when tag_name = '{{ tag }}' then fill_status end) is null as is_{{ tag }}_cadence_filled
    {% endfor %}
from {{ ref('int_batch_sensor_gap_filled') }}
{% if is_incremental() %}
    where
        event_timestamp >= timestamp('{{ min_ts }}')
        {% if var('batch_end', none) %}
            and event_timestamp < timestamp('{{ var("batch_end") }}')
        {% endif %}
{% endif %}
group by 1, 2, 3, 4
