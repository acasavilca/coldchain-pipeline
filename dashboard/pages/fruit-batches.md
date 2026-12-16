---
title: Fruit Batches
sidebar_position: 3
---

# Fruit Batches

How do the fruit batches behave while in storage?

A batch of fruit is defined as pallet of fruit packaged into boxes, tagged at arrival and dispatched as a whole or in parts, depending on the outbound order requests sizes and minimum quality grade.

The controls below apply to everything on the page, with exceptions detailed in parentheses.

```sql fruit_bands
select
    fruit_name as `Fruit`,
    any_value(setpoint_c) as setpoint_c,
    any_value(band_upper_c) as tolerance_c,
    any_value(setpoint_c) - any_value(band_upper_c) as band_low_c,
    any_value(setpoint_c) + any_value(band_upper_c) as band_high_c,
    low_temp_injury_type as `Low-temp injury type`,
    any_value(low_temp_injury_threshold_c) as low_temp_injury_c,
    any_value(heat_risk_threshold_c) as heat_risk_c
from {{ "/queries/fruit_batches" }}
group by 1, 6
order by 1
```

{% range_calendar
  id="date_filter"
  value_column="date_utc"
  default_range="last 30 days"
  title="Date Range (UTC)"
/%}

{% dropdown
  id="location_pick"
  data="/queries/fruit_batches"
  value_column="location"
  order="location_id"
  select_first=true
  filters=["date_filter"]
  title="Location (applies to the whole page except the by-location charts)"
/%}

{% dropdown
  id="fruit_pick"
  data="/queries/fruit_batches"
  value_column="fruit_name"
  order="fruit_name"
  select_first=true
  filters=["date_filter", "location_pick"]
  title="Fruit (applies to every chart except the histogram)"
/%}

<!-- KPI ROW -->
{% row %}
  {% row width=24 card=true %}
    {% big_value data="/queries/fruit_batches" value="count(batch_id)" filters=["date_filter", "location_pick", "fruit_pick"] title="Batches received" fmt="num0" /%}
  {% /row %}
  {% row width=24 card=true %}
    {% big_value data="/queries/fruit_batches" value="sum(in_band_msec) * 100.0 / (sum(in_band_msec) + sum(out_band_msec))" filters=["date_filter", "location_pick", "fruit_pick"] title="Pulp time in band (%)" fmt="num2" /%}
  {% /row %}
  {% row width=24 card=true %}
    {% big_value data="/queries/fruit_batches" value="avg(time_to_band_sec) / 3600.0" filters=["date_filter", "location_pick", "fruit_pick"] title="Mean time to band (h)" fmt="num1" /%}
  {% /row %}
  {% row width=24 card=true %}
    {% big_value data="/queries/fruit_batches" value="avg(loss_pct)" filters=["date_filter", "location_pick", "fruit_pick"] title="Mean shrink, closed batches (%)" fmt="num2" /%}
  {% /row %}
{% /row %}

{% row %}
  {% row width=32 card=true %}
    {% big_value data="/queries/fruit_batches" value="sum(spoiled_net_fruit_mass_est_kg)" filters=["date_filter", "location_pick", "fruit_pick"] title="Spoiled (kg)" fmt="num1" /%}
  {% /row %}
  {% row width=32 card=true %}
    {% big_value data="/queries/fruit_batches" value="sum(if(below_low_temp_msec > 0 or above_heat_msec > 0, 1, 0))" filters=["date_filter", "location_pick", "fruit_pick"] title="Batches with injury exposure" fmt="num0" /%}
  {% /row %}
  {% row width=32 card=true %}
    {% big_value data="/queries/fruit_batches" value="(sum(below_low_temp_msec) + sum(above_heat_msec)) / 60000.0 / nullif(sum(if(below_low_temp_msec > 0 or above_heat_msec > 0, 1, 0)), 0)" filters=["date_filter", "location_pick", "fruit_pick"] title="Mean exposure per exposed batch (min)" fmt="num0" /%}
  {% /row %}
{% /row %}

