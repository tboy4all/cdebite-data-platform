-- stg_postgres__payments
-- Grain: ONE row per payment_id (newest version).
-- An order can have several payments (attempt_number 1, 2, ... after failures).
-- Same incremental + lookback extraction as orders, so same dedup rule.

with source as (

    select * from {{ source('postgres', 'payments') }}

),

latest as (

    select *
    from source
    qualify row_number() over (
        partition by payment_id
        order by updated_at desc, _ingested_at desc
    ) = 1

),

renamed as (

    select
        -- keys
        payment_id,
        order_id,
        provider_txn_ref,

        -- attributes
        lower(trim(payment_method))      as payment_method,
        lower(trim(payment_status))      as payment_status,
        upper(trim(currency))            as currency,
        attempt_number::integer          as attempt_number,
        amount::number(12, 2)            as amount,

        -- timestamps, UTC
        {{ to_utc('created_at') }}       as created_at,
        {{ to_utc('updated_at') }}       as updated_at,

        -- load metadata
        {{ to_utc('_ingested_at') }}     as _ingested_at,
        _source_file

    from latest

)

select * from renamed
