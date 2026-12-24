-- int_load_watermark
-- Grain: EXACTLY ONE row. "How far has the pipeline loaded?"
--
-- The loader writes one file per UTC day: .../dt=YYYY-MM-DD/...
--   loaded_from_utc  = start of the oldest dt
--   loaded_until_utc = END of the newest dt (everything before it is loaded)
-- We read it from orders because orders is THE daily business table and the
-- DAG runs dbt only after all loads have succeeded.
--
-- Used by:
--   dim_date.is_complete_day           -> dashboards can grey out partial days
--   int_orders__courier_cost           -> cost only complete Lisbon days
--   fct_courier_shifts.is_fully_loaded -> don't call a shift "idle" before
--                                         its deliveries are loaded
-- One definition, used everywhere: "is this period complete?" can never get
-- two different answers in two models.

with loaded_days as (

    select distinct
        regexp_substr(_source_file, 'dt=([0-9]{4}-[0-9]{2}-[0-9]{2})', 1, 1, 'e', 1)::date as dt
    from {{ ref('stg_postgres__orders') }}

)

select
    min(dt)                                   as loaded_from_date,
    max(dt)                                   as loaded_through_date,
    min(dt)::timestamp_ntz                    as loaded_from_utc,
    dateadd(day, 1, max(dt))::timestamp_ntz   as loaded_until_utc
from loaded_days
