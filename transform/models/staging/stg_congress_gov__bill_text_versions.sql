{#-
  The API dates a version with a UTC time at the start of the day in
  Washington ("2024-03-22T04:00:00Z"), or the end of it for a public law
  ("2024-03-24T03:59:59Z", March 23), so the date is taken in Eastern time.
  A date that doesn't parse reads as none (as an enrolled bill's often is).
-#}
select
    cast(congress as integer) as congress,
    bill_type,
    bill_number,
    cast(position as integer) as position,
    version_type,
    cast(timezone('America/New_York', try_cast(version_date as timestamptz)) as date) as version_date,
    text_url,
    pdf_url,
    source_file
from {{ source('staged', 'bill_text_versions') }}
