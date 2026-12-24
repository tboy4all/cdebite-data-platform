-- int_payments__per_order
-- Grain: ONE row per order_id.
-- One order can have several payment attempts (failed, then succeeded).
-- Only SUCCEEDED attempts are money received; failed ones are a signal of
-- checkout friction, so we count them separately.

select
    order_id,
    count(*)                                         as payment_attempts,
    count_if(payment_status = 'failed')              as failed_payment_attempts,
    sum(iff(payment_status = 'succeeded', amount, 0)) as paid_amount,
    boolor_agg(payment_status = 'succeeded')         as is_paid,
    -- method of the LAST attempt (highest attempt_number)
    max_by(payment_method, attempt_number)           as final_payment_method
from {{ ref('stg_postgres__payments') }}
group by order_id
