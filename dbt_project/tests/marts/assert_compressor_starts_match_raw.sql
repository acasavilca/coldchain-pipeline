with raw_daily as (
    select
        location_id,
        date(event_timestamp) as raw_day,
        countif(is_active) as raw_compressor_start_count_per_day
    from {{ ref('stg_compressor_events') }}
    group by 1, 2
),

mart_daily as (
    select
        location_id,
        date(compressor_cycle_start_ts) as mart_day,
        count(*) as mart_compressor_start_count_per_day
    from {{ ref('fct_compressor_cycles') }}
    group by 1, 2
)

select
    m.location_id as mart_location_id,
    m.mart_day as mart_compressor_start_date,
    m.mart_compressor_start_count_per_day,
    r.location_id as raw_location_id,
    r.raw_day as raw_compressor_start_date,
    r.raw_compressor_start_count_per_day
from mart_daily as m
full outer join raw_daily as r
    on
        m.location_id = r.location_id
        and m.mart_day = r.raw_day
where
    coalesce(m.mart_compressor_start_count_per_day, 0) != coalesce(r.raw_compressor_start_count_per_day, 0)
