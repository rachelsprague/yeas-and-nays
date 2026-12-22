-- Grain of vote_trends_monthly: one row per Congress, chamber and month.
select congress, chamber, month, count(*) as n
from {{ ref('vote_trends_monthly') }}
group by congress, chamber, month
having count(*) > 1
