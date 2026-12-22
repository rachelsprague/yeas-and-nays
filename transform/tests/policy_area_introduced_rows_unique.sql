{{ config(severity='warn') }}
-- Grain of policy_area_introduced: one row per Congress and policy area.
select congress, area, count(*) as n
from {{ ref('policy_area_introduced') }}
group by congress, area
having count(*) > 1
