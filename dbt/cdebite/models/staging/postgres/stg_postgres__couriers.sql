-- stg_postgres__couriers
-- Grain: ONE row per courier_id, as of the MOST RECENT load.
--
-- Couriers are fully reloaded every run, so RAW holds a complete copy per day.
-- Different rule from orders: we keep only the newest LOAD, not the newest
-- row per key. If a courier disappears from the source, they disappear here
-- too, and the snapshot (SNAPSHOTS schema, next step) can record that.
-- Courier history (city / vehicle changes) is the snapshot's job, not ours.

with source as (

    select * from {{ source('postgres', 'couriers') }}

),

latest_load as (

    select *
    from source
    -- The file we ingested most recently. We use ingestion time, not the
    -- dt=... in the path, because rerunning an old day writes an old dt
    -- with new data.
    where _source_file = (
        select _source_file
        from source
        order by _ingested_at desc
        limit 1
    )

),

deduped as (

    select *
    from latest_load
    -- Safety net: one load should never contain a courier twice.
    qualify row_number() over (
        partition by courier_id
        order by _ingested_at desc
    ) = 1

),

renamed as (

    select
        -- keys
        courier_id,

        -- attributes
        trim(full_name)                  as full_name,
        trim(phone_number)               as phone_number,
        trim(city)                       as city,
        lower(trim(vehicle_type))        as vehicle_type,

        -- timestamps, UTC
        {{ to_utc('created_at') }}       as created_at,

        -- load metadata
        {{ to_utc('_ingested_at') }}     as _ingested_at,
        _source_file

    from deduped

)

select * from renamed
