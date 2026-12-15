{{ config(severity='warn') }}
-- Each step of the bill funnel counts measures that reached it or a later step, so no
-- step can count more than the one before it, in all or by the same point in the term.
-- A row here means bill_stages let a measure reach a later step without an earlier one.
select later.funnel_id, later.measures, earlier.measures as earlier_measures,
       later.measures_at_same_point, earlier.measures_at_same_point as earlier_at_same_point
from {{ ref('bill_funnel') }} as later
inner join {{ ref('bill_funnel') }} as earlier
    on earlier.congress = later.congress
    and earlier.measure_group = later.measure_group
    and earlier.stage_order = later.stage_order - 1
where later.measures > earlier.measures
    or later.measures_at_same_point > earlier.measures_at_same_point
