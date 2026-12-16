{{ config(
    materialized='table',
    partition_by={
      "field": "phase_end_ts",
      "data_type": "timestamp",
      "granularity": "day"
    },
    cluster_by=["location_id", "excursion_id", "temperature_compliance_status", "phase_seq"]
) }}

{% set has_state = false %}
{% set min_ts = '1970-01-01' %}

{% if execute %}
    {% set checkpoint_table = adapter.get_relation(database=this.database, schema=this.schema, identifier='ck_' ~ this.identifier) %}
    {% set has_state = checkpoint_table is not none and (run_query('select count(*) from ' ~ checkpoint_table).columns[0].values()[0] | int) > 0 %}
    {% if not has_state and not var('min_ts_override', none) %}
        {{ exceptions.raise_compiler_error("No checkpoint yet; bootstrap with min_ts_override and batch_end") }}
    {% endif %}
    {% if var('min_ts_override', none) %}
        {% set min_ts = var('min_ts_override') %}
    {% else %}
        {% set min_ts = first_changed_partition_day(checkpoint_table, [ref('int_room_temperature_compliance_readings')]) %}
    {% endif %}
{% endif %}

with source_slice as (
    select
        location_id,
        event_timestamp,
        temperature_compliance_status,
        defrost_phase_code,
        defrost_cycle_has_missing_rows,
        open_door_count,
        low_p_trip_count,
        is_low_p_switch_tripped,
        low_p_trip_episode_anomalous,
        coalesce(downtime_phase_name in ('shutdown', 'ramp_up'), false) as is_downtime,
        temperature_compliance_status in ('in_spec', 'out_of_spec') as include_flag, -- nulls are unknown so no need for coalesce()
        ingested_at
    from {{ ref('int_room_temperature_compliance_readings') }}
    where
        event_timestamp >= timestamp('{{ min_ts }}')
        {% if var('batch_end', none) %}
            and event_timestamp < timestamp('{{ var("batch_end") }}')
        {% endif %}
),

seed_rows as (
    {% if has_state %}
        select
            location_id,
            ingested_at,
            excursion_id as seed_excursion_id,
            phase_seq as seed_phase_seq,
            phase_start_ts as seed_phase_start_ts,
            excursion_start_ts as seed_excursion_start_ts,
            temperature_compliance_status as seed_compliance_status,
            excursion_primary_cause as seed_excursion_primary_cause,
            start_defrost_phase_code as seed_defrost_phase_code,
            start_defrost_cycle_has_missing_rows as seed_defrost_cycle_has_missing_rows,
            start_open_door_count as seed_open_door_count,
            start_low_p_trip_count as seed_low_p_trip_count,
            start_is_low_p_switch_tripped as seed_is_low_p_switch_tripped,
            start_low_p_trip_episode_anomalous as seed_low_p_trip_episode_anomalous,
            start_is_downtime as seed_is_downtime,
            prev_phase_status as seed_prev_phase_status,
            overlaps_defrost as seed_overlaps_defrost,
            overlaps_door as seed_overlaps_door,
            overlaps_low_p_trip as seed_overlaps_low_p_trip,
            coalesce(last_known_status, temperature_compliance_status) as seed_known_compliance_status
        from {{ checkpoint_table }}
        where checkpoint_day < date('{{ min_ts }}')
        qualify row_number() over (partition by location_id order by checkpoint_day desc) = 1
    {% else %}
        select
            location_id,
            ingested_at,
            cast(null as int64) as seed_excursion_id,
            cast(null as int64) as seed_phase_seq,
            cast(null as timestamp) as seed_phase_start_ts,
            cast(null as timestamp) as seed_excursion_start_ts,
            cast(null as string) as seed_excursion_primary_cause,
            cast(null as string) as seed_compliance_status,
            cast(null as int64) as seed_defrost_phase_code,
            cast(null as bool) as seed_defrost_cycle_has_missing_rows,
            cast(null as int64) as seed_open_door_count,
            cast(null as int64) as seed_low_p_trip_count,
            cast(null as bool) as seed_is_low_p_switch_tripped,
            cast(null as bool) as seed_low_p_trip_episode_anomalous,
            cast(null as bool) as seed_is_downtime,
            cast(null as string) as seed_prev_phase_status,
            cast(null as bool) as seed_overlaps_defrost,
            cast(null as bool) as seed_overlaps_door,
            cast(null as bool) as seed_overlaps_low_p_trip,
            cast(null as string) as seed_known_compliance_status
        from source_slice
        where false
    {% endif %}
),

