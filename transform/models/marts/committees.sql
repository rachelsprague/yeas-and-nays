{#-
  One row per committee and subcommittee in congress-legislators' current
  list, with how many current members it has.
-#}

with committees as (
    select * from {{ ref('stg_legislators__committees') }}
),

counts as (
    select committee_id, count(*) as member_count
    from {{ ref('committee_members') }}
    group by committee_id
)

select
    committees.committee_id,
    committees.parent_committee_id,
    committees.chamber,
    committees.name,
    committees.url,
    committees.minority_url,
    committees.jurisdiction,
    committees.jurisdiction_source,
    coalesce(counts.member_count, 0) as member_count
from committees
left join counts on counts.committee_id = committees.committee_id
