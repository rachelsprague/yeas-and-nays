{#-
  One row per bill or resolution a member cosponsored in a Congress on the site, with
  its latest action as Congress.gov records it, and the most recent roll call
  vote on it, if there has been one, and who introduced it (sponsor_bioguide_id: from the
  sponsored lists fetched so far, else from bills; null until the sponsor's own list or the
  bill's file has been fetched, or when the sponsor isn't a member on the site).
-#}

with cosponsored as (
    select * from {{ ref('stg_congress_gov__cosponsored_bills') }}
),

latest_vote as (
    select * from {{ ref('int_latest_vote_per_bill') }}
),

-- One sponsor per measure, so the join below can't add or drop a row.
sponsors as (
    select congress, bill_type, bill_number, min(sponsor_bioguide_id) as sponsor_bioguide_id
    from (
        select congress, bill_type, bill_number, bioguide_id as sponsor_bioguide_id
        from {{ ref('stg_congress_gov__sponsored_bills') }}
        union all
        select congress, bill_type, bill_number, sponsor_bioguide_id
        from {{ ref('stg_congress_gov__bills') }}
        where sponsor_bioguide_id is not null
    )
    group by congress, bill_type, bill_number
)

select
    cosponsored.bioguide_id,
    cosponsored.congress || '-' || cosponsored.bill_type || '-' || cosponsored.bill_number as bill_id,
    cosponsored.congress,
    cosponsored.bill_type,
    cosponsored.bill_number,
    cosponsored.title,
    cosponsored.introduced_date,
    cosponsored.latest_action_date,
    cosponsored.latest_action_text,
    cosponsored.policy_area,
    sponsors.sponsor_bioguide_id,
    {{ congress_gov_url('cosponsored.congress', 'cosponsored.bill_type', 'cosponsored.bill_number') }} as congress_gov_url,
    latest_vote.vote_id as latest_vote_id,
    latest_vote.vote_date as latest_vote_date
from cosponsored
left join latest_vote
    on latest_vote.congress = cosponsored.congress
    and latest_vote.bill_type = cosponsored.bill_type
    and latest_vote.bill_number = cosponsored.bill_number
left join sponsors
    on sponsors.congress = cosponsored.congress
    and sponsors.bill_type = cosponsored.bill_type
    and sponsors.bill_number = cosponsored.bill_number
