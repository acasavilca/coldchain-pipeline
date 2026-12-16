{{ config(
    materialized='incremental',
    incremental_strategy='insert_overwrite',
    on_schema_change='sync_all_columns',
    partition_by={
        'field': 'reading_date_utc',
        'data_type': 'date',
        'granularity': 'day'
    },
    cluster_by=['location_id']
) }}

{% if is_incremental() and execute %}
    {# {% set watermark = ingest_watermark(this, 'event_timestamp', hours=6) %} #}

    {% if var('min_ts_override', none) %}
        {% set min_ts = var('min_ts_override') %}
    {% else %}
        {% set min_ts = first_changed_partition_day(this, [ref('int_telemetry_derived')]) %}
    {% endif %}
{% endif %}
{# batch backfills: the batch window applies on the first build too, so a fresh table is built batch by batch #}
{% set bounded = is_incremental() or var('min_ts_override', none) %}

with location_details as (
    select
        location_id,
        iana_timezone
    from {{ ref('dim_geographic_details') }}
),

telemetry_enriched as (
    select
        location_id,
        quantized_event_ts,
        ingested_at,
        active_fruit_type_code,
        active_refrigerant_code,
        t_room_c,
        rh_room_frac,
        co2_ppm,
        o2_pct,
        t_room_air_return_c,
        t_room_air_supply_c,
        t_coil_evap_c,
        evap_air_velocity_m_s,
        compressor_power_w,
        rh_room_air_supply_frac,
        t_dew_point_air_c,
        t_frost_point_air_c,
        is_humidifier_active,
        num_discs_on,
        max_humid_capacity_utilized_pct,
        temperature_compliance_status,
        compressor_status,
        is_low_p_switch_tripped,
        is_internal_door_open,
        is_external_door_open,
        temperature_excursion_primary_cause,
        defrost_cycle_id,
        low_p_trip_episode_id,
        internal_opening_id,
        external_opening_id,
        coalesce(defrost_phase_code between 1 and 5, false) as is_defrosting,
        coalesce(downtime_phase in ('shutdown', 'ramp_up'), false) as is_downtime
    from {{ ref('int_telemetry_derived') }}
    {% if bounded %}
        where
            quantized_event_ts >= timestamp('{{ min_ts }}')
            {% if var('batch_end', none) %}
                and quantized_event_ts < timestamp('{{ var("batch_end") }}')
            {% endif %}
        -- where quantized_event_ts >= timestamp('{{ min_ts }}'){% if var('batch_end', none) %} and quantized_event_ts < timestamp('{{ var("batch_end") }}'){% endif %}
    {% endif %}
)

select
    te.location_id,
    timestamp_trunc(te.quantized_event_ts, minute) as reading_minute_utc,
    te.active_fruit_type_code,
    te.active_refrigerant_code,

    min(timestamp_trunc(datetime(te.quantized_event_ts, loc.iana_timezone), minute)) as reading_minute_local,
    count(*) as n_rows,

    sum(te.t_room_c) as sum_t_room_c,
    count(te.t_room_c) as n_t_room_c,
    sum(te.rh_room_frac) as sum_rh_room_frac,
    sum(te.rh_room_frac * te.rh_room_frac) as sumsq_rh_room_frac,
    count(te.rh_room_frac) as n_rh_room_frac,
    sum(te.co2_ppm) as sum_co2_ppm,
    count(te.co2_ppm) as n_co2_ppm,
    sum(te.o2_pct) as sum_o2_pct,
    count(te.o2_pct) as n_o2_pct,
    sum(te.t_room_air_return_c - te.t_room_air_supply_c) as sum_return_supply_air_temp_delta_c,
    count(te.t_room_air_return_c - te.t_room_air_supply_c) as n_return_supply_air_temp_delta_c,
    sum(te.t_coil_evap_c) as sum_t_coil_evap_c,
    count(te.t_coil_evap_c) as n_t_coil_evap_c,
    min(te.t_coil_evap_c) as min_t_coil_evap_c,
    max(te.t_coil_evap_c) as max_t_coil_evap_c,
    sum(te.evap_air_velocity_m_s) as sum_evap_air_velocity_m_s,
    count(te.evap_air_velocity_m_s) as n_evap_air_velocity_m_s,
    min(te.evap_air_velocity_m_s) as min_evap_air_velocity_m_s,
    sum(te.compressor_power_w) as sum_compressor_power_w,
    count(te.compressor_power_w) as n_compressor_power_w,
    sum(te.rh_room_air_supply_frac) as sum_rh_room_air_supply_frac,
    count(te.rh_room_air_supply_frac) as n_rh_room_air_supply_frac,
    sum(te.t_room_air_supply_c) as sum_t_room_air_supply_c,
    count(te.t_room_air_supply_c) as n_t_room_air_supply_c,
    sum(te.t_room_air_return_c) as sum_t_room_air_return_c,
    count(te.t_room_air_return_c) as n_t_room_air_return_c,
    sum(te.t_dew_point_air_c) as sum_t_dew_point_air_c,
    count(te.t_dew_point_air_c) as n_t_dew_point_air_c,
    sum(te.t_frost_point_air_c) as sum_t_frost_point_air_c,
    count(te.t_frost_point_air_c) as n_t_frost_point_air_c,
    sum(te.num_discs_on) as sum_num_discs_on,
    count(te.num_discs_on) as n_num_discs_on,
    sum(te.max_humid_capacity_utilized_pct) as sum_max_humid_capacity_utilized_pct,
    count(te.max_humid_capacity_utilized_pct) as n_max_humid_capacity_utilized_pct,

    countif(te.temperature_compliance_status = 'in_spec') as n_in_spec,
    countif(not te.is_downtime) as n_not_downtime,
    countif(te.temperature_compliance_status = 'in_spec' and not te.is_downtime) as n_in_spec_excl_downtime,
    countif(te.temperature_compliance_status = 'in_spec' and not te.is_defrosting) as n_in_spec_excl_defrost,
    countif(not te.is_defrosting) as n_not_defrost,
    countif(te.temperature_compliance_status = 'unknown') as n_unknown,
    countif(te.is_downtime) as n_downtime,
    countif(te.is_defrosting) as n_defrost,
    countif(te.compressor_status in ('stabilizing', 'steady_state')) as n_compressor_on,
    countif(te.compressor_status = 'stabilizing') as n_compressor_stabilizing,
    countif(cast(te.is_humidifier_active as bool)) as n_humidifier_active,
    countif(te.is_low_p_switch_tripped) as n_low_p_switch_tripped,
    countif(te.is_internal_door_open) as n_internal_door_open,
    countif(te.is_external_door_open) as n_external_door_open,
    countif(te.is_internal_door_open or te.is_external_door_open) as n_any_door_open,
    countif(te.temperature_compliance_status = 'out_of_spec') as n_temp_excursion,
    countif(te.temperature_compliance_status = 'out_of_spec' and te.temperature_excursion_primary_cause = 'defrost') as n_temp_excursion_defrost,
    countif(te.temperature_compliance_status = 'out_of_spec' and te.temperature_excursion_primary_cause = 'door') as n_temp_excursion_door,
    countif(te.temperature_compliance_status = 'out_of_spec' and te.temperature_excursion_primary_cause = 'low_p_trip') as n_temp_excursion_low_p_trip,
    countif(te.temperature_compliance_status = 'out_of_spec' and te.temperature_excursion_primary_cause = 'downtime') as n_temp_excursion_downtime,
    countif(te.temperature_compliance_status = 'out_of_spec' and te.temperature_excursion_primary_cause like 'indeterminate%') as n_temp_excursion_indeterminate,
    countif(te.temperature_compliance_status = 'out_of_spec' and te.temperature_excursion_primary_cause = 'other') as n_temp_excursion_other,

    array_agg(distinct if(te.is_defrosting, te.defrost_cycle_id, null) ignore nulls order by if(te.is_defrosting, te.defrost_cycle_id, null)) as defrost_cycle_ids,
    array_agg(distinct if(te.is_low_p_switch_tripped, te.low_p_trip_episode_id, null) ignore nulls order by if(te.is_low_p_switch_tripped, te.low_p_trip_episode_id, null)) as low_p_trip_episode_ids,
    array_agg(distinct if(te.is_internal_door_open, te.internal_opening_id, null) ignore nulls order by if(te.is_internal_door_open, te.internal_opening_id, null)) as internal_opening_ids,
    array_agg(distinct if(te.is_external_door_open, te.external_opening_id, null) ignore nulls order by if(te.is_external_door_open, te.external_opening_id, null)) as external_opening_ids,

    -- Metadata & Partitions
    date(timestamp_trunc(te.quantized_event_ts, minute)) as reading_date_utc,
    max(te.ingested_at) as ingested_at,
    current_timestamp() as dbt_updated_at
from telemetry_enriched as te
inner join location_details as loc
    on te.location_id = loc.location_id
group by
    te.location_id,
    reading_minute_utc,
    te.active_fruit_type_code,
    te.active_refrigerant_code,
    reading_date_utc
