{#-
  One row per current member per committee or subcommittee. An assignment
  whose member isn't current, or whose committee isn't listed, is left out
  (tests/committee_assignments_left_out.sql lists them).
-#}

with memberships as (
    select * from {{ ref('stg_legislators__committee_memberships') }}
),

committees as (
    select committee_id from {{ ref('stg_legislators__committees') }}
),

members as (
    select bioguide_id from {{ ref('members') }} where is_current
)

select
    memberships.committee_id,
    memberships.bioguide_id,
    memberships.side,
    memberships.rank,
    memberships.title
from memberships
inner join committees on committees.committee_id = memberships.committee_id
inner join members on members.bioguide_id = memberships.bioguide_id
