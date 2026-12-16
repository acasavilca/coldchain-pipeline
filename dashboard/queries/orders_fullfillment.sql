select
    site_name as location,
    location_id,
    outbound_order_id,
    fruit_name,
    order_ts as order_ts_utc,
    date(order_ts) as date_utc,
    order_local_dt as order_ts_local,
    requested_net_fruit_mass_kg,
    total_net_mass_shipped_kg,
    total_net_mass_shipped_kg - requested_net_fruit_mass_kg as shipped_minus_requested_kg,
    fill_rate_mass,
    -- target_box_count,
    -- total_boxes_shipped,
    -- fill_rate_boxes,
    is_order_fully_filled,
    minimum_grade_requested,
    worst_grade_shipped,
    grade_shortfall_flag,
    -- distinct_batches_in_order,
    dispatch_type_code
    -- assigned_driver_code
from `fruit-packing-plant-simulator.coldchain_dev.fct_outbound_orders_fullfillment`
left join (select location_id, site_name from `fruit-packing-plant-simulator.coldchain_dev.dim_geographic_details`) using (location_id)
-- Spoilage dumps are disposals, not customer orders.
where coalesce(dispatch_type_code, 0) != -1
  -- Orders still being filled when the data ends are incomplete, not short-shipped.
  and is_order_fully_filled
