{#-
  One row per committee per meeting in committee_meetings. name is
  congress-legislators' name when the committee is there (so it matches the
  committee pages, and committee_id links to one), else the API's.
-#}

select
    mc.meeting_id,
    committees.committee_id,
    mc.system_code,
    coalesce(committees.name, mc.name) as name
from {{ ref('stg_congress_gov__committee_meeting_committees') }} as mc
inner join {{ ref('committee_meetings') }} as meetings on meetings.meeting_id = mc.meeting_id
left join {{ ref('committees') }} as committees on committees.committee_id = mc.committee_id
