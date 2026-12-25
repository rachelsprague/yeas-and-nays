{#-
  The names the House Clerk lists members by in its roll calls ("Guest", "Carter (GA)",
  "Scott, Austin"), with the first and last vote each name was used in. The Clerk uses the
  same names in its floor proceedings ("Mr. Carter (GA) moved ..."), so yan.export.movers
  matches a mover to a member by name on the vote's date. A name changes when another
  member of the same surname arrives ("Carter" becomes "Carter (GA)"), so a member can
  have more than one, each over its own dates. Accents are dropped (the floor files write
  "Velazquez", the roll calls "Velázquez"). state is as recorded in the roll call.
-#}

select
    votes.congress,
    strip_accents(positions.name_as_recorded) as clerk_name,
    positions.bioguide_id,
    positions.state_as_recorded as state,
    min(votes.vote_date) as first_vote_date,
    max(votes.vote_date) as last_vote_date
from {{ ref('stg_house__positions') }} as positions
inner join {{ ref('stg_house__votes') }} as votes using (vote_id)
where positions.name_as_recorded is not null and positions.bioguide_id is not null
group by all
