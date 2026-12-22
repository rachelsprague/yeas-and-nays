{{ config(severity='warn') }}
-- A measure counted with a roll call was introduced, so an area can't have more measures
-- with a roll call than introduced, or introduce none.
select congress, area, introduced, with_roll_call
from {{ ref('policy_area_introduced') }}
where with_roll_call > introduced or introduced < 1
