{#-
  One row per video link per meeting, in the API's order (ordinal). A link
  listed without a URL is left out.
-#}

select
    left(lower(chamber), 1) || '-' || event_id as meeting_id,
    ordinal,
    url
from {{ source('staged', 'committee_meeting_videos') }}
where nullif(url, '') is not null
