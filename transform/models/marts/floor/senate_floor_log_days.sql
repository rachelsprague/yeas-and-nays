{#-
  Each day the Senate's floor activity log on hand covers (ingest keeps its last
  few session days). Export replaces what it logged for these days with what
  senate_floor_actions says now, and keeps older days' entries as logged.
-#}

select distinct activity_date
from {{ ref('stg_floor__senate_actions') }}
where activity_date is not null
