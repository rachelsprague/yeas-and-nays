{#-
  One row per committee per meeting. The API's system code is the
  congress-legislators committee ID in lower case with two more digits: 00 for
  a full committee (ssbk00 -> SSBK), the subcommittee's number otherwise
  (hsif14 -> HSIF14). committee_id is null for a code not of that shape. A
  committee listed twice on one meeting is one row, with the alphabetically first
  of its names.
-#}

select
    left(lower(chamber), 1) || '-' || event_id as meeting_id,
    case
        when regexp_full_match(upper(system_code), '[HSJ][A-Z]{3}00') then left(upper(system_code), 4)
        when regexp_full_match(upper(system_code), '[HSJ][A-Z]{3}[0-9]{2}') then upper(system_code)
    end as committee_id,
    lower(system_code) as system_code,
    min(name) as name
from {{ source('staged', 'committee_meeting_committees') }}
where system_code is not null
group by all
