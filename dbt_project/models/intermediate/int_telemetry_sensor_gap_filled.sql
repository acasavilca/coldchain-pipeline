{{ config(
    materialized='incremental',
    incremental_strategy='insert_overwrite',
    partition_by={
      "field": "event_timestamp",
      "data_type": "timestamp",
      "granularity": "day",
      "copy_partitions": true
    },
    cluster_by=["location_id", "tag_name"]
) }}

{% set sensor_tags = var('telemetry_sensor_tags') %}
{% set fill_multiplier = var('sensor_gap_fill_multiplier') %}

{% set fill_lookback_ms = (get_max_polling_interval_ms(sensor_tags) * fill_multiplier) | int %}

{% if is_incremental() and execute and not var('batch_start', none) %}
    {% if var('min_ts_override', none) %}
        {% set min_ts = var('min_ts_override') %}
    {% else %}
        {% set min_ts = first_changed_partition_day(this, [source('coldchain_raw', 'telemetry')]) %}
    {% endif %}
{% endif %}

{% if var('batch_start', none) %}
    {% set min_ts = var('batch_start') %}
{% endif %}

with sensor_polling_config as (
    select
        tag_name,
        expected_polling_interval_sec
    from {{ ref('seed_sensor_polling_config') }}
),

source_slice as (
    select *
    from {{ ref('stg_telemetry') }}
    {% if is_incremental() or var('batch_start', none) %}
        where
            event_timestamp >= timestamp_sub(timestamp('{{ min_ts }}'), interval {{ fill_lookback_ms }} millisecond)
            {% if var('batch_end', none) %}
                and event_timestamp < timestamp('{{ var("batch_end") }}')
            {% endif %}
    {% endif %}
),

gap_flagged as (
    select
        t.*,
        p.expected_polling_interval_sec,
        last_value(
            case when t.sensor_reading is not null then t.event_timestamp end ignore nulls
        ) over w as last_real_reading_ts,
        last_value(
            t.sensor_reading ignore nulls
        ) over w as imputed_reading
    from source_slice as t
    inner join sensor_polling_config as p
        on t.tag_name = p.tag_name
    window
        w as (
            partition by t.location_id, t.tag_name order by t.event_timestamp
            rows between unbounded preceding and current row
        )
),

gap_flagged_enriched as (
    select
        *,
        timestamp_diff(event_timestamp, last_real_reading_ts, millisecond) / 1000.0 as gap_since_last_reading_sec
    from gap_flagged
)

select
    * except (last_real_reading_ts, imputed_reading, gap_since_last_reading_sec),
    case
        when sensor_reading is not null then sensor_reading
        when gap_since_last_reading_sec <= expected_polling_interval_sec * {{ fill_multiplier }} then imputed_reading
    end as value_filled,
    case
        when sensor_reading is not null then 'real'
        when gap_since_last_reading_sec <= expected_polling_interval_sec * {{ fill_multiplier }} then 'forward_filled'
        else 'unknown'
    end as fill_status
from gap_flagged_enriched
{% if is_incremental() or var('batch_start', none) %}
    where event_timestamp >= timestamp('{{ min_ts }}')
{% endif %}
