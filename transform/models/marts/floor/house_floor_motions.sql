{#-
  Motions made and results of motions in the Clerk's floor proceedings on hand (this
  week's files), for the running log export keeps of them (yan.export.movers). A row
  whose ID, time, day or kind didn't parse is dropped: stg_floor__house_motions tests
  for those, and warn.
-#}

select
    action_id,
    congress,
    action_time_et,
    legislative_day,
    measure_number,
    line,
    motion,
    mover,
    vote_id
from {{ ref('stg_floor__house_motions') }}
where action_id is not null
    and action_time_et is not null
    and legislative_day is not null
    and line is not null
    and motion is not null
    and (line = 'result' or mover is not null)
