-- senator_pair_agreement: each pair is ordered and shared at least one roll call,
-- each part is no larger than the whole it is counted from, and same plus
-- different is every roll call where both voted Yea or Nay.
select *
from {{ ref('senator_pair_agreement') }}
where bioguide_id_a >= bioguide_id_b
    or shared_roll_calls < 1
    or both_voted > shared_roll_calls
    or same_votes + different_votes <> both_voted
    or same_votes < 0
    or different_votes < 0
