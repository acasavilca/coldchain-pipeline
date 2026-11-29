{{ config(tags=['expensive']) }}

select
    location_id,
    reading_ts,
    count(*) as row_count
from {{ ref('fct_compressor_performance') }}
where reading_date_utc >= date(timestamp('{{ find_partition_ts(ref('fct_compressor_performance')) }}'))
group by 1, 2
having count(*) > 1
