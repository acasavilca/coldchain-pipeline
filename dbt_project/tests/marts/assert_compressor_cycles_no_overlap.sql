select
    compressor_cycle_hk,
    location_id,
    cycle_id,
    compressor_cycle_start_ts,
    compressor_cycle_end_ts
from {{ ref('fct_compressor_cycles') }}
where not is_cycle_open and not orphan_cycle
qualify
    lead(compressor_cycle_start_ts) over (
        partition by location_id order by compressor_cycle_start_ts
    ) < compressor_cycle_end_ts
