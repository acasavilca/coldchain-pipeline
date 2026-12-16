{{ config(
    materialized='incremental',
    incremental_strategy='insert_overwrite',
    partition_by={
      'field': 'quantized_event_ts',
      'data_type': 'timestamp',
      'granularity': 'day',
      'copy_partitions': true
    },
    cluster_by=["location_id"]
) }}

{% set sensor_tags = var('telemetry_sensor_tags') %}
{% set state_columns = var('state_columns') %}
{% set fill_status_cols = [] %}
{% for tag in sensor_tags %}
    {% do fill_status_cols.append(tag ~ '_fill_status') %}
{% endfor %}

{% if is_incremental() and execute %}
    {% set checkpoint_table = ensure_checkpoint_table(this) %}

    {% if var('min_ts_override', none) %}
        {% set min_ts = var('min_ts_override') %}
    {% else %}
        {% set min_ts = first_changed_partition_day(this, [ref('int_telemetry_sparse_pivot'), ref('int_state_transitions_timeline')]) %}
    {% endif %}
{% endif %}

with telemetry_filtered as (
    select *
    from {{ ref('int_telemetry_sparse_pivot') }}
    {% if is_incremental() %}
        where
            quantized_event_ts >= timestamp('{{ min_ts }}')
            {% if var('batch_end', none) %}
                and quantized_event_ts < timestamp('{{ var("batch_end") }}')
            {% endif %}
    {% endif %}
),

states_filtered as (
    select *
    from {{ ref('int_state_transitions_timeline') }}
    {% if is_incremental() %}
        where
            quantized_event_ts >= timestamp('{{ min_ts }}')
            {% if var('batch_end', none) %}
                and quantized_event_ts < timestamp('{{ var("batch_end") }}')
            {% endif %}
    {% endif %}
),

source_slice as (
    select
        t.* except (ingested_at),
        s.* except (location_id, quantized_event_ts, ingested_at),
        greatest(t.ingested_at, coalesce(s.ingested_at, t.ingested_at)) as ingested_at
    from telemetry_filtered as t
    left join states_filtered as s
        on
            t.location_id = s.location_id
            and t.quantized_event_ts = s.quantized_event_ts
),

seed_rows as (
    {% if is_incremental() %}
        select * except (checkpoint_day)
        from {{ checkpoint_table }}
        where checkpoint_day < date('{{ min_ts }}')
        qualify row_number() over (partition by location_id order by checkpoint_day desc) = 1
    {% else %}
        select * from source_slice where false
    {% endif %}
),

unioned as (
    select
        location_id,
        quantized_event_ts,
        {{ sensor_tags | join(', ') }},
        {{ fill_status_cols | join(', ') }},
        {{ state_columns | join(', ') }},
        ingested_at
    from seed_rows

    union all

    select
        location_id,
        quantized_event_ts,
        {{ sensor_tags | join(', ') }},
        {{ fill_status_cols | join(', ') }},
        {{ state_columns | join(', ') }},
        ingested_at
    from source_slice
),

-- Forward fill split by day: the last non-null value (and fill status) of each day is carried to the
-- following days through a small day-level window, so no sort ever holds more than one day of one location.
day_last as (
    select
        location_id,
        timestamp_trunc(quantized_event_ts, day) as day_ts,
        {% for tag in sensor_tags %}
            array_agg(
                {{ tag }} ignore nulls
                order by quantized_event_ts desc limit 1
            )[safe_offset(0)] as {{ tag }},
            array_agg(
                {{ tag }}_fill_status ignore nulls
                order by quantized_event_ts desc limit 1
            )[safe_offset(0)] as {{ tag }}_fill_status,
        {% endfor %}
        {% for col in state_columns %}
            array_agg(
                {{ col }} ignore nulls
                order by quantized_event_ts desc limit 1
            )[safe_offset(0)] as {{ col }}{% if not loop.last %},{% endif %}
        {% endfor %}
    from unioned
    group by location_id, day_ts
),

day_carry as (
    select
        location_id,
        day_ts,
        {% for tag in sensor_tags %}
            last_value({{ tag }} ignore nulls) over w as {{ tag }},
            last_value({{ tag }}_fill_status ignore nulls) over w as {{ tag }}_fill_status,
        {% endfor %}
        {% for col in state_columns %}
            last_value({{ col }} ignore nulls) over w as {{ col }}{% if not loop.last %},{% endif %}
        {% endfor %}
    from day_last
    window
        w as (
            partition by location_id order by day_ts
            rows between unbounded preceding and 1 preceding
        )
),

