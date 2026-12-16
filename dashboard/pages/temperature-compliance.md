---
title: Temperature Compliance
sidebar_position: 1
---

# Temperature Compliance

Do the rooms stay within their temperature spec, and when they leave it, what causes it?

Rooms with lower evaporator air mass flow also spend less time in spec; see the site comparison on [Refrigeration Performance](/refrigeration-performance).

```sql unpivot_excursion_reasons
select
  reading_hour_utc,
  reading_date_utc,
  reading_hour_local,
  location,
  location_id,
  cause,
  seconds / 3600.0 as hours
from {{ "/queries/room_hourly" }}
unpivot(
  seconds for cause in (
    temperature_excursion_duration_sec_defrost as 'defrost',
    temperature_excursion_duration_sec_door as 'door',
    temperature_excursion_duration_sec_low_p_trip as 'low pressure trip',
    temperature_excursion_duration_sec_downtime as 'downtime',
    temperature_excursion_duration_sec_indeterminate as 'indeterminate',
    temperature_excursion_duration_sec_other as 'other'
  )
)
```

{% range_calendar
  id="date_filter"
  value_column="reading_date_utc"
  default_range="last 30 days"
  title="Date Range (UTC)"
/%}

<!-- PLOT 1: DAILY TIME IN TEMPERATURE SPEC -->
{% row card=true %}
  {% row width=100 %}
    ## Time in temperature spec
  {% /row %}

  {% row width=100 %}
    Daily average of the hourly percentage of 'in-spec' room temperature readings per location &middot; local days
  {% /row %}

  {% row width=100 %}
    "In spec" temperature readings are defined as those within the room's setpoint and the deadband (+1°C). Only the setpoint is fruit-type specific.
  {% /row %}

  {% row width=100 %}
    Data was processed using a Schmitt trigger: an out-of-spec trace can only switch to in-spec once the temperature is between the lower band (setpoint) plus a 0.10°C exit margin and the upper band (setpoint + deadband) minus the exit margin. Similarly, an in-spec trace will only become out-of-spec when the temperature goes beyond the upper band plus a 0.15°C enter margin, or below the lower band minus the enter margin.
  {% /row %}

  {% row width=100 %}
{% line_chart
  data="/queries/room_hourly"
  x="reading_hour_local"
  y="avg(pct_time_in_temp_spec)"
  filters=["date_filter"]
  series="location"
  order="location asc, reading_hour_local asc"
  date_grain="day"
  y_axis_options={
    title = "% of readings"
    title_position = "side"
    ticks = true
    baseline = true
    labels = true
    gridlines = true
    fit_to_data = true
  }
/%}
  {% /row %}
{% /row %}

