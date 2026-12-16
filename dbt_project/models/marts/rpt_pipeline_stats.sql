{{ config(materialized='table') }}

-- One-row headline stats for the dashboard index page.
-- Raw telemetry is counted at the source: the retention trim only touches the
-- big intermediates, so the raw table keeps its full history. An unfiltered
-- count(*) on a native table is answered from metadata and scans no bytes.
with raw_rows as (
    select count(*) as raw_telemetry_rows
    from {{ source('coldchain_raw', 'telemetry') }}
),

coverage as (
    select
        count(distinct location_id) as n_locations,
        min(reading_date_utc) as first_reading_date_utc,
        max(reading_date_utc) as last_reading_date_utc
    from {{ ref('agg_room_conditions_hourly') }}
)

select
    raw_rows.raw_telemetry_rows,
    coverage.n_locations,
    coverage.first_reading_date_utc,
    coverage.last_reading_date_utc,
    date_diff(coverage.last_reading_date_utc, coverage.first_reading_date_utc, day) + 1 as days_of_data
from raw_rows
cross join coverage
