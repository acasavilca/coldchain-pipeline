{{ config(tags=['expensive']) }}
-- Raw telemetry keys must be present. Replaces the full-table source not_null tests: scans only
-- the last 5 days of partitions (test_window(); vars test_full_history / test_from / test_to).
-- Any row returned is a failure.
select
    location_id,
    event_timestamp,
    timestamp_ms,
    tag_name
from {{ source('coldchain_raw', 'telemetry') }}
where {{ test_window('event_timestamp', source('coldchain_raw', 'telemetry')) }}
  and (timestamp_ms is null or tag_name is null)
limit 100
