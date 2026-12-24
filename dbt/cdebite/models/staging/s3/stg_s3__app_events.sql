-- stg_s3__app_events
-- Grain: ONE row per event_id.
--
-- Events are immutable and each day is its own file, so duplicates should
-- not exist. We still dedup on event_id: event streams are "at least once"
-- by nature, and the unique test below proves the result.

with source as (

    select * from {{ source('s3', 'app_events') }}

),

deduped as (

    select *
    from source
    qualify row_number() over (
        partition by event_id
        order by _ingested_at desc
    ) = 1

),

renamed as (

    select
        -- keys
        event_id,
        session_id,
        user_id,
        order_id,                                    -- set on order events only
        restaurant_id,                               -- set from restaurant_viewed on

        -- attributes
        lower(trim(event_name))               as event_name,
        lower(trim(device_platform))          as device_platform,
        trim(app_version)                     as app_version,
        trim(city)                            as city,
        nullif(upper(trim(promo_code)), '')   as promo_code,

        -- EVENT_PROPERTIES arrives as a JSON *string*. Parse it once:
        -- keep the full VARIANT for future keys, and pull out the two keys
        -- that exist today. ::number(12,2) also fixes float noise
        -- (63.510000000000005 -> 63.51).
        try_parse_json(event_properties)                              as event_properties,
        try_parse_json(event_properties):cart_value::number(12, 2)    as cart_value,
        try_parse_json(event_properties):item_count::integer          as item_count,

        -- timestamps, UTC
        {{ to_utc('event_timestamp') }}       as event_at,
        -- The SOURCE's own ingestion time (app -> event bucket). Renamed so it
        -- never gets confused with OUR _ingested_at below.
        {{ to_utc('ingested_at') }}           as source_ingested_at,

        -- load metadata
        {{ to_utc('_ingested_at') }}          as _ingested_at,
        _source_file

    from deduped

)

select * from renamed
