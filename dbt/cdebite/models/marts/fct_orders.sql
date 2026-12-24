-- fct_orders: order-level profitability
-- Grain: ONE row per order_id (every order, any status).
-- Materialized as a TABLE (dbt_project.yml: marts = table): dashboards read it
-- many times a day, so we compute the joins once per run.
--
-- PROFIT DEFINITION (assumptions, written in the README; confirm with the lead):
--   Platform revenue  = commission (subtotal x commission_rate) + delivery_fee
--   Platform costs    = discount (we assume CDEBite funds promos)
--                     + courier_cost (city-day cost pool, see int_orders__courier_cost)
--                     + approved refunds
--   contribution_margin = revenue - costs
-- Revenue and costs other than refunds count only for DELIVERED orders.
-- A refund is money out whatever the status.
-- A NULL margin is deliberate: it means "missing contract or shift", NOT zero.
-- Tests on commission_rate / courier_cost report how often that happens.

with orders as (

    select * from {{ ref('stg_postgres__orders') }}

),

items      as ( select * from {{ ref('int_order_items__per_order') }} ),
payments   as ( select * from {{ ref('int_payments__per_order') }} ),
refunds    as ( select * from {{ ref('int_refunds__per_order') }} ),
commission as ( select * from {{ ref('int_orders__commission') }} ),
courier    as ( select * from {{ ref('int_orders__courier_cost') }} ),
campaigns  as ( select campaign_promo_id, promo_code from {{ ref('stg_sheets__marketing_campaigns') }} ),

joined as (

    select
        -- keys
        o.order_id,
        o.user_id,
        o.restaurant_id,
        o.courier_id,
        o.promo_code,
        cp.campaign_promo_id,
        cm.contract_id,

        -- status
        o.order_status,
        o.order_status = 'delivered'                 as is_delivered,
        o.order_status = 'cancelled'                 as is_cancelled,
        o.promo_code is not null                     as has_promo,

        -- time: UTC for joins, Lisbon for business reporting
        o.placed_at,
        o.delivered_at,
        {{ to_lisbon('o.placed_at') }}               as placed_at_lisbon,
        {{ to_lisbon('o.placed_at') }}::date         as order_date,
        hour({{ to_lisbon('o.placed_at') }})         as order_hour,

        -- basket
        coalesce(i.line_count, 0)                    as line_count,
        coalesce(i.item_quantity, 0)                 as item_quantity,
        i.items_subtotal,

        -- what the customer was charged
        o.subtotal_amount,
        o.delivery_fee,
        o.discount_amount,
        o.total_amount,

        -- payments
        coalesce(p.payment_attempts, 0)              as payment_attempts,
        coalesce(p.failed_payment_attempts, 0)       as failed_payment_attempts,
        coalesce(p.paid_amount, 0)                   as paid_amount,
        coalesce(p.is_paid, false)                   as is_paid,
        p.final_payment_method,

        -- refunds
        coalesce(r.refund_ticket_count, 0)           as refund_ticket_count,
        coalesce(r.refund_approved_amount, 0)        as refund_approved_amount,
        coalesce(r.refund_pending_amount, 0)         as refund_pending_amount,

        -- unit economics inputs
        cm.commission_rate,
        cc.courier_cost

    from orders o
    -- LEFT joins everywhere: an order must never disappear because a lookup is missing
    left join items      i  on o.order_id   = i.order_id
    left join payments   p  on o.order_id   = p.order_id
    left join refunds    r  on o.order_id   = r.order_id
    left join commission cm on o.order_id   = cm.order_id
    left join courier    cc on o.order_id   = cc.order_id
    left join campaigns  cp on o.promo_code = cp.promo_code

),

economics as (

    select
        *,
        iff(is_delivered, subtotal_amount * commission_rate, 0)::number(12, 2) as commission_revenue,
        iff(is_delivered, delivery_fee, 0)                                    as delivery_fee_revenue,
        iff(is_delivered, discount_amount, 0)                                 as discount_cost,
        iff(is_delivered, courier_cost, 0)                                    as courier_cost_incurred
    from joined

)

select
    *,
    commission_revenue + delivery_fee_revenue                         as platform_revenue,
    (commission_revenue + delivery_fee_revenue
        - discount_cost - courier_cost_incurred
        - refund_approved_amount)::number(12, 2)                      as contribution_margin
from economics