-- stg_postgres__users
-- Grain: ONE row per user_id (newest version).
-- Contains PII (full_name, email, phone_number). Marts should only expose
-- what analysts need; a masking policy is an optional extra later.

with source as (

    select * from {{ source('postgres', 'users') }}

),

latest as (

    select *
    from source
    qualify row_number() over (
        partition by user_id
        order by updated_at desc, _ingested_at desc
    ) = 1

),

renamed as (

    select
        -- keys
        user_id,

        -- attributes
        trim(full_name)                  as full_name,
        lower(trim(email))               as email,
        trim(phone_number)               as phone_number,
        trim(city)                       as city,
        lower(trim(account_status))      as account_status,

        -- timestamps, UTC
        {{ to_utc('signup_at') }}        as signup_at,
        {{ to_utc('updated_at') }}       as updated_at,

        -- load metadata
        {{ to_utc('_ingested_at') }}     as _ingested_at,
        _source_file

    from latest

)

select * from renamed
