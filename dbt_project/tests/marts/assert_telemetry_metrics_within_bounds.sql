{% set metrics = var('metric_bounds') %}

select
    location_id,
    reading_ts,
    {% for col in metrics.keys() %}
    {{ col }}{% if not loop.last %},{% endif %}
    {% endfor %}
from {{ ref('fct_compressor_performance') }}
where
    {% for col, bounds in metrics.items() %}
    {{ col }} not between {{ bounds.min }} and {{ bounds.max }}{% if not loop.last %}
    or {% endif %}
    {% endfor %}

