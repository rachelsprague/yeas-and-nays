-- Within one roll call, each name the Clerk lists stands for one member: the names are
-- how yan.export.movers finds who made a motion (house_clerk_names). Two members under
-- one name would leave that name unmatched on the vote's date, and no mover shown.
-- Warns, as movers are secondary to votes.
{{ config(severity='warn') }}

select vote_id, strip_accents(name_as_recorded) as clerk_name, count(distinct bioguide_id) as members
from {{ ref('stg_house__positions') }}
where name_as_recorded is not null
group by all
having count(distinct bioguide_id) > 1
