{#-
  One row per case on a saved Supreme Court argument calendar: the calendar's
  month (from its name, December2026) and the case's docket number.
-#}

select
    calendar,
    cast(try_strptime(calendar, '%B%Y') as date) as calendar_month,
    docket,
    source_file
from {{ source('staged', 'supreme_court_calendar_cases') }}
