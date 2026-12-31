{#-
  Each time the Senate convened this session, when it was set to convene next, and
  whether each of those is a pro forma session. A malformed row (null after
  try_strptime) is dropped, so it can't become the "latest" session and hide the
  next convene time.

  This is the one place the pro forma rule lives (session_days and the floor status
  in export both read it). The Senate flags a pro forma session on the session
  before (next_convene_pro_forma, as recorded). A pro forma session conducts no
  business, so a Senate roll call during a flagged sitting means the Senate made it a
  real session: the flag is overridden to false. The sitting runs from when it
  convened until it adjourned; with no adjournment on file, until the next one
  convened, or without end if it's the latest. It isn't inferred from a sitting's
  length: the Senate can also convene and adjourn at once under an ordinary order,
  so a very short sitting keeps the flag as recorded (Dec. 21, 2026: 38 seconds, 'N').
  Nor the other way: the file can lag, so a one-minute pro forma session can look
  long until its adjournment shows up.

  next_pro_forma is the same rule for the next convening: the next row's pro_forma
  when it's on file, else (for the latest row, while senate.gov hasn't listed the
  sitting yet) the flag, overridden by a Senate roll call at or after the time set.
-#}

with sittings as (
    select
        congress,
        legislative_day,
        convene_time_et,
        adjourn_time_et,
        next_convene_time_et,
        next_convene_pro_forma,
        lead(convene_time_et) over (order by convene_time_et) as next_sitting_time_et,
        lag(next_convene_pro_forma) over (order by convene_time_et) as flagged
    from {{ ref('stg_floor__senate_session_days') }}
    where convene_time_et is not null
),

senate_votes as (
    select vote_time_et
    from {{ ref('votes') }}
    where chamber = 'senate' and vote_time_et is not null
),

labeled as (
    select
        *,
        case
            when flagged and exists (
                select 1
                from senate_votes
                where senate_votes.vote_time_et >= sittings.convene_time_et
                    and (coalesce(sittings.adjourn_time_et, sittings.next_sitting_time_et) is null
                        or senate_votes.vote_time_et <= coalesce(sittings.adjourn_time_et, sittings.next_sitting_time_et))
            ) then false
            else flagged
        end as pro_forma
    from sittings
)

select
    congress,
    legislative_day,
    convene_time_et,
    adjourn_time_et,
    next_convene_time_et,
    next_convene_pro_forma,
    pro_forma,
    case
        when next_sitting_time_et is not null then lead(pro_forma) over (order by convene_time_et)
        when next_convene_pro_forma and exists (
            select 1
            from senate_votes
            where senate_votes.vote_time_et >= labeled.next_convene_time_et
        ) then false
        else next_convene_pro_forma
    end as next_pro_forma
from labeled
