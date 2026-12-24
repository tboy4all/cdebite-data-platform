-- Singular test: a SQL file in tests/ that FAILS if it returns any rows.
-- Checks that the source's money columns agree with each other:
--   1. total = subtotal + delivery_fee - discount
--   2. subtotal = sum of the order lines
-- A 1-cent tolerance absorbs rounding. Severity warn: this is a source-data
-- quality signal (worth reporting), not a reason to stop the pipeline.
{{ config(severity = 'warn') }}

select
    order_id,
    subtotal_amount,
    delivery_fee,
    discount_amount,
    total_amount,
    items_subtotal
from {{ ref('fct_orders') }}
where abs(total_amount - (subtotal_amount + delivery_fee - discount_amount)) > 0.01
   or abs(subtotal_amount - items_subtotal) > 0.01