<!-- PLOT 2: HOURLY TIME IN SPEC AND ROOM TEMPERATURE (SYNCED) -->
{% row card=true %}
  {% row width=100 %}
    ## Time in temperature spec and room temperature
  {% /row %}

  {% row width=100 %}
    Hourly percentage of in-spec readings and hourly average room temperature &middot; local time. Dashed lines mark fruit rotations, which change the setpoint.
  {% /row %}

  {% row width=100 %}
    {% dropdown
      id="location_hourly"
      data="/queries/room_hourly"
      value_column="location"
      order="location_id"
      select_first=true
      title="Location"
    /%}
  {% /row %}

  {% row width=100 %}
{% line_chart
  data="/queries/room_hourly"
  x="reading_hour_local"
  y="pct_time_in_temp_spec"
  filters=["location_hourly", "date_filter"]
  date_grain="hour"
  connect_group="room_hourly_sync"
  height=220
  subtitle="Time in temperature spec (%)"
  y_axis_options={
    title = "% of readings"
    title_position = "side"
    ticks = true
    baseline = true
    labels = true
    gridlines = true
    fit_to_data = true
  }
%}
  {% reference_line
    data="/queries/fruit_transitions_hourly"
    x="reading_hour_local"
    label="rotation_label"
    filters=["location_hourly", "date_filter"]
    color="#9ca3af"
    label_options={
      position = "above_end"
      hide_value = true
    }
    line_options={ type="dashed" width=1.5 }
  /%}
  {% reference_line
    data="/queries/refrigerant_transitions_hourly"
    x="reading_hour_local"
    label="rotation_label"
    filters=["location_hourly", "date_filter"]
    color="#9ca3af"
    label_options={
      position = "above_end"
      hide_value = true
    }
    line_options={ type="dashed" width=1.5 }
  /%}
{% /line_chart %}
  {% /row %}

  {% row width=100 %}
{% line_chart
  data="/queries/room_hourly"
  x="reading_hour_local"
  y="avg_t_room_c"
  filters=["location_hourly", "date_filter"]
  date_grain="hour"
  connect_group="room_hourly_sync"
  height=220
  subtitle="Average room temperature (°C)"
  y_axis_options={
    title = "Temp (°C)"
    title_position = "side"
    ticks = true
    baseline = true
    labels = true
    gridlines = true
    fit_to_data = true
  }
%}
  {% reference_line
    data="/queries/fruit_transitions_hourly"
    x="reading_hour_local"
    label="rotation_label"
    filters=["location_hourly", "date_filter"]
    color="#9ca3af"
    label_options={
      position = "above_end"
      hide_value = true
    }
    line_options={ type="dashed" width=1.5 }
  /%}
  {% reference_line
    data="/queries/refrigerant_transitions_hourly"
    x="reading_hour_local"
    label="rotation_label"
    filters=["location_hourly", "date_filter"]
    color="#9ca3af"
    label_options={
      position = "above_end"
      hide_value = true
    }
    line_options={ type="dashed" width=1.5 }
  /%}
{% /line_chart %}
  {% /row %}
{% /row %}

<!-- PLOT 3: TEMPERATURE EXCURSION CAUSES -->
{% row card=true %}
  {% row width=100 %}
    ## Temperature excursion cause distribution
An excursion is defined as an out-of-spec stretch. Each bar represents the hours out of spec in a day, split by what triggered the excursion. The cause is decided by what was happening at the first reading of the excursion, in the following order: downtime, low-pressure trip, defrost, open door. If none applied, the cause is labeled as 'other.' 'Indeterminate' means low-pressure trip or defrost was happening when the excursion started, but the event records are flawed due to having missing rows.
  {% /row %}

  {% row width=100 %}
    Hours out of spec per local day
  {% /row %}

  {% row width=100 %}
    {% dropdown
      id="location_causes"
      data="/queries/room_hourly"
      value_column="location"
      order="location_id"
      select_first=true
      title="Location"
    /%}
  {% /row %}

  {% row width=100 %}
{% bar_chart
  data="unpivot_excursion_reasons"
  x="reading_hour_local"
  y="sum(hours)"
  filters=["location_causes", "date_filter"]
  series="cause"
  series_order=["defrost", "door", "low pressure trip", "downtime", "indeterminate", "other"]
  date_grain="day"
  y_axis_options={
    title = "Hours per day"
    title_position = "side"
    ticks = true
    baseline = true
    labels = true
    gridlines = true
    fit_to_data = true
  }
%}
  {% reference_line
    data="/queries/fruit_transitions_hourly"
    x="reading_hour_local"
    label="rotation_label"
    filters=["location_causes", "date_filter"]
    color="#9ca3af"
    label_options={
      position = "above_end"
      hide_value = true
    }
    line_options={ type="dashed" width=1.5 }
  /%}
  {% reference_line
    data="/queries/refrigerant_transitions_hourly"
    x="reading_hour_local"
    label="rotation_label"
    filters=["location_causes", "date_filter"]
    color="#9ca3af"
    label_options={
      position = "above_end"
      hide_value = true
    }
    line_options={ type="dashed" width=1.5 }
  /%}
{% /bar_chart %}
  {% /row %}
{% /row %}

### Notes

- The date range selects UTC dates. All times shown are site-local.
- Daily values group each site's hours by its local calendar day. Days at the start or end of the selected range can be partial, and are averaged over the hours present.
- The y-axis of the daily chart does not start at zero.
- In regions with daylight saving time, a local day can have 23 or 25 hours, and the repeated autumn hour is merged into one point on the hourly charts.
