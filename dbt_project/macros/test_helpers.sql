{%- macro test_window_start(relation, days=4) %}
    {#-
      Lower bound for expensive tests: `days` before the latest non-empty partition of `relation`.
      Returns the epoch (= whole table) when --vars '{test_full_history: true}' is set.
      Use as: where <partition_col> >= timestamp('{{ test_window_start(ref('model')) }}')
    -#}
    {% if var('test_full_history', false) %}
        {{ return('1970-01-01 00:00:00+00:00') }}
    {% endif %}
    {{ return(find_partition_ts(relation, offset_days=days)) }}
{%- endmacro %}
