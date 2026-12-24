{#-
  One row per bill or resolution per step it has reached on its path from
  introduction to law, with the first and last date of that step, for the
  vote page's path. From three sources:

  - bills: the introduced date (and the "Introduced in House" action, for a
    bill whose details aren't fetched yet).
  - Congress.gov actions recorded by the Library of Congress (source system
    9), whose action codes mark milestones (8000 passed in the House, 17000
    passed in the Senate, 28000 presented to the President, ...). Actions of
    type Committee are reports and discharges. Actions on resolving
    differences between the chambers come from any source, for a measure
    that has passed both chambers.
  - This site's own roll calls: a passage vote that carried, a passage vote
    that failed, a vote on concurring in the other chamber's amendment or
    on a conference report, and a veto override vote. Congress.gov adds its
    milestone codes days after the action, so the votes fill that gap.
-#}

with actions as (
    select * from {{ ref('stg_congress_gov__bill_actions') }}
),

from_library_of_congress as (
    select
        congress, bill_type, bill_number, action_date,
        case
            when action_type = 'IntroReferral' and regexp_matches(action_text, '^(Introduced|Submitted) in (the )?(House|Senate)', 'i')
                then 'introduced'
            when action_type = 'Committee' then 'committee'
            when action_code = '8000' then 'passed_house'
            -- A failed suspension vote can be followed by passage under a rule, so it
            -- doesn't stop the path (as with this site's own votes below).
            when action_code = '9000' and action_text not ilike '%suspend the rules%' then 'failed_house'
            when action_code = '17000' then 'passed_senate'
            when action_code = '18000' then 'failed_senate'
            when action_code = '28000' then 'presented'
            when action_code = '31000' then 'vetoed'
            when action_text ilike 'Pocket vetoed%' then 'pocket_vetoed'
            when regexp_matches(action_text, '^Passed (House|Senate) over veto', 'i')
                then 'override_passed_' || lower(regexp_extract(action_text, '(House|Senate)', 1))
            when regexp_matches(action_text, '^Failed of passage in (House|Senate) over veto', 'i')
                then 'override_failed_' || lower(regexp_extract(action_text, '(House|Senate)', 1))
            when action_code = '36000' or regexp_matches(action_text, '^Became (Public|Private) Law', 'i')
                then 'became_law'
        end as milestone
    from actions
    where source_system_code = '9'
),

{#- The Senate passed a House bill or joint resolution as the House passed it, so there
    are no differences to resolve ("Passed Senate without amendment by Unanimous Consent."). #}
from_senate_unamended as (
    select congress, bill_type, bill_number, action_date, 'passed_unamended_senate' as milestone
    from actions
    where source_system_code = '9' and action_code = '17000'
        and bill_type in ('hr', 'hjres')
        and action_text ilike '%Passed Senate without amendment%'
),

votes as (
    select vote_id, chamber, congress, bill_type, bill_number, vote_date, question, carried
    from {{ ref('votes') }}
    where bill_type is not null and carried is not null
),

from_votes as (
    select
        congress, bill_type, bill_number, vote_date as action_date,
        case
            when question like '%Objections of the President%'
                or regexp_matches(question, '^On (Overriding the Veto|the Veto Message)')
                then (case when carried then 'override_passed_' else 'override_failed_' end) || chamber
            when (chamber = 'house' and regexp_matches(question,
                    '^(On Passage|On Agreeing to the Resolution(, as Amended)?|On Motion to Suspend the Rules and (Pass|Agree)(, as Amended)?)$'))
                or (chamber = 'senate' and regexp_matches(question,
                    '^On (Passage of the Bill|the Joint Resolution|the Concurrent Resolution|the Resolution)\b'))
                then case
                    when carried then 'passed_' || chamber
                    -- A failed suspension vote can be followed by passage under a rule.
                    when question not like 'On Motion to Suspend%' then 'failed_' || chamber
                end
            -- House: "On Motion to Concur in the Senate Amendment"; Senate: "On the Motion
            -- (Motion to Concur in the House Amendment to S. 1071)".
            when carried and (regexp_matches(question, '^On (the )?Motion (\(Motion )?to (Suspend the Rules and )?Concur')
                or regexp_matches(question, '^On (Agreeing to )?the Conference Report'))
                then 'differences'
        end as milestone
    from votes
),

passed_both_chambers as (
    select congress, bill_type, bill_number
    from (
        select congress, bill_type, bill_number, milestone from from_library_of_congress
        union all
        select congress, bill_type, bill_number, milestone from from_senate_unamended
        union all
        select congress, bill_type, bill_number, milestone from from_votes
    )
    where milestone in ('passed_house', 'passed_senate', 'passed_unamended_senate')
    group by all
    having bool_or(milestone = 'passed_house')
        and bool_or(milestone in ('passed_senate', 'passed_unamended_senate'))
),

{#- Congress.gov also types some floor actions on a measure neither chamber has passed
    as ResolvingDifferences (H.J.Res. 117 in the 119th: a motion to discharge it from
    committee and a motion to table that motion). Differences exist only once both
    chambers have passed it, so such an action counts only for a measure passed in
    both, by Congress.gov's codes or this site's votes. (A carried vote to concur or
    on a conference report, in from_votes, counts on its own: it is itself a step in
    resolving differences.) #}
from_resolving_differences as (
    select a.congress, a.bill_type, a.bill_number, a.action_date, 'differences' as milestone
    from actions as a
    semi join passed_both_chambers as p
        on a.congress = p.congress and a.bill_type = p.bill_type and a.bill_number = p.bill_number
    where a.action_type = 'ResolvingDifferences' or a.action_text ilike 'Resolving differences%'
),

{#- The chambers agree on one text when one concurs in the other's amendment
    without amending it further, or when both agree to a conference report.
    Congress.gov records this only when the bill goes to the President. #}
from_final_agreement as (
    select
        congress, bill_type, bill_number, vote_date as action_date,
        case
            when regexp_matches(question, '^On (the )?Motion (\(Motion )?to (Suspend the Rules and )?Concur')
                and not regexp_matches(question, 'with (an )?Amendment', 'i')
                then 'differences_resolved'
            when regexp_matches(question, '^On (Agreeing to )?the Conference Report')
                then 'conference_report_' || chamber
        end as milestone
    from votes
    where carried
),

introduced as (
    select congress, bill_type, bill_number, introduced_date as action_date, 'introduced' as milestone
    from {{ ref('bills') }}
    where introduced_date is not null
),

all_milestones as (
    select * from from_library_of_congress
    union all by name
    select * from from_senate_unamended
    union all by name
    select * from from_resolving_differences
    union all by name
    select * from from_votes
    union all by name
    select * from from_final_agreement
    union all by name
    select * from introduced
)

select
    congress || '-' || bill_type || '-' || bill_number || ':' || milestone as milestone_id,
    congress || '-' || bill_type || '-' || bill_number as bill_id,
    congress,
    bill_type,
    bill_number,
    milestone,
    min(action_date) as first_date,
    max(action_date) as last_date
from all_milestones
where milestone is not null and action_date is not null
group by all
