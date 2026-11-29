select
    location_id,
    defrost_cycle_id,
    defrost_start_ts,
    defrost_end_ts
from {{ ref('fct_defrost_cycles') }}
where defrost_end_ts <= defrost_start_ts
