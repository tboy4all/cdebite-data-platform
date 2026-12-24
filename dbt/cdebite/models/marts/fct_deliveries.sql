-- fct_deliveries: delivery performance.
-- Grain: ONE row per DELIVERED order.
--
-- Lifecycle stages (minutes, decimals):
--   placed --accept--> preparing --prep--> picked_up --transit--> delivered
--   delivery_minutes = placed -> delivered (what the customer experiences)
-- is_late = delivery_minutes > var('late_delivery_minutes') (60).
--   The 60 min comes from the project lead as an ANALYTICAL business rule,
--   not from the data. It is a var so it can be changed in one place.
--
-- Courier vehicle is taken POINT-IN-TIME from dim_couriers (SCD2): the
-- version that was valid when the order was delivered.

with orders as (

    select * from {{ ref('stg_postgres__orders') }}
    where order_status = 'delivered'

),

restaurants as (

    select restaurant_id, city, avg_prep_time_mins
    from {{ ref('stg_postgres__restaurants') }}

),

couriers as (

    select courier_id, courier_version_id, vehicle_type, valid_from, valid_to
    from {{ ref('dim_couriers') }}

),

gps as (

    select * from {{ ref('int_gps__per_order') }}

),

joined as (

    select
        -- keys
        o.order_id,
        o.courier_id,
        c.courier_version_id,
        o.restaurant_id,
        o.user_id,

        -- where / when (Lisbon for reporting)
        r.city,
        {{ to_lisbon('o.placed_at') }}::date                          as order_date,
        hour({{ to_lisbon('o.placed_at') }})                          as order_hour,
        c.vehicle_type,

        -- lifecycle timestamps (UTC)
        o.placed_at,
        o.preparing_at,
        o.picked_up_at,
        o.delivered_at,

        -- stage durations in minutes
        (datediff('second', o.placed_at,    o.preparing_at) / 60.0)::number(10, 2) as accept_minutes,
        (datediff('second', o.preparing_at, o.picked_up_at) / 60.0)::number(10, 2) as prep_minutes,
        (datediff('second', o.picked_up_at, o.delivered_at) / 60.0)::number(10, 2) as transit_minutes,
        (datediff('second', o.placed_at,    o.delivered_at) / 60.0)::number(10, 2) as delivery_minutes,

        -- restaurant promise vs reality
        r.avg_prep_time_mins                                          as expected_prep_minutes,

        -- GPS
        coalesce(g.ping_count, 0)                                     as ping_count,
        g.gps_distance_km,
        g.avg_speed_kmh,
        g.max_speed_kmh

    from orders o
    left join restaurants r on o.restaurant_id = r.restaurant_id
    left join gps g         on o.order_id = g.order_id
    -- point-in-time (SCD2) join: the courier version valid at delivery time
    left join couriers c
        on  o.courier_id    = c.courier_id
        and o.delivered_at >= c.valid_from
        and o.delivered_at <  c.valid_to

)

select
    *,
    delivery_minutes > {{ var('late_delivery_minutes') }}            as is_late,
    (prep_minutes - expected_prep_minutes)::number(10, 2)           as prep_delay_minutes
from joined
