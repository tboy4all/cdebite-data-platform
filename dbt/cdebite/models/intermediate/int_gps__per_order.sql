-- int_gps__per_order
-- Grain: ONE row per order_id that has GPS pings.
--
-- Turns the raw ping stream into per-delivery facts:
--   ping_count, first/last ping, distance travelled, average/max speed.
--
-- Distance = sum of the straight-line distances between CONSECUTIVE pings:
--   LAG() gets the previous ping of the same order (ordered by ping_at),
--   HAVERSINE(lat1, lon1, lat2, lon2) returns km on the Earth's surface.
--
-- Noise filter: pings with accuracy worse than gps_max_accuracy_m (default
-- 50 m) are dropped first. One bad ping 2 km away would otherwise add about
-- 4 km of fake distance (there and back).
-- var('name', default) means no dbt_project.yml change is needed;
-- override with --vars "{gps_max_accuracy_m: 30}".

with pings as (

    select order_id, ping_at, latitude, longitude, speed_kmh
    from {{ ref('stg_s3__driver_gps_pings') }}
    where order_id is not null
      and accuracy_m <= {{ var('gps_max_accuracy_m', 50) }}

),

with_previous as (

    select
        *,
        lag(latitude)  over (partition by order_id order by ping_at) as prev_latitude,
        lag(longitude) over (partition by order_id order by ping_at) as prev_longitude
    from pings

)

select
    order_id,
    count(*)                                                     as ping_count,
    min(ping_at)                                                 as first_ping_at,
    max(ping_at)                                                 as last_ping_at,
    coalesce(sum(
        iff(prev_latitude is null, 0,
            haversine(prev_latitude, prev_longitude, latitude, longitude))
    ), 0)::number(10, 3)                                         as gps_distance_km,
    avg(speed_kmh)::number(6, 2)                                 as avg_speed_kmh,
    max(speed_kmh)::number(6, 2)                                 as max_speed_kmh
from with_previous
group by order_id
