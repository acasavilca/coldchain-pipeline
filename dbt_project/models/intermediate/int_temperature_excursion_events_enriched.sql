{{ config(
    materialized='incremental',
    incremental_strategy='merge',
    unique_key=['location_id', 'phase_seq'],
    partition_by={
      "field": "phase_end_ts",
      "data_type": "timestamp",
      "granularity": "day"
    },
    cluster_by=["location_id", "excursion_id", "temperature_compliance_status", "phase_seq"]
) }}

select
    location_id,
    excursion_id,
    phase_seq,
    phase_start_ts,
    phase_end_ts,
    excursion_start_ts,
    total_phase_duration_msec,
    temperature_compliance_status,
    excursion_block_has_gaps,
    overlaps_defrost,
    overlaps_door,
    overlaps_low_p_trip,
    primary_cause,
    excursion_primary_cause,
    is_phase_open,
    ingested_at
from {{ ref('int_temperature_excursion_events_slice') }}
