-- stg_sheets__restaurant_contracts
-- Grain: ONE row per contract_id, from the latest full load.
-- Source sheet name has a typo ("restuarant_..."); the loader already maps it.
--
-- This sheet is already a Type 2 slowly changing dimension:
--   one restaurant -> several contracts with back-to-back validity windows,
--   e.g. CTR-0001 2026-09-01..2026-10-16, then CTR-0002 2026-10-17..2099-12-31.
-- Dates are INCLUSIVE. 2099-12-31 is a sentinel for "still valid".
-- We keep the sentinel (it makes BETWEEN joins simple) and add is_current.
--
-- commission_pct is written as 25, meaning 25 %. We expose commission_rate =
-- 0.25 so marts can multiply directly: subtotal * commission_rate.

with source as (

    {{ latest_load(source('sheets', 'restaurant_commission_contracts')) }}

),

renamed as (

    select
        -- keys
        trim(contract_id)                                        as contract_id,
        lower(trim(restaurant_id))                               as restaurant_id,

        -- attributes
        trim(restaurant_name)                                    as restaurant_name,
        (try_to_number(commission_pct, 5, 2) / 100)::number(6, 4) as commission_rate,
        try_to_number(onboarding_fee, 12, 2)                     as onboarding_fee,  -- one-time, EUR

        -- validity window (inclusive)
        try_to_date(trim(effective_from), 'YYYY-MM-DD')          as effective_from,
        try_to_date(trim(effective_to), 'YYYY-MM-DD')            as effective_to,

        -- load metadata
        {{ to_utc('_ingested_at') }}                             as _ingested_at,
        _source_file

    from source

)

select
    *,
    effective_to = '2099-12-31'::date  as is_current
from renamed
