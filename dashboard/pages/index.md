---
title: Plant Overview
sidebar_position: 0
---

# Cold-chain plant overview
A high-volume synthetic cold-storage telemetry platform: A **Numba**-accelerated physics simulator with time-stochastic operations generates daily Parquet batches of 100 ms SCADA sensor readings, and a **dbt** and **BigQuery** pipeline turns it into dashboards. ([GitHub repo](https://github.com/acasavilca/coldchain-pipeline))

![Pipeline architecture](/architecture.svg)

## Whole dataset
*These three totals cover all generated data. They do not change with the date range below.*

{% row %}
  {% row width=30 card=true %}
    {% big_value data="/queries/pipeline_stats" value="max(raw_telemetry_rows)" title="Sensor readings" fmt="num0" /%}
  {% /row %}
  {% row width=30 card=true %}
    {% big_value data="/queries/pipeline_stats" value="max(n_locations)" title="Locations" fmt="num0" /%}
  {% /row %}
  {% row width=30 card=true %}
    {% big_value data="/queries/pipeline_stats" value="max(days_of_data)" title="Days of data" fmt="num0" /%}
  {% /row %}
{% /row %}

```sql site_hourly
select
  r.location_id,
  r.location as Location,
  r.region as Region,
  r.country_name as Country,
  r.reading_date_utc,
  r.pct_time_in_temp_spec,
  r.total_temperature_excursion_duration_sec,
  r.pct_time_compressor_on,
  r.avg_ambient_temp_c,
  r.avg_ambient_rh_pct,
  r.primary_fruit_name,
  r.setpoint_c,
  r.elevation_m,
  r.avg_evap_air_velocity_m_s,
  r.coil_airflow_factor,
  r.pct_time_defrost,
  r.pct_time_temp_downtime,
  r.evap_airflow_m3_s,
  r.air_density_kg_m3,
  r.evap_air_mass_flow_kg_s,
  c.compressor_energy_kwh,
  c.cop
from {{ "/queries/room_hourly" }} as r
left join {{ "/queries/compressor_hourly" }} as c
  on r.location_id = c.location_id
  and r.reading_hour_utc = c.reading_hour_utc
```

## Selected period
*Everything below responds to the date range.*

{% range_calendar
  id="date_filter"
  value_column="reading_date_utc"
  default_range="last 30 days"
  title="Date Range (UTC)"
/%}

{% dropdown
  id="fruit_pick"
  data="/queries/room_hourly"
  value_column="primary_fruit_name"
  order="primary_fruit_name"
  multiple=true
  default_top_n=2
  filters=["date_filter"]
  title="Fruit in storage (hours whose main fruit is selected; the injury tile is not filtered)"
/%}


{% row %}
  {% row width=22 card=true %}
    {% big_value
      data="/queries/room_hourly"
      value="avg(pct_time_in_temp_spec)"
      filters=["date_filter", "fruit_pick"]
      title="Avg Time in Temp Spec (%)"
      fmt="num1"
    /%}
  {% /row %}

  {% row width=22 card=true %}
    {% big_value
      data="/queries/room_hourly"
      value="sum(total_temperature_excursion_duration_sec) / 3600.0"
      filters=["date_filter", "fruit_pick"]
      title="Total Excursion Time (hrs)"
      fmt="num1"
    /%}
  {% /row %}

  {% row width=22 card=true %}
    {% big_value
      data="/queries/compressor_hourly"
      value="sum(compressor_energy_kwh)"
      filters=["date_filter", "fruit_pick"]
      title="Total Compressor Energy (kWh)"
      fmt="num0"
    /%}
  {% /row %}

  {% row width=22 card=true %}
    {% big_value
      data="/queries/compressor_hourly"
      value="avg(cop)"
      filters=["date_filter", "fruit_pick"]
      title="Fleet Average COP"
      fmt="num2"
    /%}
  {% /row %}

  {% row width=22 card=true %}
    {% big_value
      data="/queries/fruit_batches"
      value="countif(below_low_temp_msec > 0.0 or above_heat_msec > 0.0)"
      date_range={ date="date_utc" range={{date_filter}} }
      title="Batches with injury exposure"
      fmt="num0"
    /%}
  {% /row %}
{% /row %}

{% row card=true %}
  {% row width=100 %}
    ## Site comparison
  {% /row %}

  {% row width=100 %}
    Fleet summary by facility for the selected date range · see detailed diagnostics in [Temperature Compliance](/temperature-compliance), [Refrigeration Performance](/refrigeration-performance), and [Fruit Batches](/fruit-batches).
  {% /row %}

  {% row width=100 %}
    {% table data="site_hourly" filters=["date_filter", "fruit_pick"] format_titles=false wrap_titles=true subtotals=false %}
      {% dimension value="location_id as `#`" fmt="num0" sort="asc" /%}
      {% dimension value="Region as `Location`" /%}
      {% measure value="max(elevation_m) as `Elevation m`" fmt="num0" /%}
      {% measure value="avg(pct_time_in_temp_spec) as `Time in spec %`" fmt="num1" /%}
      {% measure value="avg(cop) as `Avg COP`" fmt="num2" /%}
      {% measure value="avg(avg_ambient_temp_c) as `Ambient temp C`" fmt="num1" /%}
      {% measure value="avg(avg_ambient_rh_pct) as `Ambient RH %`" fmt="num1" /%}
      {% measure value="avg(evap_air_mass_flow_kg_s) as `Coil air mass flow kg/s`" fmt="num2" /%}
      {% measure value="avg(if(pct_time_defrost = 0 and pct_time_temp_downtime = 0, coil_airflow_factor, null)) as `Coil airflow factor`" fmt="num2" /%}
      {% measure value="sum(total_temperature_excursion_duration_sec) / 3600.0 as `Excursion time hrs`" fmt="num1" /%}
      {% measure value="sum(compressor_energy_kwh) as `Compressor energy kWh`" fmt="num0" /%}
      {% measure value="avg(pct_time_compressor_on) as `Compressor duty cycle %`" fmt="num1" /%}
      {% measure value="sum(if(primary_fruit_name = 'Blueberry', 1, 0)) * 100.0 / count(*) as `Blueberry hours %`" fmt="num1" /%}
      {% measure value="sum(if(primary_fruit_name = 'Avocado', 1, 0)) * 100.0 / count(*) as `Avocado hours %`" fmt="num1" /%}
      {% measure value="min(setpoint_c) as `Setpoint min C`" fmt="num1" /%}
      {% measure value="max(setpoint_c) as `Setpoint max C`" fmt="num1" /%}
      {% measure value="avg(air_density_kg_m3) as `Air density kg/m3`" fmt="num3" /%}
      {% measure value="avg(avg_evap_air_velocity_m_s) as `Coil air velocity m/s`" fmt="num2" /%}
      {% measure value="avg(evap_airflow_m3_s) as `Coil airflow m3/s`" fmt="num2" /%}
      {% dimension value="Country as `Country`" /%}
    {% /table %}
  {% /row %}
{% /row %}
