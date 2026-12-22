{#-
  One row per Congress, state and pair of senators from that state who were
  both recorded on at least one of the same roll calls: how often the two voted
  the same way.

  Only roll calls where both voted Yea or Nay count. Present, Not Voting and
  any other answer leave the roll call out for the pair, so a missed vote is
  neither an agreement nor a disagreement. A state usually has one pair per
  Congress; a seat that changed hands (a death, a resignation, an appointment)
  gives one pair for each pair of senators who served at the same time, each
  counting only the roll calls they shared.

  bioguide_id_a sorts before bioguide_id_b, so each pair appears once.
-#}

with senate_positions as (
    select vote_id, congress, state, bioguide_id, position
    from {{ ref('positions') }}
    where chamber = 'senate'
),

pairs as (
    select
        a.congress,
        a.state,
        a.bioguide_id as bioguide_id_a,
        b.bioguide_id as bioguide_id_b,
        count(*) as shared_roll_calls,
        count(*) filter (where a.position in ('yes', 'no') and b.position in ('yes', 'no')) as both_voted,
        count(*) filter (where a.position in ('yes', 'no') and a.position = b.position) as same_votes
    from senate_positions as a
    inner join senate_positions as b
        on b.vote_id = a.vote_id
        and b.state = a.state
        and b.bioguide_id > a.bioguide_id
    group by all
)

select
    congress,
    state,
    bioguide_id_a,
    bioguide_id_b,
    shared_roll_calls,
    both_voted,
    same_votes,
    both_voted - same_votes as different_votes,
    round(100.0 * same_votes / nullif(both_voted, 0), 1) as same_votes_pct
from pairs