forward_filled as (
    select
        u.* except (
            {{ sensor_tags | join(', ') }},
            {{ fill_status_cols | join(', ') }},
            {{ state_columns | join(', ') }}
        ),
        {% for tag in sensor_tags %}
            case
                when coalesce(last_value(u.{{ tag }}_fill_status ignore nulls) over w, c.{{ tag }}_fill_status) = 'unknown' then null
                else coalesce(last_value(u.{{ tag }} ignore nulls) over w, c.{{ tag }})
            end as {{ tag }},
            coalesce(last_value(u.{{ tag }}_fill_status ignore nulls) over w, c.{{ tag }}_fill_status) as {{ tag }}_fill_status,
            u.{{ tag }}_fill_status is null as is_{{ tag }}_cadence_filled,
        {% endfor %}
        {% for col in state_columns %}
            coalesce(last_value(u.{{ col }} ignore nulls) over w, c.{{ col }}) as {{ col }}{% if not loop.last %},{% endif %}
        {% endfor %}
    from unioned as u
    inner join day_carry as c
        on
            u.location_id = c.location_id
            and timestamp_trunc(u.quantized_event_ts, day) = c.day_ts
    {% if is_incremental() %}
        where u.quantized_event_ts >= timestamp('{{ min_ts }}')
    {% endif %}
    window
        w as (
            partition by u.location_id, timestamp_trunc(u.quantized_event_ts, day)
            order by u.quantized_event_ts
            rows between unbounded preceding and current row
        )
),

operating_constants as (
    select
        location_id,
        refrigerant_code,
        refrigerant_name,
        fruit_type_code,
        fruit_name,
        compressor_model_code,
        inv_gamma,
        c_clearance,
        compressor_displacement_m3_rev,
        compressor_speed_hz
    from {{ ref('dim_operating_constants') }}
),

equipment_reference_constants as (
    select
        location_id,
        evap_rated_face_velocity_m_s,
        evap_airflow_proof_trip_velocity_m_s
    from {{ ref('dim_equipment_design') }}
),

refrigerant_curves as (
    select
        refrigerant_code,
        antoine_evap_coeffs_array as antoine_evap_coeffs,
        antoine_cond_coeffs_array as antoine_cond_coeffs,
        rho_suction_coeffs_array as rho_suction_coeffs,
        rho_suction_bounds_array as rho_suction_bounds,
        h1_suction_coeffs_array as h1_suction_coeffs,
        h1_suction_bounds_array as h1_suction_bounds,
        h4_liquid_coeffs_array as h4_liquid_coeffs,
        h4_liquid_bounds_array as h4_liquid_bounds
    from {{ ref('dim_refrigerant_saturation_curves') }}
),

telemetry_enriched as (
    select
        t.*,
        oc.refrigerant_name as active_refrigerant_name,
        oc.fruit_name as active_fruit_name,
        oc.compressor_model_code,
        oc.inv_gamma,
        oc.c_clearance,
        oc.compressor_displacement_m3_rev,
        oc.compressor_speed_hz,
        -- loc.iana_timezone,
        -- loc.region,
        -- loc.country_name,
        rc.rho_suction_coeffs,
        rc.rho_suction_bounds,
        rc.h1_suction_coeffs,
        rc.h1_suction_bounds,
        rc.h4_liquid_coeffs,
        rc.h4_liquid_bounds,
        (t.evap_air_velocity_m_s / ec.evap_rated_face_velocity_m_s) as airflow_ratio,
        (t.evap_air_velocity_m_s / ec.evap_airflow_proof_trip_velocity_m_s) as velocity_over_trip_ratio,
        {{ saturation_vapor_pressure('t.t_room_c', phase='liquid') }} as sat_vapor_pressure_pa,
        if(
            rc.antoine_evap_coeffs is not null,
            {{ invert_antoine_fit('t.p_suction_line_bar', 'rc.antoine_evap_coeffs') }},
            null
        ) as t_evap_c,
        if(
            rc.antoine_cond_coeffs is not null,
            {{ invert_antoine_fit('t.p_liquid_line_bar', 'rc.antoine_cond_coeffs') }},
            null
        ) as t_cond_c,
        if(
            compressor_status = 'steady_state',
            {{ compressor_volumetric_metrics('t.p_suction_line_bar', 't.p_liquid_line_bar', 'oc.c_clearance', 'oc.inv_gamma') }},
            null
        ) as compressor_metrics
    from forward_filled as t
    left join operating_constants as oc
        on
            t.location_id = oc.location_id
            and t.active_refrigerant_code = oc.refrigerant_code
            and t.active_fruit_type_code = oc.fruit_type_code
    left join equipment_reference_constants as ec
        on t.location_id = ec.location_id
    left join refrigerant_curves as rc
        on t.active_refrigerant_code = rc.refrigerant_code
),

