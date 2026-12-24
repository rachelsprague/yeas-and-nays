-- One CRS summary per bill version: the same version code and action date
-- twice means a summary staged twice. (summary_order is numbered per row, so
-- it can't show that.) Warns, as bill versions are secondary to votes.
{{ config(severity='warn') }}

select bill_id, version_code, action_date, count(*) as n
from {{ ref('bill_version_summaries') }}
group by bill_id, version_code, action_date
having count(*) > 1
