{{ config(tags=['expensive']) }}

{% set sensor_tags = var('telemetry_sensor_tags') %}
{% set min_interval_msec = get_min_polling_interval_ms(sensor_tags) | int %}

select 1
from {{ ref('int_telemetry_derived') }}
where quantized_event_ts >= timestamp('{{ find_partition_ts(ref('int_telemetry_derived')) }}')
group by location_id, date(quantized_event_ts)
having count(*) != 86400000 / {{ min_interval_msec }}
