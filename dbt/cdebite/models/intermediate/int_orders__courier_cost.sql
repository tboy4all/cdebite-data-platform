-- int_orders__courier_cost
-- Grain: ONE row per DELIVERED order whose city-day has courier shifts.
--
-- WHY A COST POOL (decided 2026-12-22, see README):
--   Diagnostics on Oct 1 showed 328 of 407 delivered orders fall OUTSIDE their
--   courier's scheduled shift (only 23 within 1 h, so not a time-zone issue).
--   The shifts sheet is a schedule, not a log of the work actually done.
--   Matching each order to a shift therefore drops most of the cost.
--
-- RULE (city-day cost pool):
--   For every (city, Lisbon work date):
--     base_pay_pool  = SUM(base_hourly_rate x shift_hours) over that day's shifts
--     courier_cost   = base_pay_pool / delivered orders that day in that city
--                    + average peak_bonus_per_order of that day's shifts
--   + every delivered order gets a cost
--   + the whole payroll is kept, INCLUDING idle shifts
--   - two orders in the same city-day get the same cost (no per-trip precision)
--
-- Keys:
--   city      = the RESTAURANT's city (orders have no city of their own).
--   work_date = Lisbon date. Shift hours count on the Lisbon day they were
--               WORKED (shifts crossing midnight are split, see
--               int_courier_shift_days); orders on the date they were PLACED
--               (= fct_orders.order_date).
--               Why placed, not delivered: an order placed at 23:50 and
--               delivered at 00:20 would otherwise land in the NEXT day's pool.
--               On a partial load (e.g. only Oct 1 extracted) that next-day
--               pool has a handful of orders sharing a whole day's payroll,
--               which gives absurd costs.
-- City-days with shifts but NO delivered orders are idle payroll that cannot
-- reach any order. A courier-level mart will report those.
--
-- COMPLETE DAYS ONLY (added 2026-12-23):
--   The loader works in UTC days; pools use Lisbon days. In summer time
--   (UTC+1) the Lisbon day D+1 starts at 23:00 UTC on day D, so after loading
--   UTC day D we hold only ONE HOUR of Lisbon day D+1. Seen on the Oct 1 load:
--   4 orders formed an "Oct 2" pool and each was charged EUR 1,242.
--   In daily production this would happen EVERY run until the clocks change.
--   Rule: a Lisbon day is costed only when its END (converted to UTC) is
--   covered by what we have loaded. Orders of an incomplete day get NULL
--   courier_cost now and are filled on the next run (fct_orders is rebuilt
--   in full each run).
--   Known edge: the FIRST Lisbon day (Oct 1) starts at 23:00 UTC Sep 30,
--   before our data starts, so it can miss up to one night hour of orders.

with loaded_until as (

    -- One shared definition of "how far is the data loaded" (int_load_watermark)
    select loaded_until_utc from {{ ref('int_load_watermark') }}

),

delivered_orders as (

    select
        o.order_id,
        lower(trim(r.city))                           as city_key,
        {{ to_lisbon('o.placed_at') }}::date          as work_date
    from {{ ref('stg_postgres__orders') }} o
    inner join {{ ref('stg_postgres__restaurants') }} r
        on o.restaurant_id = r.restaurant_id
    cross join loaded_until l
    where o.order_status = 'delivered'
      -- keep the order only if its whole Lisbon day is loaded:
      -- end of that day (next Lisbon midnight) expressed in UTC <= loaded_until_utc
      and convert_timezone(
              'Europe/Lisbon', 'UTC',
              dateadd(day, 1, {{ to_lisbon('o.placed_at') }}::date)::timestamp_ntz
          ) <= l.loaded_until_utc

),

orders_per_city_day as (

    select city_key, work_date, count(*) as delivered_orders
    from delivered_orders
    group by city_key, work_date

),

shift_pool as (

    -- Built from shift SEGMENTS (int_courier_shift_days), so a shift that
    -- crosses midnight pays into each Lisbon day only for the hours worked
    -- on that day.
    select
        city_key,
        work_date,
        count(distinct shift_id)                       as shift_count,
        sum(segment_base_pay)                          as base_pay_pool,
        avg(peak_bonus_per_order)                      as avg_peak_bonus
    from {{ ref('int_courier_shift_days') }}
    group by city_key, work_date

)

select
    o.order_id,
    o.city_key                                                   as cost_city,
    o.work_date                                                  as cost_date,
    p.shift_count,
    p.base_pay_pool::number(12, 2)                               as base_pay_pool,
    c.delivered_orders                                           as pool_delivered_orders,
    (p.base_pay_pool / c.delivered_orders)::number(12, 2)        as allocated_base_pay,
    p.avg_peak_bonus::number(12, 2)                              as peak_bonus,
    (p.base_pay_pool / c.delivered_orders
        + p.avg_peak_bonus)::number(12, 2)                       as courier_cost
from delivered_orders o
inner join orders_per_city_day c
    on o.city_key = c.city_key and o.work_date = c.work_date
inner join shift_pool p
    on o.city_key = p.city_key and o.work_date = p.work_date