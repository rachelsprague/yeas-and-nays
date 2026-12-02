{#-
  One row per witness per meeting, in the API's order (ordinal). A witness
  listed without a name is left out. The API lists witnesses for House
  meetings only.
-#}

select
    left(lower(chamber), 1) || '-' || event_id as meeting_id,
    ordinal,
    name,
    nullif(organization, '') as organization,
    nullif(position, '') as position
from {{ source('staged', 'committee_meeting_witnesses') }}
where nullif(name, '') is not null
