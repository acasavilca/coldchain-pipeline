{{ config(tags=['expensive']) }}

select
    location_id,
    event_timestamp,
    count(*) as row_count
from {{ ref('int_room_temperature_compliance_readings') }}
where event_timestamp >= timestamp('{{ find_partition_ts(ref('int_room_temperature_compliance_readings')) }}')
group by 1, 2
having count(*) > 1
