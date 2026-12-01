{#-
  One row per member per committee or subcommittee, as congress-legislators
  lists them. `side` is majority or minority; `rank` is the order on that side.
-#}

select
    committee_id,
    bioguide_id,
    side,
    rank,
    trim(title) as title
from {{ source('staged', 'committee_memberships') }}
