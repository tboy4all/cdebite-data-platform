-- stg_postgres__orders
-- Grain: ONE row per order_id (its newest version).
--
-- Why dedup: the DAG extracts orders by updated_at with a lookback window,
-- so an order that changes over several days appears in several daily files
-- in RAW. RAW keeps all of them (history); staging keeps the newest.

with source as (

    select * from {{ source('postgres', 'orders') }}

),

latest as (

    select *
    from source
    -- Newest version per order. _ingested_at breaks ties when the same
    -- version was extracted twice (overlapping lookback windows).
    qualify row_number() over (
        partition by order_id
        order by updated_at desc, _ingested_at desc
    ) = 1

),

renamed as (

    select
        -- keys
        order_id,
        user_id,
        restaurant_id,
        courier_id,                                   -- null until a courier is assigned

        -- attributes
        lower(trim(order_status))            as order_status,
        -- upper() so it joins to the Sheets promo codes (mixed case there)
        nullif(upper(trim(promo_code)), '')  as promo_code,
        delivery_latitude::number(9, 6)      as delivery_latitude,
        delivery_longitude::number(9, 6)     as delivery_longitude,

        -- money, EUR: NUMBER(38,9) from the loader -> 2 decimals
        subtotal_amount::number(12, 2)       as subtotal_amount,
        delivery_fee::number(12, 2)          as delivery_fee,
        discount_amount::number(12, 2)       as discount_amount,
        total_amount::number(12, 2)          as total_amount,

        -- lifecycle timestamps, all UTC (see macros/to_utc.sql)
        {{ to_utc('placed_at') }}            as placed_at,
        {{ to_utc('preparing_at') }}         as preparing_at,
        {{ to_utc('picked_up_at') }}         as picked_up_at,
        {{ to_utc('delivered_at') }}         as delivered_at,
        {{ to_utc('cancelled_at') }}         as cancelled_at,
        {{ to_utc('updated_at') }}           as updated_at,

        -- load metadata (lineage back to the exact Parquet file)
        {{ to_utc('_ingested_at') }}         as _ingested_at,
        _source_file

    from latest

)

select * from renamed
