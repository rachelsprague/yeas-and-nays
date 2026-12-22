{#-
  One row per member per Congress per policy area: how the member voted on
  roll calls about measures in that area. The area is the one the
  Congressional Research Service (CRS) assigns the measure voted on, as
  Congress.gov lists it, with three exceptions, so a row holds only its area's
  measures:

  - Rules for floor debate: House resolutions from the Rules Committee that
    set how the House takes up other measures (titles beginning "Providing
    for consideration of..." and the like). CRS files them under Congress, and
    one rule often covers several bills in different areas, so they get their
    own row rather than any one bill's area.
  - Nominations: votes on a nomination (the question names its PN number),
    including cloture and motions to proceed. CRS assigns no area.
  - Not yet assigned by CRS: a measure Congress.gov lists with no area yet.

  The Senate records an amendment vote under the amendment, with no bill
  ("On the Amendment S.Amdt. 6883 to H.R. 2347"); its area is the bill the
  question names. Votes with no measure or nomination (quorum calls,
  adjournments, Speaker elections, waivers naming only an amendment) are left
  out.

  Counts follow member_stats: with_party_majority_pct is yes/no votes matching
  the caucus majority over yes/no votes where the caucus had one.
-#}

with votes as (
    select * from {{ ref('votes') }}
),

bills as (
    select * from {{ ref('bills') }}
),

{#- The bill a Senate amendment vote is on, from its question: the last
    "to <bill>" ("S.Amdt. 3113 to S.Amdt. 3411 to H.R. 3944" is on H.R. 3944). #}
named_bills as (
    select
        vote_id,
        lower(replace(regexp_extract(
            question, '.* to (H\.R\.|S\.|H\.J\.Res\.|S\.J\.Res\.|H\.Con\.Res\.|S\.Con\.Res\.|H\.Res\.|S\.Res\.) ?(\d+)\b', 1
        ), '.', '')) as bill_type,
        regexp_extract(
            question, '.* to (H\.R\.|S\.|H\.J\.Res\.|S\.J\.Res\.|H\.Con\.Res\.|S\.Con\.Res\.|H\.Res\.|S\.Res\.) ?(\d+)\b', 2
        ) as bill_number
    from votes
    where chamber = 'senate' and bill_type is null
),

vote_areas as (
    select
        votes.vote_id,
        case
            when votes.chamber = 'house' and votes.bill_type = 'hres'
                and regexp_matches(
                    coalesce(votes.measure_title, ''),
                    '^(Providing for (the )?(further )?consideration|Providing for (the )?disposition|Relating to (the )?consideration|Providing for the concurrence)'
                )
                then 'Rules for floor debate'
            when votes.bill_type is null and regexp_matches(votes.question, '\bPN\d')
                then 'Nominations'
            when votes.bill_type is not null
                then coalesce(votes.policy_area, 'Not yet assigned by CRS')
            when named_bills.bill_number <> ''
                then coalesce(named.policy_area, 'Not yet assigned by CRS')
        end as area
    from votes
    left join named_bills on named_bills.vote_id = votes.vote_id
    left join bills as named
        on named.congress = votes.congress
        and named.bill_type = named_bills.bill_type
        and named.bill_number = named_bills.bill_number
),

counts as (
    select
        positions.bioguide_id,
        positions.congress,
        vote_areas.area,
        count(*) as roll_calls,
        count(*) filter (where positions.position = 'yes') as yes_votes,
        count(*) filter (where positions.position = 'no') as no_votes,
        count(*) filter (where positions.position = 'present') as present_votes,
        count(*) filter (where positions.position = 'not_voting') as missed_votes,
        count(*) filter (where positions.voted_against_party_majority is not null) as party_majority_votes,
        count(*) filter (where positions.voted_against_party_majority = false) as with_party_majority_votes
    from {{ ref('positions') }} as positions
    inner join vote_areas on vote_areas.vote_id = positions.vote_id
    where vote_areas.area is not null
    group by all
)

select
    *,
    case
        when area = 'Rules for floor debate' then 'rules'
        when area = 'Nominations' then 'nominations'
        when area = 'Not yet assigned by CRS' then 'unassigned'
        else 'policy_area'
    end as area_kind,
    round(100.0 * with_party_majority_votes / nullif(party_majority_votes, 0), 1) as with_party_majority_pct
from counts
