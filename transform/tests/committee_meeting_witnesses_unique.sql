-- One row per witness place per meeting: a repeat would list a witness twice on
-- the site. Warns, as committee meetings are secondary to votes.
{{ config(severity='warn') }}

select meeting_id, ordinal, count(*) as row_count
from {{ ref('committee_meeting_witnesses') }}
group by meeting_id, ordinal
having count(*) > 1
