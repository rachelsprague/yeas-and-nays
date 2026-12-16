{{ config(severity='warn') }}
-- Counting only steps reached by the same point in the term can't count more measures
-- than counting the whole term.
select funnel_id, measures, measures_at_same_point
from {{ ref('bill_funnel') }}
where measures_at_same_point > measures
