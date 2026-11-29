{% test checkpoint_is_current(model, source_model, source_ts_col, ck_day_col='checkpoint_day') %}

{%- set window_start = find_partition_ts(source_model) -%}

with source_daily as (
    select
        location_id,
        date({{ source_ts_col }}) as source_day,
        ingested_at as source_ingested_at
    from {{ source_model }}
    where {{ source_ts_col }} >= timestamp('{{ window_start }}')
    qualify row_number() over (
        partition by location_id, date({{ source_ts_col }})
        order by {{ source_ts_col }} desc
    ) = 1
),

ck_window as (
    select *
    from {{ model }}
    where {{ ck_day_col }} >= date(timestamp('{{ window_start }}'))
)

select
    s.location_id as source_location_id,
    s.source_day,
    ck.location_id as ck_location_id,
    ck.{{ ck_day_col }} as ck_day
from source_daily as s
full outer join ck_window as ck
    on
        s.location_id = ck.location_id
        and s.source_day = ck.{{ ck_day_col }}
where
    s.source_day is null
    or ck.{{ ck_day_col }} is null
    or ck.ingested_at is distinct from s.source_ingested_at

{% endtest %}
