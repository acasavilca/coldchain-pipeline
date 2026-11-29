{%- macro get_phys_constants() %}
    {% set m_h2o = 18.015e-3 %}
    {% set m_air = 28.97e-3 %}
    {% set constants = {
        'magnus_liquid': (610.94, 17.625, 243.04),
        'magnus_ice':    (611.21, 22.587, 273.86),
        'm_h2o':         m_h2o,
        'm_air':         m_air,
        'molar_ratio':   m_h2o / m_air
    } %}
    {{ return(constants) }}
{%- endmacro %}

{%- macro saturation_vapor_pressure(temp_c_col, phase='liquid') %}
    {% set c = get_phys_constants()['magnus_' ~ phase] %}
    ({{ c[0] }} * exp(({{ c[1] }} * {{ temp_c_col }}) / ({{ temp_c_col }} + {{ c[2] }})))
{%- endmacro %}

{%- macro partial_pressure_from_rh(rh_frac_col, p_sat_pa, phase='liquid') %}
    {# {% set p_sat = saturation_vapor_pressure(temp_c_col, phase) %} #}
    {# Caps RH at 100% to mirror P_w = min(P_w, P_sat) in the Python code #}
    ((least({{ rh_frac_col }}, 1.0)) * {{ p_sat_pa }})
{%- endmacro %}

{# {%- macro t_dew_point_magnus(rh_frac_col, temp_c_col, phase='liquid') %}
    {% set c = get_phys_constants()['magnus_' ~ phase] %}
    {% set p_w = partial_pressure_from_rh(rh_frac_col, temp_c_col, phase) %}
    
    case
        when {{ p_w }} <= 0.0 then null
        else (
            ({{ c[2] }} * ln({{ p_w }} / {{ c[0] }})) / 
            ({{ c[1] }} - ln({{ p_w }} / {{ c[0] }}))
        )
    end
{%- endmacro %} #}

{%- macro air_saturation_properties(p_w) %}
    {% set c_liq = get_phys_constants()['magnus_' ~ 'liquid'] %}
    {% set c_ice = get_phys_constants()['magnus_' ~ 'ice'] %}
    {% set p_w = '(' ~ p_w ~ ')' %}

    if(
        {{ p_w }} <= 0.0,
        null,
        struct(
            (({{ c_liq[2] }} * ln({{ p_w }} / {{ c_liq[0] }})) / ({{ c_liq[1] }} - ln({{ p_w }} / {{ c_liq[0] }}))) as t_dew_point_air_c,
            (({{ c_ice[2] }} * ln({{ p_w }} / {{ c_ice[0] }})) / ({{ c_ice[1] }} - ln({{ p_w }} / {{ c_ice[0] }}))) as t_frost_point_air_c
        )
    )
{%- endmacro %}

{%- macro mixing_ratio_from_rh(rh_frac_col, temp_c_col, pressure_pa_col, phase='liquid') %}
    {% set epsilon = get_phys_constants()['molar_ratio'] %}
    {% set es = saturation_vapor_pressure(temp_c_col, phase) %}
    {% set e = "(" ~ rh_frac_col ~ " * " ~ es ~ ")" %}
    
    ({{ epsilon }} * ({{ e }} / ({{ pressure_pa_col }} - {{ e }})))
{%- endmacro %}
