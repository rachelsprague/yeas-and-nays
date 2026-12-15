{#-
  One row per bill or joint resolution with a recorded vote that has been
  presented to the President and has no outcome yet: no action saying it
  became law, was vetoed or was pocket vetoed (bill_milestones, as
  laws_and_vetoes reads them). Once Congress.gov records the outcome, the
  measure moves to laws_and_vetoes.

  deadline_date is the last of the ten days (Sundays excepted) the
  Constitution gives the President after presentment (Article I, Section 7):
  the tenth day after the presented date that isn't a Sunday. Holidays count.
  It's what the Constitution says, not a prediction: what happens if the
  President doesn't act by then depends on whether Congress's adjournment
  prevents the measure's return, which this model doesn't judge.
-#}

with milestones as (
    select * from {{ ref('bill_milestones') }}
    where bill_type in ('hr', 's', 'hjres', 'sjres')
),

decided as (
    select distinct bill_id from milestones
    where milestone in ('became_law', 'vetoed', 'pocket_vetoed')
),

presented as (
    -- The latest presentment, should a measure be presented more than once.
    select bill_id, congress, bill_type, bill_number, last_date as presented_date
    from milestones
    where milestone = 'presented'
        and bill_id not in (select bill_id from decided)
),

bills as (
    select bill_id, title, congress_gov_url from {{ ref('bills') }}
)

select
    presented.bill_id,
    presented.congress,
    presented.bill_type,
    presented.bill_number,
    presented.presented_date,
    -- The 14 days after presentment hold at least ten that aren't Sundays.
    (list_filter(
        list_transform(range(1, 15), lambda i: presented.presented_date + i::integer),
        lambda d: dayofweek(d) != 0
    ))[10] as deadline_date,
    bills.title,
    coalesce(
        bills.congress_gov_url,
        {{ congress_gov_url('presented.congress', 'presented.bill_type', 'presented.bill_number') }}
    ) as congress_gov_url
from presented
left join bills on bills.bill_id = presented.bill_id
