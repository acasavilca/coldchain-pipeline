{{ config(tags=['expensive']) }}
-- One row per (location_id, quantized_event_ts) in the timeline. Bounded by test_window() (latest partitions by default).
-- Any row returned is a failure.
select
    location_id,
    quantized_event_ts,
    count(*) as row_count
from {{ ref('int_state_transitions_timeline') }}
where {{ test_window('quantized_event_ts', ref('int_state_transitions_timeline')) }}
group by 1, 2
having count(*) > 1
