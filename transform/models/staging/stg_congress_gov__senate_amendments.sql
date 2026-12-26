{#-
  One row per Senate amendment with a roll call on it (or on a motion about it), with its
  sponsor. amendment_number is as the Senate's roll calls record it ("S.Amdt. 2963"), so a
  vote joins on it directly.
-#}
select
    cast(congress as integer) as congress,
    'S.Amdt. ' || amendment_number as amendment_number,
    sponsor_bioguide_id,
    sponsor_full_name,
    source_file
from {{ source('staged', 'senate_amendments') }}
