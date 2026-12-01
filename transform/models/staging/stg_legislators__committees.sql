{#-
  Committees and subcommittees as congress-legislators lists them. A
  subcommittee's ID is its committee's ID and its own two digits. Links are
  kept only when they're http or https (as in stg_legislators__terms), so a
  bad scheme such as `javascript:` never reaches a page as a link.
-#}

select
    committee_id,
    parent_committee_id,
    committee_type as chamber,
    trim(name) as name,
    case when regexp_full_match(url, 'https?://[^\s"<>]+') then url end as url,
    case when regexp_full_match(minority_url, 'https?://[^\s"<>]+') then minority_url end as minority_url,
    trim(jurisdiction) as jurisdiction,
    case when regexp_full_match(jurisdiction_source, 'https?://[^\s"<>]+') then jurisdiction_source
    end as jurisdiction_source
from {{ source('staged', 'committees') }}
