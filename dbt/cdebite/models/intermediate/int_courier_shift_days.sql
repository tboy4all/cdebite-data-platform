-- int_courier_shift_days
-- Grain: ONE row per (shift_id, Lisbon work_date) = one "segment" of a shift.
--
-- Why: a shift 19:00-03:00 belongs to TWO Lisbon days: 5 hours on day 1 and
-- 3 hours on day 2. Before, the whole shift counted on its start day, which
-- overstated day 1's courier cost and understated day 2's.
--
-- How:
--   1. Join each shift to every Lisbon day it OVERLAPS
--        shift_start < day_end  AND  shift_end > day_start   (classic overlap test)
--   2. Clip the shift to that day:
--        segment_start = GREATEST(shift_start, day_start)
--        segment_end   = LEAST(shift_end, day_end)
--   3. Pay that segment: segment_hours x base_hourly_rate
-- Everything is compared in UTC: shifts are UTC (lead confirmed) and dim_date
-- gives each Lisbon day's boundaries in UTC.
--
-- Guard: tests/assert_shift_hours_preserved.sql checks that the segments of
-- every shift add up to the original shift_hours (no hours lost or doubled).

with shifts as (

    select * from {{ ref('stg_sheets__courier_shifts') }}

),

days as (

    select date_day, day_start_utc, day_end_utc
    from {{ ref('dim_date') }}

),

segments as (

    select
        s.shift_id,
        s.courier_id,
        lower(trim(s.city))                          as city_key,
        s.vehicle_type,
        d.date_day                                   as work_date,
        greatest(s.shift_start_at, d.day_start_utc)  as segment_start_at,
        least(s.shift_end_at, d.day_end_utc)         as segment_end_at,
        s.shift_hours,
        s.base_hourly_rate,
        s.peak_bonus_per_order
    from shifts s
    inner join days d
        on  s.shift_start_at < d.day_end_utc
        and s.shift_end_at   > d.day_start_utc

)

select
    shift_id || '|' || to_char(work_date, 'YYYY-MM-DD')                 as shift_day_id,
    shift_id,
    courier_id,
    city_key,
    vehicle_type,
    work_date,
    segment_start_at,
    segment_end_at,
    datediff('minute', segment_start_at, segment_end_at) / 60.0         as segment_hours,
    shift_hours,
    base_hourly_rate,
    peak_bonus_per_order,
    (datediff('minute', segment_start_at, segment_end_at) / 60.0
        * base_hourly_rate)::number(12, 2)                               as segment_base_pay
from segments