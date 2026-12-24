-- fct_promo_redemptions: did promos follow their rules, and did they pay off?
-- Grain: ONE row per order that used a promo code (any status).
--
-- Each redemption is checked against the campaign sheet:
--   is_known_campaign   the code exists in the sheet
--   is_within_dates     Lisbon order_date between start_date and end_date (inclusive)
--   is_target_city      target_city = 'ALL' or the restaurant's city
--   meets_min_subtotal  subtotal >= min_order_subtotal
--   is_valid_redemption all of the above
--   discount_matches_rule  the discount charged = what the rule says
--       percentage   -> subtotal x discount_rate
--       fixed_amount -> discount_value
-- is_first_order: the user's first order in our data. Promos that bring NEW
-- customers are worth more than discounts given to existing ones.
-- Rule flags are FALSE (not NULL) for unknown codes, so counting is simple.

with orders as (

    select * from {{ ref('fct_orders') }}

),

first_orders as (

    select
        order_id,
        row_number() over (partition by user_id order by placed_at, order_id) = 1 as is_first_order
    from orders

),

promo_orders as (

    select * from orders where has_promo

),

campaigns as (

    select * from {{ ref('stg_sheets__marketing_campaigns') }}

),

restaurants as (

    select restaurant_id, city from {{ ref('stg_postgres__restaurants') }}

),

joined as (

    select
        o.order_id,
        o.user_id,
        o.restaurant_id,
        r.city,
        o.order_date,
        o.order_status,
        o.is_delivered,
        o.promo_code,
        c.campaign_promo_id,
        c.campaign_name,
        c.discount_type,
        c.discount_value,
        c.min_order_subtotal,
        c.target_city,
        c.start_date,
        c.end_date,
        o.subtotal_amount,
        o.discount_amount,
        o.contribution_margin,
        f.is_first_order,

        case c.discount_type
            when 'percentage'   then o.subtotal_amount * c.discount_rate
            when 'fixed_amount' then c.discount_value
        end::number(12, 2)                                                   as expected_discount,

        c.campaign_promo_id is not null                                      as is_known_campaign,
        coalesce(o.order_date between c.start_date and c.end_date, false)    as is_within_dates,
        coalesce(c.target_city = 'ALL'
                 or lower(c.target_city) = lower(r.city), false)             as is_target_city,
        coalesce(o.subtotal_amount >= c.min_order_subtotal, false)           as meets_min_subtotal

    from promo_orders o
    left join campaigns   c on o.promo_code    = c.promo_code
    left join restaurants r on o.restaurant_id = r.restaurant_id
    left join first_orders f on o.order_id     = f.order_id

)

select
    *,
    is_known_campaign and is_within_dates
        and is_target_city and meets_min_subtotal                           as is_valid_redemption,
    coalesce(abs(discount_amount - expected_discount) <= 0.01, false)       as discount_matches_rule
from joined
