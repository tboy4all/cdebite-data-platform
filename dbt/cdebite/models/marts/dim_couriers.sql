-- dim_couriers: Type 2 courier dimension, built on the snapshot.
-- Grain: ONE row per courier VERSION (courier_version_id).
--   is_current = the row valid today.
--   For "what was this courier's vehicle when they delivered order X?" join on
--       courier_id AND event_time >= valid_from AND event_time < valid_to
--
-- THE FIRST-VERSION FIX:
--   dbt sets dbt_valid_from = the moment the snapshot FIRST RAN (2026-12-22),
--   not when the courier really started. Our orders are from Oct-Nov 2026, so
--   a point-in-time join would find NO courier version for any of them.
--   Standard fix: stretch each courier's FIRST version back to 1900-01-01
--   ("this is the oldest state we know"). Later versions keep their real
--   dbt_valid_from, so real changes still show up correctly.
--   PII (full_name, phone_number) is left out, as in dim_users.

with snap as (

    select * from {{ ref('snap_couriers') }}

)

select
    dbt_scd_id                                         as courier_version_id,
    courier_id,
    city,
    vehicle_type,
    created_at,

    iff(
        row_number() over (partition by courier_id order by dbt_valid_from) = 1,
        '1900-01-01'::timestamp_ntz,
        dbt_valid_from
    )                                                  as valid_from,
    dbt_valid_to                                       as valid_to,
    dbt_valid_to = '2099-12-31'::timestamp_ntz         as is_current

from snap
