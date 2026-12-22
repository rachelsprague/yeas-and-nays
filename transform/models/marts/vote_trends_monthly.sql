{#-
  One row per Congress, chamber and calendar month with at least one roll
  call: monthly counts for the /trends/ page. Every column is a count, so
  the page (or anyone using the export) can compute any share from them.

  Party majorities: counted only on roll calls where both caucuses (D and R,
  independents with the caucus they belong to, as in int_caucus_majority)
  had a majority position. They were on opposite sides when one caucus's
  majority voted yes and the other's no; on the same side when both voted
  the same way. A caucus split evenly, or a vote with no yes/no positions
  (quorum calls, Speaker elections), counts in neither.

  Not Voting: member positions recorded as Not Voting, out of all member
  positions recorded that month.

  Margins: roll calls by how many members would have had to vote the other
  way to change the result (votes.members_to_change_result), in five
  ranges: 1, 2 to 5, 6 to 10, 11 to 25, more than 25. A roll call without
  one (a quorum call, a Speaker election, Yeas needed unknown) counts in
  none, so the ranges add up to margin_votes, not roll_calls.
-#}

with votes as (
    select vote_id, congress, chamber, vote_date, members_to_change_result
    from {{ ref('votes') }}
),

majorities as (
    select
        vote_id,
        any_value(majority_position) filter (where caucus_party = 'D') as d_majority,
        any_value(majority_position) filter (where caucus_party = 'R') as r_majority
    from {{ ref('int_caucus_majority') }}
    group by vote_id
),

positions as (
    select
        vote_id,
        count(*) as member_positions,
        count(*) filter (where position = 'not_voting') as not_voting_positions
    from {{ ref('positions') }}
    group by vote_id
),

per_vote as (
    select
        votes.congress,
        votes.chamber,
        date_trunc('month', votes.vote_date)::date as month,
        majorities.d_majority is not null and majorities.r_majority is not null as both_majorities,
        majorities.d_majority <> majorities.r_majority as majorities_opposed,
        votes.members_to_change_result as margin,
        coalesce(positions.member_positions, 0) as member_positions,
        coalesce(positions.not_voting_positions, 0) as not_voting_positions
    from votes
    left join majorities on majorities.vote_id = votes.vote_id
    left join positions on positions.vote_id = votes.vote_id
)

select
    congress,
    chamber,
    month,
    count(*) as roll_calls,
    count(*) filter (where both_majorities) as both_majorities_votes,
    count(*) filter (where both_majorities and majorities_opposed) as majorities_opposed_votes,
    count(*) filter (where both_majorities and not majorities_opposed) as majorities_agreed_votes,
    sum(member_positions)::bigint as member_positions,
    sum(not_voting_positions)::bigint as not_voting_positions,
    count(margin) as margin_votes,
    count(*) filter (where margin = 1) as margin_1_votes,
    count(*) filter (where margin between 2 and 5) as margin_2_5_votes,
    count(*) filter (where margin between 6 and 10) as margin_6_10_votes,
    count(*) filter (where margin between 11 and 25) as margin_11_25_votes,
    count(*) filter (where margin > 25) as margin_over_25_votes
from per_vote
group by congress, chamber, month
