with raw_daily as (
    select
        location_id,
        date(event_timestamp) as raw_day,
        countif(defrost_phase_code = 1) as raw_defrost_count_per_day
    from {{ ref('stg_defrost_events') }}
    group by 1, 2
),

mart_daily as (
    select
        location_id,
        date(defrost_start_ts) as mart_day,
        count(*) as mart_defrost_count_per_day
    from {{ ref('fct_defrost_cycles') }}
    where defrost_start_ts is not null
    group by 1, 2
)

select
    m.location_id as mart_location_id,
    m.mart_day as mart_defrost_start_date,
    m.mart_defrost_count_per_day,
    r.location_id as raw_location_id,
    r.raw_day as raw_defrost_start_date,
    r.raw_defrost_count_per_day
from mart_daily as m
full outer join raw_daily as r
    on
        m.location_id = r.location_id
        and m.mart_day = r.raw_day
where
    coalesce(m.mart_defrost_count_per_day, 0) != coalesce(r.raw_defrost_count_per_day, 0)
