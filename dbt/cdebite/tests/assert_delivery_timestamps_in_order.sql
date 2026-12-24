-- Singular test: a delivered order's lifecycle must move forward in time:
--   placed <= preparing <= picked_up <= delivered
-- A row here means negative stage durations, which would corrupt averages.
-- Severity warn: it is a SOURCE data-quality finding to report and count,
-- not something our pipeline caused or can fix.
{{ config(severity = 'warn') }}

select
    order_id,
    placed_at,
    preparing_at,
    picked_up_at,
    delivered_at
from {{ ref('fct_deliveries') }}
where preparing_at < placed_at
   or picked_up_at < preparing_at
   or delivered_at < picked_up_at
   or preparing_at is null
   or picked_up_at is null
