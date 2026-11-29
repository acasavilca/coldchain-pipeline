-- a batch has a first dispatch timestamp if and only if it has at least one dispatch
select
    location_id,
    batch_id,
    dispatch_count,
    first_dispatch_ts
from {{ ref('fct_batch_conditions') }}
where (first_dispatch_ts is null) != (dispatch_count = 0)
