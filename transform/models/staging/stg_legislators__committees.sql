{#-
  Committees and subcommittees as congress-legislators lists them. A
  subcommittee's ID is its committee's ID and its own two digits.
-#}

select
    committee_id,
    parent_committee_id,
    committee_type as chamber,
    trim(name) as name,
    url,
    minority_url,
    trim(jurisdiction) as jurisdiction,
    jurisdiction_source
from {{ source('staged', 'committees') }}
