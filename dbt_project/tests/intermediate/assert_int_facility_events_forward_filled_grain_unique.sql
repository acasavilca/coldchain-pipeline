{{ config(tags=['expensive']) }}

select
    location_id,
    quantized_event_ts,
    count(*) as row_count
from {{ ref('int_facility_events_forward_filled') }}
where quantized_event_ts >= timestamp('{{ find_partition_ts(ref('int_facility_events_forward_filled')) }}')
group by 1, 2
having count(*) > 1
