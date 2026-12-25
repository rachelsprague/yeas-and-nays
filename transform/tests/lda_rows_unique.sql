-- Grain of the lobbying models: one row per report and measure it names (staging and
-- bill_lobbying_filings), and one per measure in bill_lobbying. Warns, as lobbying is
-- secondary to votes: a duplicate shouldn't stop the run before the bot posts.
{{ config(severity='warn') }}
select 'stg_lda__filing_measures' as model, filing_uuid, congress || '-' || bill_type || '-' || bill_number as bill_id,
    count(*) as n
from {{ ref('stg_lda__filing_measures') }}
group by filing_uuid, congress, bill_type, bill_number
having count(*) > 1
union all
select 'bill_lobbying_filings', filing_uuid, bill_id, count(*)
from {{ ref('bill_lobbying_filings') }}
group by filing_uuid, bill_id
having count(*) > 1
union all
select 'bill_lobbying', null, bill_id, count(*)
from {{ ref('bill_lobbying') }}
group by bill_id
having count(*) > 1