```sql band_hist
-- One row per (fruit, location, date, bin), zero-filled, so every bin is present and the x-axis stays in numeric order.
with fq as (
    -- Outliers are folded into the edge bins (<= -1.5 and >= 4.0) so the axis stays readable.
    select fruit_name, location, location_id, date_utc, least(greatest(mean_dev_bin, -1.5), 4.0) as mean_dev_bin
    from {{ "/queries/fruit_batches" }}
    where mean_dev_bin is not null
),
bins as (select distinct mean_dev_bin from fq),
combos as (select distinct fruit_name, location, location_id, date_utc from fq),
counts as (
    select fruit_name, location, location_id, date_utc, mean_dev_bin, count(*) as n
    from fq
    group by 1, 2, 3, 4, 5
)
select
    c.fruit_name,
    c.location,
    c.location_id,
    c.date_utc,
    b.mean_dev_bin,
    case when c.fruit_name = 'Avocado' then coalesce(n.n, 0) else 0 end as n_avocado,
    case when c.fruit_name = 'Blueberry' then coalesce(n.n, 0) else 0 end as n_blueberry
from combos as c
cross join bins as b
left join counts as n
    on n.fruit_name = c.fruit_name
    and n.location_id = c.location_id
    and n.date_utc = c.date_utc
    and n.mean_dev_bin = b.mean_dev_bin
order by b.mean_dev_bin
```

