{{ config(
    materialized='table',
) }}

with source as (
    select * from {{ ref('seed_location_details') }}
)

select
    *,
    -- display name that sorts in location_id order as text, e.g. 'Chao (Virú Valley)' -> '1 · Chao'
    concat(cast(location_id as string), ' · ', split(region, ' (')[offset(0)]) as site_name,
    current_timestamp() as dbt_updated_at
from source
