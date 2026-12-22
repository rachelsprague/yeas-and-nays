-- vote_trends_monthly: each part is no larger than the whole it is counted from,
-- opposed plus agreed is every roll call where both caucuses had a majority,
-- and the margin ranges add up to every roll call with a margin.
select *
from {{ ref('vote_trends_monthly') }}
where roll_calls < 1
    or both_majorities_votes > roll_calls
    or majorities_opposed_votes + majorities_agreed_votes <> both_majorities_votes
    or not_voting_positions > member_positions
    or margin_votes > roll_calls
    or margin_1_votes + margin_2_5_votes + margin_6_10_votes + margin_11_25_votes
        + margin_over_25_votes <> margin_votes
