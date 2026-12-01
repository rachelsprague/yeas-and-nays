{{ config(severity='warn') }}
-- Assignments committee_members leaves out: the member isn't a current member
-- (or isn't on the site at all), or the committee isn't in the committee list.
select memberships.committee_id, memberships.bioguide_id
from {{ ref('stg_legislators__committee_memberships') }} as memberships
left join {{ ref('committee_members') }} as kept
    on kept.committee_id = memberships.committee_id and kept.bioguide_id = memberships.bioguide_id
where kept.bioguide_id is null
