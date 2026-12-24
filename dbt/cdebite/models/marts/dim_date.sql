-- dim_date: one row per LISBON calendar day.
-- Grain: date_day. Range from vars date_spine_start / date_spine_end (dbt_project.yml).
--
-- Two jobs:
--   1. A normal date dimension for dashboards (weekday, weekend, month...).
--   2. The Lisbon-day boundaries expressed in UTC (day_start_utc / day_end_utc).
--      All our timestamps are UTC, so "which Lisbon day does this belong to?"
--      becomes a plain range check, e.g.
--          ts >= day_start_utc and ts < day_end_utc
--      int_courier_shift_days uses this to split shifts that cross midnight.
--
--   3. is_complete_day: is this day fully loaded yet? (from int_load_watermark)
--
-- Note on layering: intermediate models normally don't read marts. A date
-- spine is the accepted exception: every layer needs it.
-- Tests: unique + not_null on date_day, plus
-- tests/assert_dim_date_complete.sql (exactly one row per day in the range).

with spine as (

    -- generator() makes N empty rows. seq4() can have GAPS, so we number the
    -- rows with row_number() to get 0, 1, 2, ... with no holes.
    -- 3660 rows = about 10 years, more than the var range needs.
    select
        dateadd(
            day,
            row_number() over (order by seq4()) - 1,
            '{{ var("date_spine_start") }}'::date
        ) as date_day
    from table(generator(rowcount => 3660))

),

days as (

    select date_day
    from spine
    where date_day <= '{{ var("date_spine_end") }}'::date

),

lisbon_bounds as (

    select
        date_day,
        -- Lisbon midnight (start and end of the day) converted to UTC
        convert_timezone('Europe/Lisbon', 'UTC', date_day::timestamp_ntz)                    as day_start_utc,
        convert_timezone('Europe/Lisbon', 'UTC', dateadd(day, 1, date_day)::timestamp_ntz)   as day_end_utc
    from days

)

select
    date_day,

    -- calendar attributes
    year(date_day)                                   as year_number,
    quarter(date_day)                                as quarter_number,
    month(date_day)                                  as month_number,
    monthname(date_day)                              as month_name,       -- 'Oct'
    weekiso(date_day)                                as iso_week,
    dayofweekiso(date_day)                           as day_of_week,      -- 1 = Monday ... 7 = Sunday
    dayname(date_day)                                as day_name,         -- 'Thu'
    dayofweekiso(date_day) in (6, 7)                 as is_weekend,

    -- Lisbon day in UTC terms
    day_start_utc,
    day_end_utc,
    -- +1 in summer time (WEST), 0 in winter (WET)
    datediff('hour', day_start_utc, date_day::timestamp_ntz)  as lisbon_utc_offset_hours,
    -- 24 normally; 25 on 2026-10-25 (clocks go back), 23 on the spring change
    datediff('hour', day_start_utc, day_end_utc)              as hours_in_day,

    -- Data completeness (see int_load_watermark):
    --   TRUE  = the whole Lisbon day is loaded, its numbers are final
    --   FALSE = the day is still partial (or in the future). Dashboards
    --           should grey it out or show it separately, never next to
    --           complete days as if comparable.
    -- Edge: the first data day (Oct 1) starts 23:00 UTC Sep 30, before our
    -- data; it counts as complete but may miss one night hour.
    day_end_utc <= w.loaded_until_utc                         as is_complete_day

from lisbon_bounds
cross join {{ ref('int_load_watermark') }} w