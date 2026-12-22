{#-
  One row per member per Congress whose sponsored list has been fetched (sponsored_lists):
  how many bills they introduced, how far those bills got, and how many of their
  cosponsors belong to another party. The counts behind the site's report cards.

  - Bills: bills and joint resolutions (H.R., S., H.J.Res., S.J.Res.), the measures
    that can become law. Concurrent and simple resolutions are left out.
  - Steps: the bill funnel's (bill_stages), each counting a bill that reached that step
    or a later one. A bill not yet in the BILLSTATUS bulk data counts as introduced only.
  - Cosponsors: every cosponsor of those bills who hasn't withdrawn, once per bill (a
    member who cosponsors three of them counts three times). Party is the caucus each
    held on the date: the sponsor on the introduced date, a cosponsor on the date they
    signed on, with independents grouped with the party they caucus with (STYLE.md).
    A cosponsor is from another party when the two caucuses differ.
  - cross_party_cosponsors_pct: those cosponsors as a share of the cosponsors whose
    caucus is known for both sides. Null when there are none.
-#}

with lists as (
    select * from {{ ref('sponsored_lists') }}
),

sponsored as (
    select bioguide_id, congress, bill_id, introduced_date
    from {{ ref('sponsored_bills') }}
    where bill_type in ('hr', 's', 'hjres', 'sjres')
),

stages as (
    select * from {{ ref('bill_stages') }}
),

periods as (
    select bioguide_id, caucus_party, period_start, period_end
    from {{ ref('int_member_periods') }}
),

cosponsors as (
    select
        congress || '-' || bill_type || '-' || bill_number as bill_id,
        bioguide_id,
        cosponsored_date
    from {{ ref('stg_billstatus__cosponsors') }}
),

-- The sponsor's caucus on the introduced date. Periods meet on a shared day (a term
-- ends on the day the next begins), so the later period wins.
sponsor_caucus as (
    select sponsored.bill_id, periods.caucus_party
    from sponsored
    inner join periods
        on periods.bioguide_id = sponsored.bioguide_id
        and sponsored.introduced_date between periods.period_start and periods.period_end
    qualify row_number() over (partition by sponsored.bill_id order by periods.period_start desc) = 1
),

-- Each cosponsor of a counted bill once, with their caucus on the date they signed on.
cosponsor_caucus as (
    select cosponsors.bill_id, cosponsors.bioguide_id, periods.caucus_party
    from cosponsors
    inner join sponsored on sponsored.bill_id = cosponsors.bill_id
    left join periods
        on periods.bioguide_id = cosponsors.bioguide_id
        and cosponsors.cosponsored_date between periods.period_start and periods.period_end
    qualify row_number() over (
        partition by cosponsors.bill_id, cosponsors.bioguide_id
        order by periods.period_start desc nulls last
    ) = 1
),

cosponsors_by_bill as (
    select
        cosponsor_caucus.bill_id,
        count(*) as cosponsors,
        count(*) filter (
            where cosponsor_caucus.caucus_party is not null and sponsor_caucus.caucus_party is not null
        ) as cosponsors_with_caucus,
        count(*) filter (where cosponsor_caucus.caucus_party <> sponsor_caucus.caucus_party) as cross_party_cosponsors
    from cosponsor_caucus
    left join sponsor_caucus on sponsor_caucus.bill_id = cosponsor_caucus.bill_id
    group by cosponsor_caucus.bill_id
),

by_member as (
    select
        sponsored.bioguide_id,
        sponsored.congress,
        count(*) as bills_sponsored,
        count(stages.past_committee_date) as bills_past_committee,
        count(stages.passed_one_chamber_date) as bills_passed_one_chamber,
        count(stages.passed_both_chambers_date) as bills_passed_both_chambers,
        count(stages.became_law_date) as bills_became_law,
        coalesce(sum(cosponsors_by_bill.cosponsors), 0) as cosponsors,
        coalesce(sum(cosponsors_by_bill.cosponsors_with_caucus), 0) as cosponsors_with_caucus,
        coalesce(sum(cosponsors_by_bill.cross_party_cosponsors), 0) as cross_party_cosponsors
    from sponsored
    left join stages on stages.bill_id = sponsored.bill_id
    left join cosponsors_by_bill on cosponsors_by_bill.bill_id = sponsored.bill_id
    group by sponsored.bioguide_id, sponsored.congress
)

select
    lists.bioguide_id,
    lists.congress,
    -- A fetched list with no bills is a real zero.
    coalesce(by_member.bills_sponsored, 0) as bills_sponsored,
    coalesce(by_member.bills_past_committee, 0) as bills_past_committee,
    coalesce(by_member.bills_passed_one_chamber, 0) as bills_passed_one_chamber,
    coalesce(by_member.bills_passed_both_chambers, 0) as bills_passed_both_chambers,
    coalesce(by_member.bills_became_law, 0) as bills_became_law,
    coalesce(by_member.cosponsors, 0) as cosponsors,
    coalesce(by_member.cross_party_cosponsors, 0) as cross_party_cosponsors,
    round(100.0 * by_member.cross_party_cosponsors / nullif(by_member.cosponsors_with_caucus, 0), 1)
        as cross_party_cosponsors_pct
from lists
left join by_member
    on by_member.bioguide_id = lists.bioguide_id
    and by_member.congress = lists.congress
