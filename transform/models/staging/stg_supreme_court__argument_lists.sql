{#-
  One row per case on a term's list of argument transcripts (list = transcript)
  or audio (list = audio): the case name as listed, the date argued (11/30/26)
  and the link. A date that doesn't parse is null.
-#}

select
    list,
    try_cast(term as integer) as term,
    docket,
    case_name,
    cast(try_strptime(date_argued, '%m/%d/%y') as date) as argued_date,
    url,
    source_file
from {{ source('staged', 'supreme_court_argument_lists') }}
