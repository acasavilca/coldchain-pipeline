{{ config(tags=['expensive']) }}

select
    location_id,
    quantized_event_ts,
    count(*) as row_count
from {{ ref('int_telemetry_derived') }}
where quantized_event_ts >= timestamp('{{ find_partition_ts(ref('int_telemetry_derived')) }}')
group by 1, 2
having count(*) > 1
