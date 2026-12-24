-- Singular test: splitting shifts into Lisbon-day segments must not lose or
-- double any hours. Returns the shifts whose segments don't add up.
-- Severity error (default): a wrong split means wrong payroll in every mart.
--
-- A shift is also returned if it produced NO segments (the left join gives
-- NULL), e.g. shift_end_at <= shift_start_at, or a date outside dim_date's range.

with shifts as (

    select shift_id, shift_hours
    from {{ ref('stg_sheets__courier_shifts') }}

),

split as (

    select shift_id, sum(segment_hours) as split_hours
    from {{ ref('int_courier_shift_days') }}
    group by shift_id

)

select
    s.shift_id,
    s.shift_hours,
    sp.split_hours
from shifts s
left join split sp on s.shift_id = sp.shift_id
where sp.split_hours is null
   or abs(s.shift_hours - sp.split_hours) > 0.01