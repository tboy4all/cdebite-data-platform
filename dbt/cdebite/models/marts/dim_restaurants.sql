-- dim_restaurants: one row per restaurant, with its CURRENT contract.
-- Grain: restaurant_id.
--
-- Point-in-time commission per order lives in fct_orders (SCD2 join).
-- Here we only show the contract valid TODAY, plus the one-time onboarding
-- fees, which belong to the restaurant and not to any order.

with restaurants as (

    select * from {{ ref('stg_postgres__restaurants') }}

),

contracts as (

    select * from {{ ref('stg_sheets__restaurant_contracts') }}

),

current_contract as (

    select restaurant_id, contract_id, commission_rate, effective_from
    from contracts
    where is_current
    -- safety net: if two contracts are both "current", keep the newest
    qualify row_number() over (partition by restaurant_id order by effective_from desc) = 1

),

contract_stats as (

    select
        restaurant_id,
        count(*)                       as contract_count,
        sum(onboarding_fee)            as total_onboarding_fees   -- one-time revenue, EUR
    from contracts
    group by restaurant_id

)

select
    r.restaurant_id,
    r.restaurant_name,
    r.cuisine_type,
    r.city,
    r.latitude,
    r.longitude,
    r.avg_prep_time_mins,
    r.is_active,
    r.created_at,

    cc.contract_id                                   as current_contract_id,
    cc.commission_rate                               as current_commission_rate,
    cc.effective_from                                as current_contract_since,
    coalesce(cs.contract_count, 0)                   as contract_count,
    coalesce(cs.total_onboarding_fees, 0)::number(12, 2) as total_onboarding_fees

from restaurants r
left join current_contract cc on r.restaurant_id = cc.restaurant_id
left join contract_stats   cs on r.restaurant_id = cs.restaurant_id