processed as (
    select
        * except (compressor_metrics),
        (t_suction_line_c - t_evap_c) as superheat_k,
        compressor_metrics.eta_volumetric as compressor_eta_volumetric,
        compressor_metrics.pressure_ratio as compressor_pressure_ratio,
        {{ partial_pressure_from_rh('rh_room_frac', 'sat_vapor_pressure_pa') }} as vapor_pressure_pa,
        -- Guarded: evaluate_poly raises error() on NULL coefficient arrays (no refrigerant / no curve match).
        if(
            rho_suction_coeffs is not null,
            {{ evaluate_poly(dims=2, x_cols=['t_evap_c', '(t_suction_line_c - t_evap_c)'], coeffs_col='rho_suction_coeffs', bounds_col='rho_suction_bounds') }},
            null
        ) as rho_suction,
        if(
            h1_suction_coeffs is not null,
            {{ evaluate_poly(dims=2, x_cols=['t_evap_c', '(t_suction_line_c - t_evap_c)'], coeffs_col='h1_suction_coeffs', bounds_col='h1_suction_bounds') }},
            null
        ) as h1_suction_j_kg,
        if(
            h4_liquid_coeffs is not null,
            {{ evaluate_poly(dims=1, x_cols=['t_liquid_line_c'], coeffs_col='h4_liquid_coeffs', bounds_col='h4_liquid_bounds') }},
            null
        ) as h4_liquid_j_kg
    from telemetry_enriched
)

select
    * except (
        inv_gamma,
        c_clearance,
        compressor_displacement_m3_rev,
        compressor_speed_hz,
        rho_suction_coeffs,
        rho_suction_bounds,
        h1_suction_coeffs,
        h1_suction_bounds,
        h4_liquid_coeffs,
        h4_liquid_bounds
    ),
    ({{ air_saturation_properties('vapor_pressure_pa') }}).*,
    (compressor_displacement_m3_rev * compressor_speed_hz * rho_suction * compressor_eta_volumetric) as refrig_mass_flow_est_kg_s,
    -- Discharge enthalpy implied by measured compressor power: h2a = h1 + P / m_dot (non-isentropic, includes motor/mechanical losses).
    h1_suction_j_kg + safe_divide(
        compressor_power_w,
        (compressor_displacement_m3_rev * compressor_speed_hz * rho_suction * compressor_eta_volumetric)
    ) as h2a_discharge_j_kg,
    (
        (h1_suction_j_kg - h4_liquid_j_kg)
        * (compressor_displacement_m3_rev * compressor_speed_hz * rho_suction * compressor_eta_volumetric)
    ) as q_cooling_estimated_w,
    safe_divide(
        (
            (h1_suction_j_kg - h4_liquid_j_kg)
            * (compressor_displacement_m3_rev * compressor_speed_hz * rho_suction * compressor_eta_volumetric)
        ),
        compressor_power_w
    ) as cop,
    timestamp_diff(quantized_event_ts, last_defrost_end_ts, second) / 60.0 as minutes_since_last_defrost,
    timestamp_diff(quantized_event_ts, last_defrost_end_ts, second) / 3600.0 as hours_since_last_defrost,
    timestamp_diff(quantized_event_ts, last_lp_trip_switch_off_ts, second) / 60.0 as minutes_since_last_lp_trip_reset,
    timestamp_diff(quantized_event_ts, last_lp_trip_switch_off_ts, second) / 3600.0 as hours_since_last_lp_trip_reset
from processed
