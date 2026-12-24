-- int_order_items__per_order
-- Grain: ONE row per order_id.
-- Rolls the order lines up to the order, so fct_orders can join 1:1
-- (joining raw lines would multiply every order-level amount).

select
    order_id,
    count(*)            as line_count,      -- distinct menu lines
    sum(quantity)       as item_quantity,   -- total units
    sum(line_total)     as items_subtotal   -- should equal orders.subtotal_amount
from {{ ref('stg_postgres__order_items') }}
group by order_id