<!-- SECTION 1: DOES THE FRUIT STAY COLD? (physics) -->
{% row card=true %}
  {% row width=100 %}
    ## Does the fruit stay cold?
  {% /row %}

  {% row width=100 %}
    The setpoint is the fruit-specific target temperature, and the band is the setpoint plus or minus a tolerance. The values for each fruit are listed below.
  {% /row %}

  {% row width=100 %}
{% table data="fruit_bands" format_titles=false wrap_titles=true subtotals=false %}
  {% dimension value="Fruit" sort="asc" /%}
  {% dimension value="`Low-temp injury type`" /%}
  {% measure value="avg(setpoint_c) as `Setpoint C`" fmt="num1" /%}
  {% measure value="avg(tolerance_c) as `Tolerance C`" fmt="num1" /%}
  {% measure value="avg(band_low_c) as `Band low C`" fmt="num1" /%}
  {% measure value="avg(band_high_c) as `Band high C`" fmt="num1" /%}
  {% measure value="avg(low_temp_injury_c) as `Low-temp injury C`" fmt="num1" /%}
  {% measure value="avg(heat_risk_c) as `Heat risk C`" fmt="num1" /%}
{% /table %}
  {% /row %}

  {% row width=100 %}
    Mean temperature deviation from the setpoint, where &plusmn;1 is the edge of the tolerance band for the fruit's ideal temperature setting. Each bar represents a share of batches, and data was binned into 0.25 units. A batch past +1 averaged warmer than its fruit's band.
    Avocado batches sit mostly inside the band, while blueberry batches often sit above the band.
  {% /row %}

  {% row width=100 %}
{% combo_chart
  data="band_hist"
  x="mean_dev_bin"
  order="mean_dev_bin"
  filters=["date_filter", "location_pick"]
  x_axis_options={ title = "Mean pulp temperature relative to setpoint (tolerance units; ±1 = band edge)" }
  y_axis_options={ title = "Share of that fruit's batches" title_position = "side" }
  y_fmt="pct1"
  legend=false
  chart_options={ color_palette = ["#568203", "#3b82f6"] }
  echarts_options={
    tooltip = { trigger = "axis" }
    legend = { show = true top = 0 left = "center" data = ["Avocado", "Blueberry"] }
    grid = { top = 35 }
    series = [
      { name = "Avocado" stack = "avocado" },
      { name = "Blueberry" stack = "blueberry" }
    ]
  }
%}
  {% bar y="sum(n_avocado) / nullif(sum(sum(n_avocado)) over (), 0)"
    options={ color="#568203" }
    tooltip_fields=[ { value="sum(n_avocado)" label="Avocado batches" fmt="num0" } ]
  /%}
  {% bar y="sum(n_blueberry) / nullif(sum(sum(n_blueberry)) over (), 0)"
    options={ color="#3b82f6" }
    tooltip_fields=[ { value="sum(n_blueberry)" label="Blueberry batches" fmt="num0" } ]
  /%}
{% /combo_chart %}

    <!-- 1.2 Pull-down: incoming temperature vs time to reach the band -->
    How long it takes for arriving batches to reach their ideal temperature setting. Each dot represents a batch. Fruit batches can arrive colder or warmer than the temperature setting, so plot will generally display cold and warm tails.
    {% custom_echart
      data="/queries/fruit_batches"
      title="Pull-down: incoming temperature vs time to band"
      height=380
      filters=["date_filter", "location_pick", "fruit_pick"]
    %}
    {
      grid: { top: 30, left: 60, right: 30, bottom: 50 },
      tooltip: {
        trigger: 'item',
        formatter: (p) => {
          const r = Array.isArray(p.value) ? Object.fromEntries(p.dimensionNames.map((n, i) => [n, p.value[i]])) : p.value;
          return 'Batch ' + r.batch_id + ' · ' + r.fruit_name + '<br/>'
            + 'Incoming: ' + fmt(r.incoming_pulp_temperature_c, 'num1') + ' °C<br/>'
            + 'Time to band: ' + fmt(r.time_to_band_sec / 3600, 'num1') + ' h';
        }
      },
      xAxis: { type: 'value', scale: true, name: 'Incoming pulp temp (°C)', nameLocation: 'middle', nameGap: 32 },
      yAxis: { type: 'value', min: 0, max: 21600, interval: 3600, name: 'Time to band (h, capped at 6)', nameLocation: 'middle', nameGap: 42, axisLabel: { formatter: (v) => (v / 3600).toFixed(0) } },
      series: [
        { type: 'scatter', symbolSize: 6, itemStyle: { opacity: 0.6 }, encode: { x: 'incoming_pulp_temperature_c', y: 'time_to_band_sec' } }
      ]
    }
    {% /custom_echart %}
  {% /row %}

  {% row width=100 %}
    <!-- 1.3 Share of pulp time inside the band, by location (time-weighted over batches) -->
    Share of recorded pulp time inside the temperature band, pooled across batches.
  {% /row %}

  {% row width=100 %}
{% bar_chart
  data="/queries/fruit_batches"
  x="location"
  y="sum(in_band_msec) * 100.0 / (sum(in_band_msec) + sum(out_band_msec))"
  filters=["date_filter", "fruit_pick"]
  y_fmt="num1"
  y_axis_options={ title = "Pulp time in band (%)" title_position = "side" max = 100 }
  echarts_options={ series = [ { name = "Pulp time in band (%)" } ] }
%}
{% /bar_chart %}
  {% /row %}
{% /row %}

<!-- SECTION 2: ONE BATCH IN DETAIL -->
{% row card=true %}
  {% row width=100 %}
    ## One batch in detail
  {% /row %}

  {% row width=100 %}
