-- stg_sheets__support_refunds
-- Grain: ONE row per ticket_id, from the latest full load.
--
-- Quirk: some order_id values were typed as '#' + UPPERCASE UUID
-- ('#C2C37A5D-...'). Postgres UUIDs are lowercase with no '#', so we strip
-- the '#' and lower-case it, otherwise the join to orders silently drops them.
-- The relationships test below shows how many still do not match.

with source as (

    {{ latest_load(source('sheets', 'support_refunds_disputes')) }}

),

renamed as (

    select
        -- keys
        trim(ticket_id)                                  as ticket_id,
        lower(ltrim(trim(order_id), '#'))                as order_id,

        -- attributes
        lower(trim(reason))                              as reason,
        lower(trim(status))                              as status,
        try_to_number(refund_amount, 12, 2)              as refund_amount,   -- EUR

        -- timestamps, UTC ('2026-10-02 4:36' -> see macros/parse_sheet_ts.sql)
        {{ parse_sheet_ts('created_at') }}               as created_at,

        -- load metadata
        {{ to_utc('_ingested_at') }}                     as _ingested_at,
        _source_file

    from source

)

select * from renamed
