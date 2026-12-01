{#-
  One row per committee meeting from the Congress.gov API. The API gives the
  start time in UTC ("2026-12-01T19:15:00Z"); it's kept as the Eastern
  wall-clock time, like the vote and floor times elsewhere. try_ functions: a
  malformed value becomes null instead of failing the build. Each chamber
  numbers its own events, so meeting_id adds the chamber's letter (s-338910).
-#}

select
    left(lower(chamber), 1) || '-' || event_id as meeting_id,
    try_cast(congress as integer) as congress,
    lower(chamber) as chamber,
    event_id,
    timezone('America/New_York', try_cast(meeting_date as timestamptz)) as meeting_time_et,
    meeting_type,
    meeting_status,
    title,
    building,
    room,
    try_cast(update_date as timestamptz) as updated_at,
    source_file
from {{ source('staged', 'committee_meetings') }}
