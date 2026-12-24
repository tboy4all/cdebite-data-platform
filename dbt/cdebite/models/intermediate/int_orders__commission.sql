-- int_orders__commission
-- Grain: ONE row per order_id that has a matching contract.
--
-- Point-in-time (SCD2) join: each order gets the contract that was valid
-- on the LISBON calendar day the order was PLACED.
--   * Lisbon day: contracts are business agreements on Portuguese days.
--     00:30 Lisbon on Oct 17 is still 23:30 UTC on Oct 16 (summer time).
--   * effective_from / effective_to are INCLUSIVE and back-to-back,
--     so BETWEEN matches exactly one contract.
-- If two contracts ever overlap, an order would match twice. The unique test
-- on order_id (intermediate yml) catches that BEFORE it doubles revenue.
-- onboarding_fee is NOT carried here: it is one-time per contract, not per order.

with orders as (

    select order_id, restaurant_id, placed_at
    from {{ ref('stg_postgres__orders') }}

),

contracts as (

    select * from {{ ref('stg_sheets__restaurant_contracts') }}

)

select
    o.order_id,
    c.contract_id,
    c.commission_rate
from orders o
inner join contracts c
    on  o.restaurant_id = c.restaurant_id
    and {{ to_lisbon('o.placed_at') }}::date
        between c.effective_from and c.effective_to
