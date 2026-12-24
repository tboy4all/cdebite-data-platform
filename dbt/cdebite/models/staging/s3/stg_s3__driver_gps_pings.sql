-- stg_s3__driver_gps_pings
-- Grain: ONE row per ping_id.
-- Same reasoning as app_events: immutable, one file per day, dedup as a
-- safety net for an "at least once" stream.

with source as (

    select * from {{ source('s3', 'driver_gps_pings') }}

),

deduped as (

    select *
    from source
    qualify row_number() over (
        partition by ping_id
        order by _ingested_at desc
    ) = 1

),

renamed as (

    select
        -- keys
        ping_id,
        courier_id,
        order_id,

        -- attributes
        lower(trim(courier_status))       as courier_status,
        -- FLOAT from Parquet -> fixed precision (about 10 cm for 6 decimals)
        latitude::number(9, 6)            as latitude,
        longitude::number(9, 6)           as longitude,
        speed_kmh::number(6, 2)           as speed_kmh,
        heading_deg::number(5, 1)         as heading_deg,
        accuracy_m::number(7, 1)          as accuracy_m,
        battery_pct::integer              as battery_pct,

        -- timestamps, UTC
        {{ to_utc('ping_timestamp') }}    as ping_at,       -- when the phone took the reading
        {{ to_utc('received_at') }}       as received_at,   -- when the server got it

        -- load metadata
        {{ to_utc('_ingested_at') }}      as _ingested_at,
        _source_file

    from deduped

)

select * from renamed
