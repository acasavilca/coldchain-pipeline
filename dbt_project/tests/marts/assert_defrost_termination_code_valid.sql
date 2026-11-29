select
    location_id,
    defrost_cycle_id,
    termination_reason_code
from {{ ref('fct_defrost_cycles') }} as d
where
    d.heat_start_ts is not null
    and not exists (
        select 1
        from {{ ref('seed_defrost_termination_reason_reference') }} as s
        where s.defrost_termination_reason_code = d.termination_reason_code
    )
