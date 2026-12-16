{{ config(tags=['expensive']) }}
{% set bounds = var('metric_bounds') %}
{% set cols = (bounds.values() | list)[0].keys() | list %}

select
    location_id,
    quantized_event_ts,
    {% for col in cols %}
    {{ col }}{% if not loop.last %},{% endif %}
    {% endfor %}
from {{ ref('int_telemetry_derived') }}
where
    compressor_status = 'steady_state'
    and {{ test_window('quantized_event_ts', ref('int_telemetry_derived')) }}
    and (
        location_id not in ({{ bounds.keys() | join(', ') }})
    {% for loc, metrics in bounds.items() %}
        or (
            location_id = {{ loc }}
            and (
            {% for col, b in metrics.items() %}
                {{ col }} not between {{ b.min }} and {{ b.max }}{% if not loop.last %}
                or {% endif %}
            {% endfor %}
            )
        )
    {% endfor %}
    )