Hourly averaged pulp temperature against room temperature for a single batch over the course of the batch dwell time in hours since arrival. Setpoint is displayed as a gray broken line.
  {% /row %}

  {% row width=100 %}
    {% dropdown
      id="batch_pick"
      data="/queries/fruit_batches_conditions_hourly"
      value_column="batch_id"
      order="batch_id"
      select_first=true
      filters=["location_pick", "date_filter", "fruit_pick"]
      title="Batch ID"
    /%}
  {% /row %}

  {% row width=100 %}
    <!-- 2.1 Pulp vs room temperature. No date_filter: a batch spans days and would be cut. -->
    {% custom_echart
      data="/queries/fruit_batches_conditions_hourly"
      title="Pulp vs room temperature"
      height=380
      filters=["location_pick", "batch_pick"]
      order="hours_since_arrival"
    %}
    {
      grid: { top: 40, left: 60, right: 30, bottom: 50 },
      legend: { top: 0, data: ['Pulp (avg)', 'Room', 'Setpoint'] },
      tooltip: { trigger: 'axis', valueFormatter: (v) => fmt(v, 'num2') },
      xAxis: { type: 'value', min: 0, max: 'dataMax', name: 'Hours since arrival', nameLocation: 'middle', nameGap: 32, axisLabel: { formatter: (v) => String(Number(v.toFixed(1))) } },
      yAxis: { type: 'value', scale: true, name: 'Temperature (°C)', nameLocation: 'middle', nameGap: 42 },
      series: [
        { type: 'line', name: 'Pulp (avg)', showSymbol: false, encode: { x: 'hours_since_arrival', y: 'avg_pulp_temp_c' } },
        { type: 'line', name: 'Room', showSymbol: false, lineStyle: { type: 'dashed' }, encode: { x: 'hours_since_arrival', y: 'avg_room_temp_c' } },
        { type: 'line', name: 'Setpoint', showSymbol: false, lineStyle: { type: 'dotted', color: '#9ca3af' }, itemStyle: { color: '#9ca3af' }, encode: { x: 'hours_since_arrival', y: 'setpoint_c' } }
      ]
    }
    {% /custom_echart %}

  {% /row %}
{% /row %}

<!-- SECTION 3: BUSINESS SIDE -->
{% row card=true %}
  {% row width=100 %}
    ## Storage and orders
  {% /row %}

  {% row width=100 %}
Fruit mass loss as a percentage of recorded arrival mass against mass-weighted dwell time, defined as average time per kilogram of the batch in storage. Fruits lose mass by transpiration, and the loss percentage rises with dwell time and stays within about 1%. Factors that can affect loss rate include room temperature and humidity. Normal short term (< 7 days) mass losses should be up to about 1% for both blueberries and avocados (see sources in the Notes).
  {% /row %}

<!-- (old location dropdown, replaced by location_pick)
  {% row width=100 %}
    {% dropdown
      id="location_biz"
      data="/queries/fruit_batches"
      value_column="location"
      order="location_id"
      select_first=true
      title="Location"
    /%}
  {% /row %}
