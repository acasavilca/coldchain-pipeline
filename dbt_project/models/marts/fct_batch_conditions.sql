{{ config(
    materialized='table',
    partition_by={
        'field': 'arrival_date_utc',
        'data_type': 'date',
        'granularity': 'day'
    },
    cluster_by=['location_id', 'batch_id', 'fruit_type_code']
) }}

with location_details as (
    select
        location_id,
        region,
        country_name,
        iana_timezone
    from {{ ref('dim_geographic_details') }}
),

crop_variety as (
    select
        fruit_type_code,
        fruit_name,
        chilling_injury_threshold_c as chilling,
        freezing_injury_threshold_c as freezing
    from {{ ref('dim_crop_variety') }}
),

grade_reference as (
    select
        fruit_type_code,
        quality_grade_code,
        quality_grade_name
    from {{ ref('seed_fruit_quality_grading_reference') }}
),

latest_state as (
    select *
    from {{ ref('int_batch_conditions') }}
    qualify row_number() over (partition by location_id, batch_id order by state_day desc) = 1
),

ledger_batch as (
    select
        location_id,
        batch_id,
        any_value(inbound_order_id) as inbound_order_id,
        any_value(fruit_type_code) as fruit_type_code,
        max(ingested_at) as ingested_at,
        any_value(arrival_ts) as arrival_ts,
        any_value(arrival_supervisor_intervention_ts) as arrival_supervisor_intervention_ts,
        any_value(arrival_gross_fruit_mass_kg) as arrival_gross_fruit_mass_kg,
        any_value(arrival_box_count) as arrival_box_count,
        any_value(arrival_net_fruit_mass_est_kg) as arrival_net_fruit_mass_est_kg,
        any_value(incoming_pulp_temperature_c) as incoming_pulp_temperature_c,
        any_value(quality_grade_at_arrival) as quality_grade_at_arrival,
        any_value(total_dispatch_count_for_batch) as dispatch_count,
        min(dispatch_ts) as first_dispatch_ts,
        max(dispatch_ts) as last_dispatch_ts,
        coalesce(sum(box_count_moved), 0) as dispatched_box_count,
        any_value(cumulative_dispatched_net_mass_est_kg) as dispatched_net_fruit_mass_est_kg,
        coalesce(logical_or(is_batch_fully_closed_out_now), false) as is_batch_closed_out,
        any_value(batch_total_net_mass_loss_est_kg) as batch_total_net_mass_loss_est_kg,
        coalesce(logical_or(is_spoilage_dump), false) as has_spoilage_dump,
        coalesce(sum(spoiled_net_fruit_mass_est_kg), 0.0) as spoiled_net_fruit_mass_est_kg
    from {{ ref('int_pallet_history_enriched') }}
    group by 1, 2
)

select
    -- Keys and attributes
    b.location_id,
    b.batch_id,
    b.inbound_order_id,
    b.fruit_type_code,
    crop.fruit_name,
    loc.region,
    loc.country_name,
    loc.iana_timezone,
    s.pallet_slot,

    -- Arrival (ledger)
    b.arrival_ts,
    datetime(b.arrival_ts, loc.iana_timezone) as arrival_local_dt,
    date(b.arrival_ts) as arrival_date_utc,
    b.arrival_supervisor_intervention_ts,
    b.arrival_gross_fruit_mass_kg,
    b.arrival_box_count,
    b.arrival_net_fruit_mass_est_kg,
    b.incoming_pulp_temperature_c,
    b.quality_grade_at_arrival,
    g.quality_grade_name as quality_grade_at_arrival_name,

    -- Dispatch and close-out (ledger)
    b.dispatch_count,
    b.first_dispatch_ts,
    b.last_dispatch_ts,
    b.dispatched_box_count,
    b.dispatched_net_fruit_mass_est_kg,
    b.is_batch_closed_out,
    b.batch_total_net_mass_loss_est_kg,
    b.has_spoilage_dump,
    b.spoiled_net_fruit_mass_est_kg,
    safe_divide(b.spoiled_net_fruit_mass_est_kg, b.arrival_net_fruit_mass_est_kg) * 100.0 as spoiled_pct_of_arrival,

    -- Pulp temperature conditions (sensor state as of the latest observed day)
    s.state_day as last_state_day,
    s.first_temp_reading_ts,
    s.last_temp_reading_ts,
    s.first_in_band_ts,
    s.last_temp,
    s.n_temp,
    s.mean_temp,
    s.min_temp,
    s.max_temp,
    safe_divide(s.m2_temp, s.n_temp) as variance_temp,
    s.in_band_msec,
    s.out_band_msec,
    s.above_heat_msec,
    s.below_chill_msec,
    s.below_freeze_msec,
    crop.chilling is not null as chill_threshold_applicable,
    crop.freezing is not null as freeze_threshold_applicable,
    s.unknown_msec,
    safe_divide(s.unknown_msec, s.in_band_msec + s.out_band_msec + s.unknown_msec) * 100.0 as unknown_time_pct,
    if(
        s.first_temp_reading_ts is null,
        null,
        coalesce(s.first_in_band_ts = s.first_temp_reading_ts, false)
    ) as arrived_in_band,
    greatest(timestamp_diff(s.first_in_band_ts, b.arrival_ts, second), 0) as time_to_band_sec,

    -- Metadata
    greatest(b.ingested_at, coalesce(s.ingested_at, b.ingested_at)) as ingested_at,
    current_timestamp() as dbt_updated_at
from ledger_batch as b
left join latest_state as s
    on
        b.location_id = s.location_id
        and b.batch_id = s.batch_id
left join location_details as loc
    on b.location_id = loc.location_id
left join crop_variety as crop
    on b.fruit_type_code = crop.fruit_type_code
left join grade_reference as g
    on
        b.fruit_type_code = g.fruit_type_code
        and b.quality_grade_at_arrival = g.quality_grade_code
