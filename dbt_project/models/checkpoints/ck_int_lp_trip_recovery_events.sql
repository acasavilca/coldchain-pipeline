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

{% if is_incremental() and execute %}
    {% if var('min_ts_override', none) %}
        {% set min_ts = var('min_ts_override') %}
    {% else %}
        {% set min_ts = first_changed_partition_day(this, [ref('int_room_temperature_compliance_readings')]) %}
    {% endif %}
{% endif %}

with day_partitioned_readings_slice as (
    select
        location_id,
        ingested_at,
        date(event_timestamp) as checkpoint_day,
        max(event_timestamp) over (partition by location_id) as latest_reading_ts
    from {{ ref('int_room_temperature_compliance_readings') }}
    where
        true
        {% if is_incremental() %}
            and event_timestamp >= timestamp('{{ min_ts }}')
        {% endif %}
        {% if var('batch_end', none) %}
            and event_timestamp < timestamp('{{ var("batch_end") }}')
        {% endif %}
    qualify row_number() over (partition by location_id, date(event_timestamp) order by event_timestamp desc) = 1
),

recovery_events_slice as (
    select
        location_id,
        lp_trip_switch_off_ts
    from {{ ref('int_lp_trip_recovery_events') }}
    where
        recovery_ts is null
        {% if var('batch_end', none) %}
            and lp_trip_switch_off_ts < timestamp('{{ var("batch_end") }}')
        {% endif %}
    -- qualify row_number() over (partition by location_id, date() order by lp_trip_switch_off_ts asc) = 1
),

lp_trip_events_slice as (
    select
        location_id,
        event_timestamp as last_lp_trip_switch_off_ts
    from {{ ref('int_lp_trip_events_enriched') }}
    where
        not is_low_p_switch_tripped
        {% if var('batch_end', none) %}
            and event_timestamp < timestamp('{{ var("batch_end") }}')
        {% endif %}
    qualify row_number() over (partition by location_id order by event_timestamp desc) = 1
)

select
    d.location_id,
    d.ingested_at,
    d.checkpoint_day,
    lp.last_lp_trip_switch_off_ts,
    coalesce(
        (d.latest_reading_ts <= lp.last_lp_trip_switch_off_ts or r.lp_trip_switch_off_ts is not null),
        false
    ) as last_lp_trip_is_open
from day_partitioned_readings_slice as d
left join lp_trip_events_slice as lp
    on d.location_id = lp.location_id
left join recovery_events_slice as r
    on
        lp.location_id = r.location_id
        and lp.last_lp_trip_switch_off_ts = r.lp_trip_switch_off_ts
