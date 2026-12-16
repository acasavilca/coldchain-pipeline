{{ config(tags=['expensive']) }}

with derived_counts as (
    select
        location_id,
        count(*) as n_rows
    from {{ ref('int_telemetry_derived') }}
    where
        compressor_status = 'steady_state'
        and cop is not null
        and {{ test_window('quantized_event_ts', ref('int_telemetry_derived')) }}
    group by 1
),

minutely_counts as (
    select
        location_id,
        sum(n_rows) as n_rows
    from {{ ref('fct_compressor_performance_minutely') }}
    where
        {{ test_window('reading_minute_utc', ref('int_telemetry_derived')) }}
    group by 1
)

select
    d.location_id,
    d.n_rows as derived_rows,
    coalesce(m.n_rows, 0) as minutely_rows
from derived_counts as d
left join minutely_counts as m
    on d.location_id = m.location_id
where coalesce(m.n_rows, 0) != d.n_rows
