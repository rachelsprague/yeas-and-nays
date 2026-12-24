-- Grain of bill_version_summaries: one row per bill per summary_order.
select bill_id, summary_order, count(*) as n
from {{ ref('bill_version_summaries') }}
group by bill_id, summary_order
having count(*) > 1
