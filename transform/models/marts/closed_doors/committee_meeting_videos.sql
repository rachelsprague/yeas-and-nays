{#-
  One row per meeting in committee_meetings that the API lists a video for,
  with the link to show (video_url). The API usually lists two links once a
  video is posted: the meeting's page on Congress.gov (which committee_meetings
  already links as url) and the video itself, on the committee's YouTube
  channel (House) or senate.gov's player (Senate). video_url is the first link
  not on Congress.gov, or, when every link is on Congress.gov, the first of
  those. Only https links count, so a bad scheme never reaches a page.
-#}

with videos as (
    select
        v.meeting_id,
        v.url,
        row_number() over (
            partition by v.meeting_id
            order by regexp_matches(v.url, '^https://(www\.)?congress\.gov/', 'i'), v.ordinal
        ) as pick
    from {{ ref('stg_congress_gov__committee_meeting_videos') }} as v
    inner join {{ ref('committee_meetings') }} as meetings on meetings.meeting_id = v.meeting_id
    where starts_with(v.url, 'https://')
)

select meeting_id, url as video_url
from videos
where pick = 1
