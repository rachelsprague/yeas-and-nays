{#-
  One row per saved Supreme Court docket. scheduled_date is the latest date the
  docket says the case was set for argument ("SET FOR ARGUMENT on Monday,
  December 7, 2026"), argued_date the date of its latest "Argued." entry
  ("Dec 07 2026"). A date that doesn't parse is null. argued_with lists the
  cases the docket says are heard with it ("Vide").
-#}

select
    docket,
    petitioner_title,
    respondent_title,
    lower_court,
    question_presented_url,
    cast(try_strptime(set_for_argument, '%B %-d, %Y') as date) as scheduled_date,
    cast(try_strptime(argued, '%b %d %Y') as date) as argued_date,
    -- Cases heard with this one, e.g. ['25-238']; empty for none.
    coalesce(string_split(argued_with, ','), []) as argued_with,
    source_file
from {{ source('staged', 'supreme_court_dockets') }}
