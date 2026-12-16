select
    geo.site_name as location,
    p.location_id,
    p.fruit_type_code,
    p.arrival_date_utc as date_utc,
    p.quality_grade_at_arrival as grade_rank,
    any_value(p.fruit_name) as fruit_name,
    sum(p.dispatched_net_fruit_mass_est_kg) as mass_kg,
    any_value(g.quality_grade_name) as grade_name,
    -- Display order: economy, standard, premium
    -- any_value(g.quality_grade_code) as grade_rank
    -- case lower(any_value(g.quality_grade_name)) when 'economy' then 1 when 'standard' then 2 when 'premium' then 3 end as grade_rank
from `fruit-packing-plant-simulator.coldchain_dev.fct_pallet_movements` as p
inner join `fruit-packing-plant-simulator.coldchain_dev.seed_fruit_quality_grading_reference` as g
    on
        p.fruit_type_code = g.fruit_type_code
        and p.quality_grade_at_arrival = g.quality_grade_code
left join (select location_id, site_name from `fruit-packing-plant-simulator.coldchain_dev.dim_geographic_details`) as geo
    on p.location_id = geo.location_id
where p.dispatch_ts is not null and not p.is_spoilage_dump
group by 1, 2, 3, 4, 5
