{%- macro test_window_start(relation, days=4) %}
    {#-
      Lower bound for expensive tests: `days` before the latest non-empty partition of `relation`.
      Returns the epoch (= whole table) when --vars '{test_full_history: true}' is set,
      and the start of `test_from` when --vars '{test_from: YYYY-MM-DD}' is set.
      Prefer test_window() below, which also honours test_to.
    -#}
    {% if var('test_full_history', false) %}
        {{ return('1970-01-01 00:00:00+00:00') }}
    {% endif %}
    {% if var('test_from', none) %}
        {{ return(var('test_from') ~ ' 00:00:00+00:00') }}
    {% endif %}
    {{ return(find_partition_ts(relation, offset_days=days)) }}
{%- endmacro %}

{%- macro test_window(col, relation, days=4, col_type='timestamp') -%}
    {#-
      Row filter for tests on large, day-partitioned tables. Returns a SQL predicate on `col`.
      Default: rows from `days` before the latest non-empty partition of `relation` (cheap).
      --vars '{test_full_history: true}'                         -> no filter (whole table)
      --vars '{test_from: 2025-01-01}'                           -> col >= 2025-01-01
      --vars '{test_from: 2025-01-01, test_to: 2025-02-01}'      -> 2025-01-01 <= col < 2025-02-01
      test_to also works alone (latest window, capped at test_to).
      col_type='date' for DATE columns (e.g. checkpoint_day).
    -#}
    {%- if var('test_full_history', false) -%}
        true
    {%- else -%}
        {%- if var('test_from', none) -%}
            {%- set lo = "timestamp(date('" ~ var('test_from') ~ "'))" -%}
        {%- else -%}
            {%- set lo = "timestamp('" ~ find_partition_ts(relation, offset_days=days) ~ "')" -%}
        {%- endif -%}
        {%- if col_type == 'date' -%}
            {{ col }} >= date({{ lo }})
            {%- if var('test_to', none) %} and {{ col }} < date('{{ var("test_to") }}'){% endif -%}
        {%- else -%}
            {{ col }} >= {{ lo }}
            {%- if var('test_to', none) %} and {{ col }} < timestamp(date('{{ var("test_to") }}')){% endif -%}
        {%- endif -%}
    {%- endif -%}
{%- endmacro -%}
