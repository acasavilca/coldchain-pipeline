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

select
    *,
    date(event_timestamp) as checkpoint_day
from {{ ref('int_room_temperature_compliance_readings') }}
{% if is_incremental() %}
    where
        event_timestamp >= timestamp('{{ min_ts }}')
        {% if var('batch_end', none) %}
            and event_timestamp < timestamp('{{ var("batch_end") }}')
        {% endif %}
{% endif %}
qualify row_number() over (partition by location_id, date(event_timestamp) order by event_timestamp desc) = 1
