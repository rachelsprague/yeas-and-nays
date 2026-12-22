{#-
  One row per House and Senate committee meeting, with whether it's closed to
  the public and how that's known (closed_basis):

  - type: the Senate records it in the meeting type ("Closed Hearing",
    "Closed Business Meeting"; open ones are "Open Hearing", ...).
  - title: the House records no type of that kind ("Hearing", "Meeting",
    "Markup"), so a House meeting counts as closed when its official title says
    so: "closed hearing", "closed briefing", "closed meeting", "closed markup",
    "closed session" (with "member" or "business" before the noun allowed),
    "(closed)" or "closed to the public". A bare "closed" isn't enough: a
    hearing can be about something closed ("Why Are Rural Hospitals
    Closed?"). A closed House meeting whose title doesn't say so is missed.

  building is as recorded, except that a closing parenthesis is added when the
  API cuts one off: it lists the Senate side of the Capitol Visitor Center as
  "Capitol Visitor Center (Senate side", where the Senate's own schedule has
  room SVC-217.

  is_hearing marks an open hearing: a House meeting of type "Hearing", a House
  meeting of type "Meeting" that lists witnesses, or a Senate "Open Hearing",
  and not closed. Markups and business meetings aren't hearings.

  is_open_meeting marks an open markup or business meeting: a House meeting of
  type "Markup", a House "Meeting" with no witnesses listed, or a Senate "Open
  Business Meeting", and not closed. A meeting is never both a hearing and an
  open meeting. The House type "Meeting" is broader than business meetings:
  Congress.gov also lists some House hearings under it, and those list
  witnesses; business meetings and Rules Committee meetings on bills list none.
  A hearing of type "Meeting" with no witnesses listed (not yet posted, or
  dropped when it was canceled) counts as an open meeting.

  The committees meeting are in committee_meeting_committees, the witnesses
  (House only) in committee_meeting_witnesses, the video link once posted in
  committee_meeting_videos. url is the meeting's page on Congress.gov. Meetings listed under neither chamber are
  left out (Congress.gov has no page address for them).
-#}

with meetings as (
    select * from {{ ref('stg_congress_gov__committee_meetings') }}
    where chamber in ('house', 'senate')
),

with_witnesses as (
    select distinct meeting_id
    from {{ ref('stg_congress_gov__committee_meeting_witnesses') }}
)

select
    meeting_id,
    event_id,
    congress,
    chamber,
    meeting_time_et,
    cast(meeting_time_et as date) as meeting_date,
    meeting_type,
    lower(meeting_status) as meeting_status,
    title,
    case
        when length(building) - length(replace(building, '(', ''))
            > length(building) - length(replace(building, ')', ''))
            then building || ')'
        else building
    end as building,
    room,
    closed_basis is not null as is_closed,
    closed_basis,
    closed_basis is null and coalesce(
        (chamber = 'house' and regexp_full_match(trim(meeting_type), 'hearing', 'i'))
        or (chamber = 'house' and has_witnesses and regexp_full_match(trim(meeting_type), 'meeting', 'i'))
        or (chamber = 'senate' and regexp_full_match(trim(meeting_type), 'open\s+hearing', 'i')),
        false
    ) as is_hearing,
    closed_basis is null and coalesce(
        (chamber = 'house' and regexp_full_match(trim(meeting_type), 'markup', 'i'))
        or (chamber = 'house' and not has_witnesses and regexp_full_match(trim(meeting_type), 'meeting', 'i'))
        or (chamber = 'senate' and regexp_full_match(trim(meeting_type), 'open\s+business\s+meeting', 'i')),
        false
    ) as is_open_meeting,
    'https://www.congress.gov/event/' || {{ ordinal('congress') }} || '-congress/'
        || chamber || '-event/' || event_id as url,
    updated_at
from (
    select
        meetings.*,
        with_witnesses.meeting_id is not null as has_witnesses,
        case
            when chamber = 'senate' and regexp_matches(meeting_type, '^\s*closed\b', 'i') then 'type'
            when chamber = 'house' and regexp_matches(
                title,
                '\bclosed\s+(member\s+|business\s+)?(hearing|briefing|meeting|markup|session)s?\b'
                || '|\(closed\)|\bclosed\s+to\s+the\s+public\b',
                'i'
            ) then 'title'
        end as closed_basis
    from meetings
    left join with_witnesses using (meeting_id)
)