enriched_slice as (
    select
        slice.location_id,
        slice.event_timestamp,
        slice.temperature_compliance_status,
        slice.defrost_phase_code,
        slice.defrost_cycle_has_missing_rows,
        slice.open_door_count,
        slice.low_p_trip_count,
        slice.is_low_p_switch_tripped,
        slice.low_p_trip_episode_anomalous,
        slice.is_downtime,
        slice.include_flag,
        slice.ingested_at,
        seed.seed_excursion_id,
        seed.seed_phase_seq,
        seed.seed_compliance_status,
        seed.seed_known_compliance_status,
        seed.seed_is_downtime,
        -- Detect state change (Returns true for first row or when status flips)
        coalesce(
            last_value(case when slice.include_flag then slice.temperature_compliance_status end ignore nulls) over (
                partition by slice.location_id order by slice.event_timestamp
                rows between unbounded preceding and 1 preceding
            ),
            seed.seed_known_compliance_status
        ) as prev_row_known_status,
        coalesce(
            lag(slice.temperature_compliance_status) over (partition by slice.location_id order by slice.event_timestamp),
            seed.seed_compliance_status
        ) as prev_row_status,
        coalesce(
            lag(slice.is_downtime) over (partition by slice.location_id order by slice.event_timestamp),
            seed.seed_is_downtime
        ) as prev_row_is_downtime
    from source_slice as slice
    left join seed_rows as seed
        on slice.location_id = seed.location_id
),

-- enriched_slice as (
--     select
--         slice.location_id,
--         slice.event_timestamp,
--         slice.temperature_compliance_status,
--         slice.defrost_phase_code,
--         slice.defrost_cycle_has_missing_rows,
--         slice.open_door_count,
--         slice.low_p_trip_count,
--         slice.is_low_p_switch_tripped,
--         slice.low_p_trip_episode_anomalous,
--         slice.is_downtime,
--         seed.seed_compliance_status,
--         seed.seed_known_compliance_status,
--         seed.seed_is_downtime,
--         seed.seed_excursion_id,
--         seed.seed_phase_seq,
--         slice.temperature_compliance_status in ('in_spec', 'out_of_spec') as include_flag,
--         slice.ingested_at as ingested_at
--         -- greatest(seed.ingested_at, slice.ingested_at) as ingested_at
--     from source_slice as slice
--     left join seed_rows as seed
--         on slice.location_id = seed.location_id
-- ),
-- 
-- detected_states as (
--     select
--         location_id,
--         ingested_at,
--         event_timestamp,
--         temperature_compliance_status,
--         defrost_phase_code,
--         defrost_cycle_has_missing_rows,
--         open_door_count,
--         low_p_trip_count,
--         is_low_p_switch_tripped,
--         low_p_trip_episode_anomalous,
--         is_downtime,
--         include_flag,
--         seed_excursion_id,
--         seed_phase_seq,
--         seed_compliance_status,
--         seed_known_compliance_status,
--         -- Detect state change (Returns true for first row or when status flips)
--         coalesce(
--             last_value(case when include_flag then temperature_compliance_status end ignore nulls) over (
--                 partition by location_id order by event_timestamp
--                 rows between unbounded preceding and 1 preceding
--             ),
--             seed_known_compliance_status
--         ) as prev_row_known_status,
--         coalesce(
--             lag(temperature_compliance_status) over (partition by location_id order by event_timestamp),
--             seed_compliance_status
--         ) as prev_row_status,
--         coalesce(
--             lag(is_downtime) over (partition by location_id order by event_timestamp),
--             seed_is_downtime
--         ) as prev_row_is_downtime
--     from enriched_slice
-- ),

-- detected_states as (
--     select
--         *,
--         -- A valid state change only occurs if current row is not null and it differs from the last known state
--         -- include_flag and coalesce(temperature_compliance_status != prev_known_state, true) as excursion_state_changed
--         (
--             temperature_compliance_status is distinct from prev_row_status
--             or is_downtime is distinct from prev_row_is_downtime
--         ) as status_changed,
--         (temperature_compliance_status is distinct from prev_row_known_status) as known_status_changed
--     from enriched_slice
-- ),
-- 
-- excursion_blocks as (
--     select
--         *,
--         coalesce(seed_excursion_id, 0) + sum(
--             case when include_flag and known_status_changed and temperature_compliance_status = 'out_of_spec' then 1 else 0 end
--         ) over w as excursion_id,
--         coalesce(seed_phase_seq, 0) + sum(
--             case when status_changed then 1 else 0 end
--         ) over w as phase_seq,
--         lead(event_timestamp) over w as next_event_timestamp
--         -- timestamp_diff(
--         --     lead(event_timestamp) over w,
--         --     event_timestamp,
--         --     millisecond
--         -- ) as row_duration_msec
--     from detected_states
--     window
--         w as (partition by location_id order by event_timestamp)
-- ),

