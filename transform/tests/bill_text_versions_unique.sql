-- Grain of bill_text_versions: one row per bill per version_order.
select bill_id, version_order, count(*) as n
from {{ ref('bill_text_versions') }}
group by bill_id, version_order
having count(*) > 1
