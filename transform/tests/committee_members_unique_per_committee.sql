{{ config(severity='warn') }}
-- A member is listed on a given committee or subcommittee at most once.
select committee_id, bioguide_id, count(*) as n
from {{ ref('committee_members') }}
group by committee_id, bioguide_id
having count(*) > 1