excursion_blocks as (
    select
        *,
        coalesce(seed_excursion_id, 0) + sum(
            case
                when (
                    include_flag
                    and temperature_compliance_status is distinct from prev_row_known_status
                    and temperature_compliance_status = 'out_of_spec'
                ) then 1
                else 0
            end
        ) over w as excursion_id,
        coalesce(seed_phase_seq, 0) + sum(
            case
                when (
                    temperature_compliance_status is distinct from prev_row_status
                    or is_downtime is distinct from prev_row_is_downtime
                ) then 1
                else 0 
            end
        ) over w as phase_seq,
        lead(event_timestamp) over w as next_event_timestamp
        -- timestamp_diff(
        --     lead(event_timestamp) over w,
        --     event_timestamp,
        --     millisecond
        -- ) as row_duration_msec
    from enriched_slice
    window
        w as (partition by location_id order by event_timestamp)
),

aggregate as (
    select
        e.location_id,
        e.excursion_id,
        e.temperature_compliance_status,
        e.phase_seq,
        any_value(e.seed_known_compliance_status) as seed_known_compliance_status,
        greatest(max(e.ingested_at), coalesce(max(s.ingested_at), max(e.ingested_at))) as ingested_at,
        -- Capture the exact boundaries of this specific status phase within the excursion block
        least(min(e.event_timestamp), coalesce(max(s.seed_phase_start_ts), min(e.event_timestamp))) as phase_start_ts,
        coalesce(max(e.next_event_timestamp), max(e.event_timestamp)) as phase_end_ts,
        -- Total duration of the actual out-of-spec violation within this block
        -- sum(row_duration_msec) as total_phase_duration_msec,
        -- Flag if this specific block contains any unknown data gaps
        logical_or(e.temperature_compliance_status = 'unknown') as excursion_block_has_gaps,
        any_value(s.seed_defrost_phase_code) as seed_defrost_phase_code,
        any_value(s.seed_defrost_cycle_has_missing_rows) as seed_defrost_cycle_has_missing_rows,
        any_value(s.seed_open_door_count) as seed_open_door_count,
        any_value(s.seed_low_p_trip_count) as seed_low_p_trip_count,
        any_value(s.seed_is_low_p_switch_tripped) as seed_is_low_p_switch_tripped,
        any_value(s.seed_low_p_trip_episode_anomalous) as seed_low_p_trip_episode_anomalous,
        any_value(s.seed_is_downtime) as seed_is_downtime,
        any_value(s.seed_overlaps_defrost) as seed_overlaps_defrost,
        any_value(s.seed_overlaps_door) as seed_overlaps_door,
        any_value(s.seed_overlaps_low_p_trip) as seed_overlaps_low_p_trip,
        any_value(s.seed_prev_phase_status) as seed_prev_phase_status,
        any_value(e.seed_compliance_status) as seed_compliance_status,
        array_agg(
            struct(
                e.defrost_phase_code,
                e.defrost_cycle_has_missing_rows,
                e.open_door_count,
                e.low_p_trip_count,
                e.is_low_p_switch_tripped,
                e.low_p_trip_episode_anomalous,
                e.is_downtime
            )
            order by e.event_timestamp asc
            limit 1
        )[safe_offset(0)] as earliest_row_in_phase_block,
        logical_or(coalesce(e.defrost_phase_code between 1 and 5, false)) as slice_overlaps_defrost,
        logical_or(coalesce(e.open_door_count > 0, false)) as slice_overlaps_door,
        logical_or(coalesce(e.low_p_trip_count > 0, false)) as slice_overlaps_low_p_trip,
        logical_or(s.seed_phase_seq is not null) as is_straddling
    from excursion_blocks as e
    left join seed_rows as s
        on
            e.location_id = s.location_id
            and e.phase_seq = s.seed_phase_seq
    group by 1, 2, 3, 4
),

