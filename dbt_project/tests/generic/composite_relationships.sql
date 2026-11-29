{% test composite_relationships(model, column_name, to, field, by_column, to_by_column) %}

select child.*
from {{ model }} as child
left join {{ to }} as parent
  on child.{{ column_name }} = parent.{{ field }}
 and child.{{ by_column }} = parent.{{ to_by_column }}
where child.{{ column_name }} is not null
  and parent.{{ field }} is null

{% endtest %}
