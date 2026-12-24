-- One row per version of a bill: the same version name and date twice means a
-- version staged twice. (version_order is numbered per row, so it can't show
-- that.) Warns, as bill versions are secondary to votes.
{{ config(severity='warn') }}

select bill_id, version_type, version_date, count(*) as n
from {{ ref('bill_text_versions') }}
group by bill_id, version_type, version_date
having count(*) > 1
