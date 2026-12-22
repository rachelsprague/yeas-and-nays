-- votes: a result always takes at least one member voting the other way to
-- change. Zero or less would mean yeas_needed and the result disagree, which
-- votes.sql nulls out.
select vote_id, yea_count, nay_count, yeas_needed, carried, members_to_change_result
from {{ ref('votes') }}
where members_to_change_result < 1
