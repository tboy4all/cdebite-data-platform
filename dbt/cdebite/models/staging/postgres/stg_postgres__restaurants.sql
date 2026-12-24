-- stg_postgres__restaurants
-- Grain: ONE row per restaurant_id (newest version).
-- Restaurants are extracted incrementally, so a hard delete in the source is
-- never seen here. The source uses is_active = false as a soft delete instead.

with source as (

    select * from {{ source('postgres', 'restaurants') }}

),

latest as (

    select *
    from source
    qualify row_number() over (
        partition by restaurant_id
        order by updated_at desc, _ingested_at desc
    ) = 1

),

renamed as (

    select
        -- keys
        restaurant_id,

        -- attributes
        trim(restaurant_name)              as restaurant_name,
        lower(trim(cuisine_type))          as cuisine_type,
        trim(city)                         as city,
        trim(street_address)               as street_address,
        latitude::number(9, 6)             as latitude,
        longitude::number(9, 6)            as longitude,
        avg_prep_time_mins::integer        as avg_prep_time_mins,
        is_active,

        -- timestamps, UTC
        {{ to_utc('created_at') }}         as created_at,
        {{ to_utc('updated_at') }}         as updated_at,

        -- load metadata
        {{ to_utc('_ingested_at') }}       as _ingested_at,
        _source_file

    from latest

)

select * from renamed
