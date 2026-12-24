-- int_refunds__per_order
-- Grain: ONE row per order_id.
-- Only APPROVED refunds are a cost today. Pending ones are kept separately:
-- they are a risk, not yet money out.

select
    order_id,
    count(*)                                              as refund_ticket_count,
    sum(iff(status = 'approved', refund_amount, 0))       as refund_approved_amount,
    sum(iff(status = 'pending',  refund_amount, 0))       as refund_pending_amount
from {{ ref('stg_sheets__support_refunds') }}
group by order_id