-->

  {% row width=100 %}
    <!-- 3.1 Shrink vs dwell (closed-out batches only; loss_pct and mean_dwell_hours are null otherwise) -->
    {% custom_echart
      data="/queries/fruit_batches"
      title="Shrink vs time in storage (closed batches)"
      height=380
      filters=["date_filter", "location_pick", "fruit_pick"]
    %}
    {
      grid: { top: 30, left: 60, right: 30, bottom: 50 },
      tooltip: {
        trigger: 'item',
        formatter: (p) => {
          const r = Array.isArray(p.value) ? Object.fromEntries(p.dimensionNames.map((n, i) => [n, p.value[i]])) : p.value;
          return 'Batch ' + r.batch_id + ' · ' + r.fruit_name + '<br/>'
            + 'Dwell: ' + fmt(r.mean_dwell_hours, 'num1') + ' h<br/>'
            + 'Shrink: ' + fmt(r.loss_pct, 'num2') + ' %';
        }
      },
      xAxis: { type: 'value', scale: true, name: 'Mass-weighted dwell (h)', nameLocation: 'middle', nameGap: 32 },
      yAxis: { type: 'value', min: 0.0, scale: true, name: 'Shrink (% of arrival mass)', nameLocation: 'middle', nameGap: 46 },
      series: [
        { type: 'scatter', symbolSize: 6, itemStyle: { opacity: 0.6 }, encode: { x: 'mean_dwell_hours', y: 'loss_pct' } }
      ]
    }
    {% /custom_echart %}

    <!-- 3.2 Requested vs shipped. TODO: spoilage dumps (dispatch_type_code = -1) must be excluded. -->
    Orders are filled to at least the requested weight, therefore, some additional weight is often included as arriving fruit is packaged and sealed into boxes. Outbound order requests have discrete sizes, so the points cluster along a few requested sizes.
    {% custom_echart
      data="/queries/orders_fullfillment"
      title="Over-shipment per order, by requested size"
      height=380
      filters=["date_filter", "location_pick", "fruit_pick"]
    %}
    {
      grid: { top: 30, left: 60, right: 30, bottom: 50 },
      tooltip: {
        trigger: 'item',
        formatter: (p) => {
          const r = Array.isArray(p.value) ? Object.fromEntries(p.dimensionNames.map((n, i) => [n, p.value[i]])) : p.value;
          return 'Order ' + r.outbound_order_id + ' · ' + r.fruit_name + '<br/>'
            + 'Requested: ' + fmt(r.requested_net_fruit_mass_kg, 'num1') + ' kg<br/>'
            + 'Shipped: ' + fmt(r.total_net_mass_shipped_kg, 'num1') + ' kg<br/>'
            + 'Over-shipped by: ' + fmt(r.shipped_minus_requested_kg, 'num1') + ' kg';
        }
      },
      xAxis: { type: 'value', scale: true, name: 'Requested (kg)', nameLocation: 'middle', nameGap: 32 },
      yAxis: { type: 'value', scale: true, name: 'Shipped minus requested (kg)', nameLocation: 'middle', nameGap: 42 },
      series: [
        { type: 'scatter', symbolSize: 6, itemStyle: { opacity: 0.6 }, encode: { x: 'requested_net_fruit_mass_kg', y: 'shipped_minus_requested_kg' } }
      ]
    }
    {% /custom_echart %}
  {% /row %}

  <!-- 3.3 Grade mix: same pallets, share by grade at arrival vs at dispatch -->
  Dispatched fruit mass categorized by quality grade assigned at arrival (economy, standard, and premium).
  {% row width=100 %}
{% bar_chart
  data="/queries/grade_mix"
  x="location"
  y="sum(mass_kg)"
  series="grade_name"
  order="location, grade_rank desc"
  filters=["date_filter", "fruit_pick"]
  y_axis_options={ title = "Dispatched mass (kg)" title_position = "side" }
  chart_options={
    color_palette = ["#9ecae1", "#4292c6", "#08519c"]
  }
%}
{% /bar_chart %}
  {% /row %}
{% /row %}

### Notes

- The date range selects UTC dates. All times shown are site-local.
- The batch chart filters on arrival date (UTC), while the order chart on order date (UTC).
- Short-dwelling batches show just a few points in the single-batch chart.
- Shrink vs dwell plot is shown only for batches that are fully dispatched.
- Quality grade is only assigned and recorded at arrival.
- Fruit telemetry gaps (due to dropout) longer than 20 minutes are excluded and not counted as in or out of band.
- Sources for the expected short-term mass loss (up to about 1% over a week):
  - Blueberry:
    - Dekazos, E.D. and Smit, C.J.B. (1976). Effect of variety, packaging and storage conditions on the shelf life and quality of rabbiteye blueberries. Georgia Agricultural Research 18: 19-23. (Cited in the [paper below](https://scilit.com/publications/e13087866e6017f49aa59df53b280034).)
    - Miller, McDonald, Melvin and Munroe (1984). [Effect of Package Type and Storage Time-temperature on Weight Loss, Firmness, and Spoilage of Rabbiteye Blueberries](https://scilit.com/publications/e13087866e6017f49aa59df53b280034). HortScience 19: 638-640.
  - Avocado:
    - Pachón, Balaguera-López and Florez-Velasco (2022). [Postharvest behavior and chilling injury in avocado (Persea americana Mill) fruit cv. Hass treated with 1-methylcyclopropene, ethylene, and intermittent warming](https://www.redalyc.org/journal/1799/179975178003/html/). Revista Facultad Nacional de Agronomía Medellín 75(2).
