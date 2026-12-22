{#-
  One row per Congress on the site and policy area: how many bills and resolutions
  were introduced in that area, and how many of them had at least one roll call on
  this site, in either chamber. For /policy-areas/, beside the measures that came to
  a vote.

  - Introduced: every measure bill_stages counts as introduced (the bill funnel's
    first step, so the totals match /bills/), of every type, simple resolutions
    included. The area is the one the Congressional Research Service (CRS) assigned,
    from GovInfo's BILLSTATUS data; a measure with none yet counts under "Not yet
    assigned".
  - With a roll call: a measure that a roll call in the votes mart is recorded on
    (its bill type and number). A Senate amendment vote recorded under the amendment
    alone isn't, as on the policy area pages.

  A Congress's rows appear once all its BILLSTATUS files were saved with policy areas.
  Until then (files saved before areas were kept, refetched one type at a time), it has
  no rows, rather than the measures in those files under "Not yet assigned".
-#}

with introduced as (
    select
        stages.congress, stages.bill_type, stages.bill_number, stages.introduced_date,
        bills.policy_area, bills.has_policy_areas
    from {{ ref('bill_stages') }} as stages
    inner join {{ ref('stg_billstatus__bills') }} as bills using (congress, bill_type, bill_number)
    where stages.congress in (select congress from {{ ref('congresses') }})
),

with_areas as (
    select congress
    from introduced
    group by congress
    having bool_and(has_policy_areas)
),

voted as (
    select distinct congress, bill_type, bill_number
    from {{ ref('votes') }}
    where bill_type is not null
),

measures as (
    select
        introduced.congress,
        coalesce(introduced.policy_area, 'Not yet assigned') as area,
        introduced.policy_area is null as is_unassigned,
        introduced.introduced_date,
        voted.bill_number is not null as has_roll_call
    from introduced
    inner join with_areas using (congress)
    left join voted using (congress, bill_type, bill_number)
),

counts as (
    select
        congress,
        area,
        is_unassigned,
        count(*) as introduced,
        count(*) filter (where has_roll_call) as with_roll_call
    from measures
    group by all
),

as_of as (
    select congress, max(introduced_date) as as_of_date
    from measures
    group by congress
)

select
    counts.congress,
    counts.area,
    case when counts.is_unassigned then 'unassigned' else 'policy_area' end as area_kind,
    counts.introduced,
    counts.with_roll_call,
    round(100.0 * counts.with_roll_call / counts.introduced, 1) as with_roll_call_pct,
    as_of.as_of_date
from counts
inner join as_of using (congress)