daily_flags as (
    select
        location_id,
        phase_seq,
        date(event_timestamp) as event_day,
        coalesce(logical_or(defrost_phase_code between 1 and 5) over w, false) as overlaps_defrost,
        coalesce(logical_or(open_door_count > 0) over w, false) as overlaps_door,
        coalesce(logical_or(low_p_trip_count > 0) over w, false) as overlaps_low_p_trip
    from excursion_blocks
    qualify row_number() over (
        partition by location_id, phase_seq, date(event_timestamp)
        order by event_timestamp
    ) = 1
    window
        w as (partition by location_id, phase_seq order by date(event_timestamp))
),

daily_flags_processed as (
    select
        d.location_id,
        d.phase_seq,
        array_agg(
            struct(
                d.event_day,
                (coalesce(s.seed_overlaps_defrost, false) or d.overlaps_defrost) as overlaps_defrost,
                (coalesce(s.seed_overlaps_door, false) or d.overlaps_door) as overlaps_door,
                (coalesce(s.seed_overlaps_low_p_trip, false) or d.overlaps_low_p_trip) as overlaps_low_p_trip
            ) order by d.event_day
        ) as daily_flags_array
    from daily_flags as d
    left join seed_rows as s
        on
            d.location_id = s.location_id
            and d.phase_seq = s.seed_phase_seq
    group by 1, 2
),

resolving as (
    select
        * except (
            seed_defrost_phase_code,
            seed_defrost_cycle_has_missing_rows,
            seed_open_door_count,
            seed_low_p_trip_count,
            seed_is_low_p_switch_tripped,
            seed_low_p_trip_episode_anomalous,
            seed_is_downtime,
            seed_overlaps_defrost,
            seed_overlaps_door,
            seed_prev_phase_status,
            seed_compliance_status,
            earliest_row_in_phase_block,
            slice_overlaps_defrost,
            slice_overlaps_door,
            slice_overlaps_low_p_trip,
            is_straddling
        ),
        if(is_straddling, seed_defrost_phase_code, earliest_row_in_phase_block.defrost_phase_code) as start_defrost_phase_code,
        if(is_straddling, seed_defrost_cycle_has_missing_rows, earliest_row_in_phase_block.defrost_cycle_has_missing_rows) as start_defrost_cycle_has_missing_rows,
        if(is_straddling, seed_open_door_count, earliest_row_in_phase_block.open_door_count) as start_open_door_count,
        if(is_straddling, seed_low_p_trip_count, earliest_row_in_phase_block.low_p_trip_count) as start_low_p_trip_count,
        if(is_straddling, seed_is_low_p_switch_tripped, earliest_row_in_phase_block.is_low_p_switch_tripped) as start_is_low_p_switch_tripped,
        if(is_straddling, seed_low_p_trip_episode_anomalous, earliest_row_in_phase_block.low_p_trip_episode_anomalous) as start_low_p_trip_episode_anomalous,
        if(is_straddling, seed_is_downtime, earliest_row_in_phase_block.is_downtime) as start_is_downtime,
        (coalesce(seed_overlaps_defrost, false) or slice_overlaps_defrost) as overlaps_defrost,
        (coalesce(seed_overlaps_door, false) or slice_overlaps_door) as overlaps_door,
        (coalesce(seed_overlaps_low_p_trip, false) or slice_overlaps_low_p_trip) as overlaps_low_p_trip,
        coalesce(
            lag(temperature_compliance_status) over (partition by location_id order by phase_seq),
            if(is_straddling, seed_prev_phase_status, seed_compliance_status)
        ) as prev_phase_status
    from aggregate
),

orphan_seed as (
    select
        s.location_id,
        s.seed_excursion_id as excursion_id,
        s.seed_compliance_status as temperature_compliance_status,
        s.seed_phase_seq as phase_seq,
        s.seed_known_compliance_status,
        s.ingested_at,
        s.seed_phase_start_ts as phase_start_ts,
        f.first_ts as phase_end_ts,
        s.seed_compliance_status = 'unknown' as excursion_block_has_gaps,
        s.seed_defrost_phase_code as start_defrost_phase_code,
        s.seed_defrost_cycle_has_missing_rows as start_defrost_cycle_has_missing_rows,
        s.seed_open_door_count as start_open_door_count,
        s.seed_low_p_trip_count as start_low_p_trip_count,
        s.seed_is_low_p_switch_tripped as start_is_low_p_switch_tripped,
        s.seed_low_p_trip_episode_anomalous as start_low_p_trip_episode_anomalous,
        s.seed_is_downtime as start_is_downtime,
        s.seed_overlaps_defrost as overlaps_defrost,
        s.seed_overlaps_door as overlaps_door,
        s.seed_overlaps_low_p_trip as overlaps_low_p_trip,
        s.seed_prev_phase_status as prev_phase_status
    from seed_rows as s
    inner join (select location_id, min(event_timestamp) as first_ts from source_slice group by 1) as f
        on s.location_id = f.location_id
    where not exists (
        select 1 from resolving as r
        where r.location_id = s.location_id and r.phase_seq = s.seed_phase_seq
    )
),

