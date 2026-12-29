{#-
  Each time a chamber convened, from the floor files on hand: the Senate's session
  days file (this session) and the House's floor proceedings files (this week's,
  and the newest however old). Export keeps every row it has logged, so the log
  outlasts these files.

  Each House legislative day counts once, from the convening that started it (a
  recess doesn't start a new one). A file holding two, as on the day a Congress
  ends and the next convenes, gives a row for each (staging). The Senate lists each time it convened.

  pro_forma is the Senate's own flag, which it records on the session before
  (next_convene_pro_forma); null when that's blank or not on hand, and always for
  the House, whose file doesn't say. A Senate roll call during a sitting the Senate
  flagged overrides the flag to false (the sitting did business). It isn't inferred
  from a sitting's length:
  the Senate can also convene and adjourn at once under an ordinary order, so a
  very short sitting keeps the flag as recorded (Dec. 21, 2026: 38 seconds, 'N').
  A row whose convene time didn't parse is dropped; the staging tests warn
  about it.
-#}

with senate_flagged as (
    select
        congress,
        convene_time_et,
        adjourn_time_et,
        lead(convene_time_et) over (order by convene_time_et) as next_sitting_time_et,
        lag(next_convene_pro_forma) over (order by convene_time_et) as flagged
    from {{ ref('stg_floor__senate_session_days') }}
    where convene_time_et is not null
),

-- A pro forma session conducts no business, so a Senate roll call during a sitting
-- (from when it convened until it adjourned) means the Senate made it a real session:
-- the flag is overridden to false. With no adjournment on file, the sitting runs until
-- the next one convened, or without end if it's the latest.
senate as (
    select
        'senate' as chamber,
        congress,
        convene_time_et,
        adjourn_time_et,
        case
            when flagged and exists (
                select 1
                from {{ ref('votes') }} as votes
                where votes.chamber = 'senate'
                    and votes.vote_time_et >= senate_flagged.convene_time_et
                    and (coalesce(senate_flagged.adjourn_time_et, senate_flagged.next_sitting_time_et) is null
                        or votes.vote_time_et <= coalesce(senate_flagged.adjourn_time_et, senate_flagged.next_sitting_time_et))
            ) then false
            else flagged
        end as pro_forma
    from senate_flagged
),

house as (
    select
        'house' as chamber,
        congress,
        convene_time_et,
        -- Only once the Clerk marks the day finished (staging sets it no earlier).
        adjourn_time_et,
        cast(null as boolean) as pro_forma
    from {{ ref('stg_floor__house_floor_days') }}
    where convene_time_et is not null
)

select
    chamber,
    congress,
    cast(convene_time_et as date) as session_date,
    convene_time_et,
    adjourn_time_et,
    pro_forma
from (select * from senate union all select * from house)
