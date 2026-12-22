{#- One row per roll call vote, House and Senate. -#}

with votes as (
    select * from {{ ref('int_votes_unioned') }}
),

bills as (
    select * from {{ ref('bills') }}
),

position_summary as (
    select
        vote_id,
        count(*) as member_count,
        count(*) filter (where voted_against_party_majority) as against_party_majority_count
    from {{ ref('positions') }}
    group by vote_id
),

{#- Each caucus's Yeas and Nays, independents with the caucus they belong
    to (the counts int_caucus_majority takes majorities from), for the party
    majorities page. #}
caucus_split as (
    select
        vote_id,
        count(*) filter (where caucus_party = 'D' and position = 'yes') as d_caucus_yeas,
        count(*) filter (where caucus_party = 'D' and position = 'no') as d_caucus_nays,
        count(*) filter (where caucus_party = 'R' and position = 'yes') as r_caucus_yeas,
        count(*) filter (where caucus_party = 'R' and position = 'no') as r_caucus_nays
    from {{ ref('int_positions_resolved') }}
    group by vote_id
),

{#- In an Election of the Speaker the Clerk records the result as the top
    candidate's name, in the same form it lists that member among the voters
    ("Johnson (LA)"). Match it to that voter; no match, or more than one,
    leaves it null. The Clerk gives candidates by name only, so a non-member
    candidate recorded under a member's bare surname would match that
    member; nothing in the data tells them apart, and no such case is known. #}
result_candidate as (
    select votes.vote_id, any_value(positions.bioguide_id) as result_bioguide_id
    from votes
    inner join {{ ref('int_positions_resolved') }} as positions
        on positions.vote_id = votes.vote_id
        and positions.name_as_recorded = votes.result
    where votes.question = 'Election of the Speaker'
    group by votes.vote_id
    having count(*) = 1
),

votes_counted as (
    select
        votes.*,
        coalesce(position_summary.member_count, 0) as member_count,
        coalesce(position_summary.against_party_majority_count, 0) as against_party_majority_count,
        {#- The Senate records the share each vote needs. The House Clerk marks
            two-thirds votes in the vote type ("2/3 YEA-AND-NAY", expulsions
            included); the question is a fallback: suspending the rules,
            overriding a veto and proposing a constitutional amendment take
            two-thirds of those voting; everything else a majority. Null when
            nothing was tallied as yea or nay (quorum calls, Speaker elections). #}
        case
            when coalesce(votes.yea_count, 0) + coalesce(votes.nay_count, 0) = 0 then null
            when votes.chamber = 'senate' then votes.majority_requirement
            when votes.vote_type like '2/3%'
                or votes.question like 'On Motion to Suspend the Rules%'
                or votes.question like 'Passage, Objections of the President%'
                or (votes.question = 'On Passage'
                    and votes.measure_title ilike 'Proposing an amendment to the Constitution%')
                then '2/3'
            else '1/2'
        end as required_share,
        {#- Whether the question carried, from the official result ("Bill
            Passed", "Decision of Chair Not Sustained"); any "Not" reads as
            not carried. Null for a result that isn't a yes or no (a Speaker
            election's winner). #}
        case
            when regexp_matches(votes.result, '(Rejected|Failed|Defeated)$|\bNot\b') then false
            when regexp_matches(votes.result, '(Agreed to|Passed|Confirmed|Sustained|Well Taken)$') then true
        end as carried
    from votes
    left join position_summary on position_summary.vote_id = votes.vote_id
),

votes_needed as (
    select
        votes.*,
        {#- The fewest Yeas that carry the question. A majority or two-thirds is
            of those voting yea or nay; three-fifths (Senate cloture and waivers)
            is of senators duly chosen and sworn, counted here as the senators on
            the roll call (null with no roll). A Vice President's tie-breaking
            vote isn't counted. #}
        case votes.required_share
            when '1/2' then (votes.yea_count + votes.nay_count) // 2 + 1
            when '2/3' then cast(ceil(2 * (votes.yea_count + votes.nay_count) / 3) as integer)
            when '3/5' then cast(ceil(3 * nullif(votes.member_count, 0) / 5) as integer)
        end as share_yeas
    from votes_counted as votes
),

votes_checked as (
    select
        votes.* exclude (share_yeas),
        {#- Null when it disagrees with the official result, so the site never
            shows a vote as carried short of the Yeas it needed, or failed with
            them: the Senate recorded a 3/5 waiver as agreed to 51-48
            (s119-1-0334). A tie the Vice President broke is the expected
            exception (50-50 carried without the 51st Yea). #}
        case
            when votes.carried is not null
                and votes.tie_breaker_by is null
                and (votes.yea_count >= votes.share_yeas) != votes.carried
                then null
            else votes.share_yeas
        end as yeas_needed
    from votes_needed as votes
)

select
    votes.*,
    {#- The fewest members who, by voting the other way (Yea for Nay or Nay
        for Yea), would have changed the result. Switching keeps the total
        voting the same, so yeas_needed stays put: a question that carried
        needed its Yeas brought below yeas_needed, one that failed needed them
        raised to it. A tie the Vice President broke turns on one senator.
        Null when yeas_needed is, or the result isn't a yes or no, or no
        number of switches could change it: a 3/5 vote that failed with more
        Yeas short than there were Nays (55-4 with 41 senators absent). #}
    case
        when votes.yeas_needed is null or votes.carried is null then null
        when votes.tie_breaker_by is not null then 1
        when votes.carried then votes.yea_count - votes.yeas_needed + 1
        when votes.yeas_needed - votes.yea_count > votes.nay_count then null
        else votes.yeas_needed - votes.yea_count
    end as members_to_change_result,
    {#- At least one Yea and no Nays, on a question with a yes-or-no result
        (not a quorum call or Speaker election). Members voting Present or
        not voting don't change it. #}
    coalesce(
        votes.carried is not null and votes.yea_count > 0 and votes.nay_count = 0,
        false
    ) as no_votes_against,
    {{ congress_gov_url('votes.congress', 'votes.bill_type', 'votes.bill_number') }} as congress_gov_url,
    bills.sponsor_bioguide_id,
    bills.sponsor_party,
    bills.sponsor_chamber,
    bills.sponsor_state,
    bills.sponsor_district,
    bills.cosponsor_count,
    bills.policy_area,
    bills.introduced_date,
    bills.latest_action_date,
    bills.latest_action_text,
    result_candidate.result_bioguide_id,
    coalesce(caucus_split.d_caucus_yeas, 0) as d_caucus_yeas,
    coalesce(caucus_split.d_caucus_nays, 0) as d_caucus_nays,
    coalesce(caucus_split.r_caucus_yeas, 0) as r_caucus_yeas,
    coalesce(caucus_split.r_caucus_nays, 0) as r_caucus_nays
from votes_checked as votes
left join bills
    on bills.congress = votes.congress
    and bills.bill_type = votes.bill_type
    and bills.bill_number = votes.bill_number
left join result_candidate on result_candidate.vote_id = votes.vote_id
left join caucus_split on caucus_split.vote_id = votes.vote_id
