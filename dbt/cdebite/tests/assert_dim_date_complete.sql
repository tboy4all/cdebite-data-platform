-- Singular test: dim_date must hold EXACTLY one row per day of the var range.
-- unique catches duplicate days; this catches MISSING days, e.g. if someone
-- widens date_spine_end beyond what generator(rowcount => 3660) can produce.
-- A missing day silently drops orders in inner joins and loses shift hours.
-- Returns one row (= fails) when the count is wrong.

with actual as (

    select count(*) as actual_days
    from {{ ref('dim_date') }}

),

expected as (

    select datediff(
               day,
               '{{ var("date_spine_start") }}'::date,
               '{{ var("date_spine_end") }}'::date
           ) + 1 as expected_days

)

select actual_days, expected_days
from actual
cross join expected
where actual_days <> expected_days
