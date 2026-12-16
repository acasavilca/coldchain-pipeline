{{ config(tags=['expensive']) }}
select
    location_id,
    event_timestamp,
    count(*) as row_count
from {{ ref('int_room_temperature_compliance_readings') }}
where {{ test_window('event_timestamp', ref('int_room_temperature_compliance_readings')) }}
group by 1, 2
having count(*) > 1
