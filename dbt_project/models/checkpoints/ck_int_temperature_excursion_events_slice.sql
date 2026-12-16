-- depends_on: {{ ref('int_temperature_excursion_events_enriched') }}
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

{% set min_ts = '1970-01-01' %}

{% if execute %}
    {% if var('min_ts_override', none) %}
        {% set min_ts = var('min_ts_override') %}
    {% elif is_incremental() %}
        {% set min_ts = first_changed_partition_day(this, [ref('int_room_temperature_compliance_readings')]) %}
    {% else %}
        {{ exceptions.raise_compiler_error("No checkpoint yet; bootstrap with min_ts_override and batch_end") }}
    {% endif %}
{% endif %}

with readings as (
    select
        location_id,
        event_timestamp as reading_ts,
        ingested_at
    from {{ ref('int_room_temperature_compliance_readings') }}
    where
        event_timestamp >= timestamp('{{ min_ts }}')
        {% if var('batch_end', none) %}
            and event_timestamp < timestamp('{{ var("batch_end") }}')
        {% endif %}
    qualify row_number() over (partition by location_id, date(event_timestamp) order by event_timestamp desc) = 1
),

excursion_flags as (
    select
        e.location_id,
        e.phase_seq,
        flag.event_day,
        flag.overlaps_defrost,
        flag.overlaps_door,
        flag.overlaps_low_p_trip
    from {{ ref('int_temperature_excursion_events_slice') }} as e
    left join unnest(e.daily_flags_array) as flag
)

select
    p.location_id,
    p.excursion_id,
    p.phase_seq,
    p.phase_start_ts,
    p.excursion_start_ts,
    p.excursion_primary_cause,
    p.temperature_compliance_status,
    p.start_defrost_phase_code,
    p.start_defrost_cycle_has_missing_rows,
    p.start_open_door_count,
    p.start_low_p_trip_count,
    p.start_is_low_p_switch_tripped,
    p.start_low_p_trip_episode_anomalous,
    p.start_is_downtime,
    p.prev_phase_status,
    p.last_known_status,
    f.overlaps_defrost,
    f.overlaps_door,
    f.overlaps_low_p_trip,
    r.ingested_at,
    date(r.reading_ts) as checkpoint_day
from {{ ref('int_temperature_excursion_events_slice') }} as p
inner join readings as r
    on
        p.location_id = r.location_id
        and p.phase_start_ts <= r.reading_ts
        and (p.phase_end_ts > r.reading_ts or p.is_phase_open)
left join excursion_flags as f
    on
        p.location_id = f.location_id
        and p.phase_seq = f.phase_seq
        and date(r.reading_ts) = f.event_day