unioned as (
    select
        location_id,
        excursion_id,
        temperature_compliance_status,
        phase_seq,
        seed_known_compliance_status,
        ingested_at,
        phase_start_ts,
        phase_end_ts,
        excursion_block_has_gaps,
        start_defrost_phase_code,
        start_defrost_cycle_has_missing_rows,
        start_open_door_count,
        start_low_p_trip_count,
        start_is_low_p_switch_tripped,
        start_low_p_trip_episode_anomalous,
        start_is_downtime,
        overlaps_defrost,
        overlaps_door,
        overlaps_low_p_trip,
        prev_phase_status,
    from orphan_seed

    union all

    select
        location_id,
        excursion_id,
        temperature_compliance_status,
        phase_seq,
        seed_known_compliance_status,
        ingested_at,
        phase_start_ts,
        phase_end_ts,
        excursion_block_has_gaps,
        start_defrost_phase_code,
        start_defrost_cycle_has_missing_rows,
        start_open_door_count,
        start_low_p_trip_count,
        start_is_low_p_switch_tripped,
        start_low_p_trip_episode_anomalous,
        start_is_downtime,
        overlaps_defrost,
        overlaps_door,
        overlaps_low_p_trip,
        prev_phase_status,
    from resolving
),

cause as (
    select
        *,
        case
            when temperature_compliance_status != 'out_of_spec' then null
            when start_is_downtime then 'downtime'
            when start_low_p_trip_count > 0 and not start_low_p_trip_episode_anomalous then 'low_p_trip'
            when start_low_p_trip_count > 0 then 'indeterminate_low_p_trip_suspected'
            when start_defrost_phase_code between 1 and 5 and not start_defrost_cycle_has_missing_rows then 'defrost'
            when start_defrost_phase_code between 1 and 5 then 'indeterminate_defrost_suspected'
            when start_open_door_count > 0 then 'door'
            else 'other'
        end as primary_cause
    from unioned
)

select
    c.location_id,
    c.excursion_id,
    c.phase_seq,
    c.phase_start_ts,
    c.phase_end_ts,
    timestamp_diff(c.phase_end_ts, c.phase_start_ts, millisecond) as total_phase_duration_msec,
    c.temperature_compliance_status,
    c.excursion_block_has_gaps,
    c.ingested_at,
    c.start_defrost_phase_code,
    c.start_defrost_cycle_has_missing_rows,
    c.start_open_door_count,
    c.start_low_p_trip_count,
    c.start_is_low_p_switch_tripped,
    c.start_low_p_trip_episode_anomalous,
    c.start_is_downtime,
    c.overlaps_defrost,
    c.overlaps_door,
    c.overlaps_low_p_trip,
    c.prev_phase_status,
    c.primary_cause,
    coalesce(
        last_value(nullif(c.temperature_compliance_status, 'unknown') ignore nulls) over (
            partition by c.location_id order by c.phase_start_ts
            rows between unbounded preceding and current row
        ),
        c.seed_known_compliance_status
    ) as last_known_status,
    coalesce(
        s.seed_excursion_primary_cause,
        first_value(c.primary_cause ignore nulls) over (
            partition by c.location_id, c.excursion_id order by c.phase_start_ts
            rows between unbounded preceding and current row
        )
    ) as excursion_primary_cause,
    coalesce(
        s.seed_excursion_start_ts,
        min(c.phase_start_ts) over (partition by c.location_id, c.excursion_id)
    ) as excursion_start_ts,
    c.phase_seq = max(c.phase_seq) over (partition by c.location_id) as is_phase_open,
    d.daily_flags_array
from cause as c
left join seed_rows as s
    on
        c.location_id = s.location_id
        and c.excursion_id = s.seed_excursion_id
left join daily_flags_processed as d
    on
        c.location_id = d.location_id
        and c.phase_seq = d.phase_seq
