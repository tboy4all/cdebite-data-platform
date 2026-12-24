-- stg_sheets__marketing_campaigns
-- Grain: ONE row per campaign_promo_id, from the latest full load.
--
-- Quirks handled:
--   * promo_code is mixed case in the sheet ('save20') -> UPPER, so it joins
--     to orders.promo_code (also upper-cased in staging).
--   * discount_value means different things per discount_type:
--       percentage   -> 15 means 15 %   (we also expose 0.15 as discount_rate)
--       fixed_amount -> 5 means 5 EUR
--   * target_city = 'ALL' means every city (marts must handle that in joins).
--   * Campaign NAMES can disagree with the values ('LUNCH10' gives 15 %).
--     We trust the value columns, not the name.

with source as (

    {{ latest_load(source('sheets', 'marketing_campaigns_promos')) }}

),

renamed as (

    select
        -- keys
        trim(campaign_promo_id)                         as campaign_promo_id,
        upper(trim(promo_code))                         as promo_code,

        -- attributes
        trim(campaign_name)                             as campaign_name,
        lower(trim(discount_type))                      as discount_type,
        try_to_number(discount_value, 12, 2)            as discount_value,
        iff(lower(trim(discount_type)) = 'percentage',
            try_to_number(discount_value, 12, 2) / 100,
            null)::number(6, 4)                         as discount_rate,
        try_to_number(min_order_subtotal, 12, 2)        as min_order_subtotal,
        trim(target_city)                               as target_city,

        -- validity window (whole days, inclusive)
        try_to_date(trim(start_date), 'YYYY-MM-DD')     as start_date,
        try_to_date(trim(end_date), 'YYYY-MM-DD')       as end_date,

        -- load metadata
        {{ to_utc('_ingested_at') }}                    as _ingested_at,
        _source_file

    from source

)

select * from renamed
