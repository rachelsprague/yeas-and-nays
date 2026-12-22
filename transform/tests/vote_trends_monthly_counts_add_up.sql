-- vote_trends_monthly: each part is no larger than the whole it is counted from,
-- and opposed plus agreed is every roll call where both caucuses had a majority.
select *
from {{ ref('vote_trends_monthly') }}
where roll_calls < 1
    or both_majorities_votes > roll_calls
    or majorities_opposed_votes + majorities_agreed_votes <> both_majorities_votes
    or not_voting_positions > member_positions
