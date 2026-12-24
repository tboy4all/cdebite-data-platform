-- fct_sessions: the app conversion funnel.
-- Grain: ONE row per session_id.
--
-- Funnel (from the events we saw):
--   1 app_opened -> 2 restaurant_viewed -> 3 item_added
--   -> 4 checkout_started -> 5 order_placed
-- Each step becomes a TRUE/FALSE flag; funnel_depth = deepest step reached.
-- Conversion rate between steps = count(step n+1) / count(step n).
--
-- has_matching_order checks the app's claim against the order system:
-- an order_placed event whose order_id is NOT in Postgres is a tracking or
-- integration gap (Oct 1: 500 order_placed events vs 484 orders).

with events as (

    select * from {{ ref('stg_s3__app_events') }}

),

sessions as (

    select
        session_id,
        -- these should be constant within a session; max() picks the value
        -- deterministically and ignores NULLs
        max(user_id)                                         as user_id,
        max(device_platform)                                 as device_platform,
        max(app_version)                                     as app_version,
        max(city)                                            as city,
        max(restaurant_id)                                   as restaurant_id,
        max(promo_code)                                      as promo_code,

        min(event_at)                                        as session_start_at,
        max(event_at)                                        as session_end_at,
        count(*)                                             as event_count,

        -- funnel step flags
        boolor_agg(event_name = 'app_opened')                as did_open_app,
        boolor_agg(event_name = 'restaurant_viewed')         as did_view_restaurant,
        boolor_agg(event_name = 'item_added')                as did_add_item,
        boolor_agg(event_name = 'checkout_started')          as did_start_checkout,
        boolor_agg(event_name = 'order_placed')              as did_place_order,

        max(iff(event_name = 'order_placed', order_id, null)) as order_id,
        max(cart_value)                                      as max_cart_value,
        max(item_count)                                      as max_item_count

    from events
    group by session_id

),

orders as (

    select order_id, is_delivered
    from {{ ref('fct_orders') }}

)

select
    s.*,
    {{ to_lisbon('s.session_start_at') }}::date              as session_date,
    hour({{ to_lisbon('s.session_start_at') }})              as session_hour,
    (datediff('second', s.session_start_at, s.session_end_at) / 60.0)::number(10, 2)
                                                             as session_minutes,
    case
        when s.did_place_order     then 5
        when s.did_start_checkout  then 4
        when s.did_add_item        then 3
        when s.did_view_restaurant then 2
        when s.did_open_app        then 1
        else 0
    end                                                      as funnel_depth,
    o.order_id is not null                                   as has_matching_order,
    coalesce(o.is_delivered, false)                          as order_delivered
from sessions s
-- lower(): event ids might not share the orders' casing; costs nothing to be safe
left join orders o on lower(s.order_id) = o.order_id
