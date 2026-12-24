-- stg_postgres__order_items
-- Grain: ONE row per order_item_id.
-- Order items have only created_at (we assume they never change), so there is
-- no "newest version" to pick. Duplicates can still exist because lookback
-- windows overlap, so we keep the most recently ingested copy.

with source as (

    select * from {{ source('postgres', 'order_items') }}

),

latest as (

    select *
    from source
    qualify row_number() over (
        partition by order_item_id
        order by _ingested_at desc
    ) = 1

),

renamed as (

    select
        -- keys
        order_item_id,
        order_id,

        -- attributes
        trim(item_name)                  as item_name,
        lower(trim(item_category))       as item_category,
        quantity::integer                as quantity,
        unit_price::number(12, 2)        as unit_price,
        line_total::number(12, 2)        as line_total,

        -- timestamps, UTC
        {{ to_utc('created_at') }}       as created_at,

        -- load metadata
        {{ to_utc('_ingested_at') }}     as _ingested_at,
        _source_file

    from latest

)

select * from renamed
