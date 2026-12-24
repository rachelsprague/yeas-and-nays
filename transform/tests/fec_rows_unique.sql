-- Grain of the FEC models: one row per candidate per election, one per state in the
-- by-state table, and one per member per election in member_campaign_finance.
-- Warns, as campaign finance is secondary to votes: a duplicate from the API
-- shouldn't stop the run before the bot posts.
{{ config(severity='warn') }}
select 'stg_fec__totals' as model, candidate_id as id, election_year, null as state, count(*) as n
from {{ ref('stg_fec__totals') }}
group by candidate_id, election_year
having count(*) > 1
union all
select 'stg_fec__contributions_by_state', candidate_id, election_year, state, count(*)
from {{ ref('stg_fec__contributions_by_state') }}
group by candidate_id, election_year, state
having count(*) > 1
union all
select 'member_campaign_finance', bioguide_id, election_year, null, count(*)
from {{ ref('member_campaign_finance') }}
group by bioguide_id, election_year
having count(*) > 1
