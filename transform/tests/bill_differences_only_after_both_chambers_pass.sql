-- A measure has differences to resolve only once both chambers have passed it.
-- Congress.gov types some floor actions on a measure neither chamber passed as
-- ResolvingDifferences (a motion to discharge, a motion to table it), which would
-- give the measure a "Differences resolved" step and a versions section saying the
-- chambers passed different versions. A carried vote to concur or on a conference
-- report is a step in resolving differences on its own, even while Congress.gov's
-- passage code for the other chamber is still days away, so it is allowed.

with milestones as (
    select bill_id, milestone from {{ ref('bill_milestones') }}
),

passed_both as (
    select bill_id
    from milestones
    group by bill_id
    having bool_or(milestone = 'passed_house')
        and bool_or(milestone in ('passed_senate', 'passed_unamended_senate'))
),

-- The same questions as the concur and conference-report patterns in
-- bill_milestones.sql (from_votes and from_final_agreement): change them together.
resolving_votes as (
    select distinct congress || '-' || bill_type || '-' || bill_number as bill_id
    from {{ ref('votes') }}
    where bill_type is not null and carried
        and (regexp_matches(question, '^On (the )?Motion (\(Motion )?to (Suspend the Rules and )?Concur')
            or regexp_matches(question, '^On (Agreeing to )?the Conference Report'))
)

select m.bill_id, m.milestone
from milestones as m
where m.milestone in ('differences', 'differences_resolved')
    and m.bill_id not in (select bill_id from passed_both)
    and m.bill_id not in (select bill_id from resolving_votes)
