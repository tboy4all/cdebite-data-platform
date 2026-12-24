-- dim_users: one row per customer, with cohort fields.
-- Grain: user_id.
--
-- PII MINIMISATION (GDPR): full_name, email and phone_number are deliberately
-- NOT carried into marts. Analysts need behaviour, not identities, and every
-- copy of personal data is one more place to erase on a "right to be
-- forgotten" request. They remain in STAGING (views over RAW) only.
--
-- Cohort fields (signup_month, first_order_month) power retention questions:
-- "of the users who signed up in October, how many ordered again?"

with users as (

    select * from {{ ref('stg_postgres__users') }}

),

order_stats as (

    select
        user_id,
        min(order_date)                                    as first_order_date,
        max(order_date)                                    as last_order_date,
        count(*)                                           as lifetime_orders,
        count_if(is_delivered)                             as lifetime_delivered_orders,
        -- GMV = what customers paid for delivered orders
        sum(iff(is_delivered, total_amount, 0))            as lifetime_gmv,
        count_if(is_delivered and has_promo)               as lifetime_promo_orders
    from {{ ref('fct_orders') }}
    group by user_id

)

select
    u.user_id,
    u.city,
    u.account_status,
    u.account_status = 'deleted'                           as is_deleted,

    -- signup (UTC timestamp + Lisbon date/month for reporting)
    u.signup_at,
    {{ to_lisbon('u.signup_at') }}::date                   as signup_date,
    date_trunc('month', {{ to_lisbon('u.signup_at') }}::date) as signup_month,

    -- ordering behaviour (Lisbon dates, from fct_orders)
    o.first_order_date,
    date_trunc('month', o.first_order_date)                as first_order_month,
    o.last_order_date,
    coalesce(o.lifetime_orders, 0)                         as lifetime_orders,
    coalesce(o.lifetime_delivered_orders, 0)               as lifetime_delivered_orders,
    coalesce(o.lifetime_gmv, 0)::number(12, 2)             as lifetime_gmv,
    coalesce(o.lifetime_promo_orders, 0)                   as lifetime_promo_orders,
    coalesce(o.lifetime_delivered_orders, 0) > 1           as is_repeat_customer

from users u
left join order_stats o on u.user_id = o.user_id
