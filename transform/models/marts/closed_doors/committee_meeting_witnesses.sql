{#-
  One row per witness per meeting in committee_meetings, in the API's order
  (ordinal), as listed: name, organization and position. The API lists
  witnesses for House meetings only.
-#}

select
    w.meeting_id,
    w.ordinal,
    w.name,
    w.organization,
    w.position
from {{ ref('stg_congress_gov__committee_meeting_witnesses') }} as w
inner join {{ ref('committee_meetings') }} as meetings on meetings.meeting_id = w.meeting_id
