{#-
  One row per Senate roll call on an amendment (or on a motion about one, such as to waive
  a point of order against it or to table it) whose sponsor Congress.gov names, for the
  vote's page (yan.export.movers). A sponsor is kept only if they are on that roll call (the
  Senate lists every senator, including those not voting), so a sponsor ID that doesn't
  stand for a senator at the time names no one rather than the wrong member.
-#}

select
    votes.vote_id,
    votes.amendment_number,
    amendments.sponsor_bioguide_id as bioguide_id
from {{ ref('stg_senate__votes') }} as votes
inner join {{ ref('stg_congress_gov__senate_amendments') }} as amendments
    on amendments.congress = votes.congress
    and amendments.amendment_number = votes.amendment_number
inner join {{ ref('positions') }} as positions
    on positions.vote_id = votes.vote_id
    and positions.bioguide_id = amendments.sponsor_bioguide_id
