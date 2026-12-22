-- Grain of member_policy_area_stats: one row per member per Congress per area.
select bioguide_id, congress, area, count(*) as n
from {{ ref('member_policy_area_stats') }}
group by bioguide_id, congress, area
having count(*) > 1
