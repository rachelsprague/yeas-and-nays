{#-
  One row per bill and resolution introduced in each Congress from the 108th on (GovInfo
  BILLSTATUS), with the date it reached each step of the bill funnel, for every measure,
  not only those with a roll call (bill_milestones has those, in more detail).

  Steps count a measure that reached that step or a later one, so each step's count is
  at most the one before it. A measure can skip a step: many pass the House under
  suspension of the rules with no committee report, and a measure passed as part of
  another never passes on its own. So:

  - introduced: the introduced date, for a measure with any Library of Congress action.
    A number reserved for a leader and never introduced ("Reserved for the Speaker.") has
    none and is left out. A committee's original measure counts from its report.
  - past_committee: reported by a committee (codes 5000 House, 14000 Senate, 1010 an
    original measure), or a committee discharged (5500, 14500), or any later step.
  - passed_one_chamber: passed or agreed to in the House (8000) or Senate (17000).
  - passed_both_chambers: passed in both (bills, joint and concurrent resolutions; a
    simple resolution goes through one chamber only), or became law.
  - became_law: became a public or private law (36000, 41000), bills and joint
    resolutions only. A concurrent resolution never goes to the President.

  The codes are the ones bill_milestones reads from the same Library of Congress actions.
-#}

with bills as (
    select * from {{ ref('stg_billstatus__bills') }}
),

actions as (
    select * from {{ ref('stg_billstatus__actions') }}
    where action_date is not null
),

by_bill as (
    select
        congress, bill_type, bill_number,
        min(action_date) as first_action_date,
        min(action_date) filter (where action_code in ('5000', '14000', '1010', '5500', '14500')) as committee_date,
        min(action_date) filter (where action_code = '8000') as passed_house_date,
        min(action_date) filter (where action_code = '17000') as passed_senate_date,
        min(action_date) filter (where action_code in ('36000', '41000')
            or regexp_matches(action_text, '^Became (Public|Private) Law', 'i')) as law_date
    from actions
    group by all
),

grouped as (
    select
        bills.congress,
        bills.bill_type,
        bills.bill_number,
        case
            when bills.bill_type in ('hr', 's', 'hjres', 'sjres') then 'bills'
            when bills.bill_type in ('hconres', 'sconres') then 'concurrent_resolutions'
            else 'simple_resolutions'
        end as measure_group,
        coalesce(bills.introduced_date, by_bill.first_action_date) as introduced_date,
        by_bill.committee_date,
        by_bill.passed_house_date,
        by_bill.passed_senate_date,
        by_bill.law_date
    from bills
    inner join by_bill using (congress, bill_type, bill_number)
),

became_law as (
    select *, case when measure_group = 'bills' then law_date end as became_law_date
    from grouped
),

passed_both as (
    select
        *,
        case when measure_group != 'simple_resolutions' then
            -- least() skips nulls in DuckDB; greatest() would too, so both passages are checked.
            least(
                case when passed_house_date is not null and passed_senate_date is not null
                    then greatest(passed_house_date, passed_senate_date) end,
                became_law_date)
        end as passed_both_chambers_date
    from became_law
),

passed_one as (
    select
        *,
        least(passed_house_date, passed_senate_date, passed_both_chambers_date) as passed_one_chamber_date
    from passed_both
)

select
    congress || '-' || bill_type || '-' || bill_number as bill_id,
    congress,
    bill_type,
    bill_number,
    measure_group,
    -- An action dated before the introduced date would otherwise count a later step first.
    least(introduced_date, committee_date, passed_one_chamber_date) as introduced_date,
    least(committee_date, passed_one_chamber_date) as past_committee_date,
    passed_one_chamber_date,
    passed_both_chambers_date,
    became_law_date
from passed_one
