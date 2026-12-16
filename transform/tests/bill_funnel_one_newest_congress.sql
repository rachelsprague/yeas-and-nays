{{ config(severity='warn') }}
-- Exactly one Congress is marked newest: the others are compared with it, and export takes
-- the as-of date from its rows. No rows at all (before the first download) is fine.
select count(distinct congress) filter (where is_newest_congress) as newest_congresses
from {{ ref('bill_funnel') }}
having count(*) > 0 and count(distinct congress) filter (where is_newest_congress) != 1
