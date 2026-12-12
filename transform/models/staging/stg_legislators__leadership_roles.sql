{#-
  Leadership roles are secondary to votes: a malformed date reads as null (try_cast)
  rather than failing the run, and a role with no start date is never current. A row
  repeated in the source is kept once (distinct), so a member page can't list it twice.
-#}
select distinct
    bioguide_id,
    title,
    lower(chamber) as chamber,
    try_cast(start as date) as role_start,
    try_cast("end" as date) as role_end
from {{ source('staged', 'legislator_leadership_roles') }}
where title is not null
