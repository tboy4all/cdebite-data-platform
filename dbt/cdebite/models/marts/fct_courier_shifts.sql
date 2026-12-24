-- fct_courier_shifts: courier utilisation and idle cost.
-- Grain: ONE row per scheduled shift (shift_id).
--
-- Answers "are we paying couriers to wait?":
--   base_pay              = shift_hours x base_hourly_rate (paid whatever happens)
--   deliveries_in_shift   = this courier's deliveries completed inside the shift
--   deliveries_per_hour   = utilisation
--   is_idle_shift         = paid shift with zero deliveries inside it
-- Context: on Oct 1 about 80% of deliveries happened OUTSIDE the courier's
-- scheduled shift, so low in-shift numbers are themselves a finding
-- (schedule adherence), not a bug.
--
-- is_fully_loaded: a shift is only judged once ALL of its hours are inside the
-- loaded data window (int_load_watermark). Otherwise a shift from a day we
-- have not loaded yet would look idle simply because its deliveries are
-- missing. Dashboards should filter on is_fully_loaded.

with shifts as (

    select * from {{ ref('stg_sheets__courier_shifts') }}

),

deliveries as (

    select order_id, courier_id, delivered_at
    from {{ ref('fct_deliveries') }}

),

watermark as (

    select loaded_from_utc, loaded_until_utc
    from {{ ref('int_load_watermark') }}

),

in_shift as (

    select
        s.shift_id,
        count(d.order_id) as deliveries_in_shift
    from shifts s
    left join deliveries d
        on  d.courier_id    = s.courier_id
        and d.delivered_at >= s.shift_start_at
        and d.delivered_at <  s.shift_end_at
    group by s.shift_id

)

select
    s.shift_id,
    s.courier_id,
    s.city,
    s.vehicle_type,
    s.shift_start_at,
    s.shift_end_at,
    {{ to_lisbon('s.shift_start_at') }}::date                         as shift_date,
    s.shift_hours,
    s.base_hourly_rate,
    s.peak_bonus_per_order,

    (s.shift_hours * s.base_hourly_rate)::number(12, 2)               as base_pay,
    i.deliveries_in_shift,
    (i.deliveries_in_shift / nullif(s.shift_hours, 0))::number(6, 2)  as deliveries_per_hour,
    i.deliveries_in_shift = 0                                         as is_idle_shift,
    (s.shift_hours * s.base_hourly_rate
        + s.peak_bonus_per_order * i.deliveries_in_shift)::number(12, 2) as shift_pay_estimate,

    s.shift_start_at >= w.loaded_from_utc
        and s.shift_end_at <= w.loaded_until_utc                      as is_fully_loaded

from shifts s
inner join in_shift i on s.shift_id = i.shift_id
cross join watermark w
