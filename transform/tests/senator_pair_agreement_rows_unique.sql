-- Grain of senator_pair_agreement: one row per Congress per pair of senators.
select congress, bioguide_id_a, bioguide_id_b, count(*) as n
from {{ ref('senator_pair_agreement') }}
group by congress, bioguide_id_a, bioguide_id_b
having count(*) > 1
