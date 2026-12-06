{#-
  One row per bill or joint resolution with a recorded vote per outcome at the
  President's desk: it became law, was vetoed, or was pocket vetoed. A bill
  vetoed and then passed over the veto has two rows, the veto and the law.

  Dates are bill_milestones' (the Library of Congress's milestone actions on
  Congress.gov). The law number comes from the action that records it
  ("Became Public Law No: 119-45."); null until Congress.gov lists one.
-#}

with milestones as (
    select * from {{ ref('bill_milestones') }}
    where milestone in ('became_law', 'vetoed', 'pocket_vetoed')
),

law_numbers as (
    select
        congress, bill_type, bill_number,
        lower(regexp_extract(action_text, '^Became (Public|Private) Law No:? *(\d+-\d+)', 1)) as law_type,
        regexp_extract(action_text, '^Became (Public|Private) Law No:? *(\d+-\d+)', 2) as law_number
    from {{ ref('stg_congress_gov__bill_actions') }}
    where regexp_matches(action_text, '^Became (Public|Private) Law No:? *\d+-\d+', 'i')
    -- One number per bill; a later listing of the same law (another source system) agrees.
    qualify row_number() over (partition by congress, bill_type, bill_number order by action_date, law_number) = 1
),

vetoed as (
    select distinct bill_id from milestones where milestone = 'vetoed'
),

bills as (
    select bill_id, title, congress_gov_url from {{ ref('bills') }}
)

select
    milestones.bill_id || ':' || milestones.milestone as outcome_id,
    milestones.bill_id,
    milestones.congress,
    milestones.bill_type,
    milestones.bill_number,
    milestones.milestone as outcome,
    milestones.first_date as outcome_date,
    case when milestones.milestone = 'became_law' then law_numbers.law_type end as law_type,
    case when milestones.milestone = 'became_law' then law_numbers.law_number end as law_number,
    milestones.milestone = 'became_law' and vetoed.bill_id is not null as over_veto,
    bills.title,
    coalesce(
        bills.congress_gov_url,
        {{ congress_gov_url('milestones.congress', 'milestones.bill_type', 'milestones.bill_number') }}
    ) as congress_gov_url
from milestones
left join law_numbers
    on law_numbers.congress = milestones.congress
    and law_numbers.bill_type = milestones.bill_type
    and law_numbers.bill_number = milestones.bill_number
left join vetoed on vetoed.bill_id = milestones.bill_id
left join bills on bills.bill_id = milestones.bill_id
