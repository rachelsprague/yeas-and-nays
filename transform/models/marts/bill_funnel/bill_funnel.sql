{#-
  The bill funnel: per Congress, measure group and step, how many measures reached that
  step or a later one (bill_stages), from introduced to became law. Every step a group
  can reach has a row, zero or not: bills (and joint resolutions) to became law,
  concurrent resolutions to passed both chambers, simple resolutions to passed one.

  A Congress in progress is compared like with like: measures_at_same_point counts what
  each Congress had reached the same number of days into its term as the newest
  Congress has now. "Now" is as_of_date, the newest date any measure of the newest
  Congress reached a step of the funnel. A term starts on Jan. 3 of the year 1787 + 2 * congress
  (the 119th, in 2025). For the newest Congress, both counts are the same.
-#}

{#- One row per measure per step reached (unpivot leaves out the null dates). #}
with stages as (
    unpivot {{ ref('bill_stages') }}
    on introduced_date, past_committee_date, passed_one_chamber_date, passed_both_chambers_date, became_law_date
    into name stage_column value reached_date
),

steps as (
    select * from (values
        ('introduced', 1), ('past_committee', 2), ('passed_one_chamber', 3),
        ('passed_both_chambers', 4), ('became_law', 5)
    ) as t (stage, stage_order)
),

groups as (
    select * from (values
        ('bills', 5), ('concurrent_resolutions', 4), ('simple_resolutions', 3)
    ) as t (measure_group, last_stage_order)
),

congresses as (
    select distinct congress, make_date(1787 + 2 * congress, 1, 3) as term_start_date
    from {{ ref('bill_stages') }}
),

newest as (
    select
        max(congress) as newest_congress,
        max(reached_date) filter (where congress = (select max(congress) from congresses)) as as_of_date
    from stages
),

point as (
    select
        newest_congress,
        as_of_date,
        -- An integer, so it can be added to a date.
        cast(date_diff('day', make_date(1787 + 2 * newest_congress, 1, 3), as_of_date) as integer) as days_into_term
    from newest
),

grid as (
    select congresses.congress, congresses.term_start_date, groups.measure_group, steps.stage, steps.stage_order
    from congresses
    cross join groups
    inner join steps on steps.stage_order <= groups.last_stage_order
),

counts as (
    select
        stages.congress,
        stages.measure_group,
        replace(stages.stage_column, '_date', '') as stage,
        count(*) as measures,
        count(*) filter (
            where stages.reached_date <= make_date(1787 + 2 * stages.congress, 1, 3) + point.days_into_term
        ) as measures_at_same_point
    from stages
    cross join point
    group by all
)

select
    grid.congress || '-' || grid.measure_group || ':' || grid.stage as funnel_id,
    grid.congress,
    grid.measure_group,
    grid.stage,
    grid.stage_order,
    coalesce(counts.measures, 0) as measures,
    coalesce(counts.measures_at_same_point, 0) as measures_at_same_point,
    grid.congress = point.newest_congress as is_newest_congress,
    grid.term_start_date,
    point.days_into_term,
    grid.term_start_date + point.days_into_term as same_point_date,
    point.as_of_date
from grid
cross join point
left join counts using (congress, measure_group, stage)
