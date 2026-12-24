-- stg_sheets__courier_shifts
-- Grain: ONE row per shift_id, from the latest full load of the sheet.
-- Every column arrives as TEXT, so this model is mostly type casting.
-- Shifts can cross midnight (start 19:00, end 03:00 the NEXT day); the
-- sheet already carries the next-day date in shift_end_ts.

with source as (

    {{ latest_load(source('sheets', 'courier_shifts_incentives')) }}

),

renamed as (

    select
        -- keys
        trim(shift_id)                                     as shift_id,
        lower(trim(courier_id))                            as courier_id,

        -- attributes
        trim(city)                                         as city,
        lower(trim(vehicle_type))                          as vehicle_type,
        try_to_number(base_hourly_rate, 12, 2)             as base_hourly_rate,      -- EUR / hour
        try_to_number(peak_bonus_per_order, 12, 2)         as peak_bonus_per_order,  -- EUR / order

        -- timestamps, UTC (text -> TIMESTAMP_NTZ, see macros/parse_sheet_ts.sql)
        {{ parse_sheet_ts('shift_start_ts') }}             as shift_start_at,
        {{ parse_sheet_ts('shift_end_ts') }}               as shift_end_at,

        -- load metadata
        {{ to_utc('_ingested_at') }}                       as _ingested_at,
        _source_file

    from source

)

select
    *,
    -- handy for courier cost: hours x base_hourly_rate
    datediff('minute', shift_start_at, shift_end_at) / 60.0  as shift_hours
from renamed
