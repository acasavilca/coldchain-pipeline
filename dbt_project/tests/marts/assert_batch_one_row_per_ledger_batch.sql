with counts as (
    select
        (select count(*) from {{ ref('fct_batch_conditions') }}) as count_fct,
        (
            select count(*)
            from (
                select distinct
                    location_id,
                    batch_id
                from {{ ref('int_pallet_history_enriched') }}
            )
        ) as count_int
)

select
    count_fct as mart_row_count,
    count_int as pall_history_unique_batch_count
from counts
where count_fct != count_int
