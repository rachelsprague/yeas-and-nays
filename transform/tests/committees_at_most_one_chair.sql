{{ config(severity='warn') }}
-- A committee or subcommittee has at most one chair. Left out: SCNC, the Senate
-- Caucus on International Narcotics Control, whose two co-chairs are both
-- listed as Chairman. A committee with no members yet has none.
select committee_id, count(*) as chairs
from {{ ref('committee_members') }}
where title in ('Chair', 'Chairman', 'Chairwoman')
    and committee_id != 'SCNC'
group by committee_id
having count(*) > 1
