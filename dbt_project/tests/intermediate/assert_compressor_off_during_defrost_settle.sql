{{ config(tags=['expensive']) }}
select *
from {{ ref('int_telemetry_derived') }}
where
    {{ test_window('quantized_event_ts', ref('int_telemetry_derived')) }}
    and defrost_phase_code in (2, 3, 4)
    and is_compressor_active
