-- One row per committee per meeting: a committee listed twice (or a committee ID
-- repeated in `committees`) would list it twice on the site. Warns, as committee
-- meetings are secondary to votes.
{{ config(severity='warn') }}

select meeting_id, system_code, count(*) as row_count
from {{ ref('committee_meeting_committees') }}
group by meeting_id, system_code
having count(*) > 1
