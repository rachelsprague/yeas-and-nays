-- The FEC candidate ID goes into a fec.gov link: an office letter (H, S or P), a digit, then seven
-- letters or digits. The staging step drops anything else, so a row here means that check was bypassed.
select bioguide_id, fec_candidate_id
from {{ ref('members') }}
where fec_candidate_id is not null
    and not regexp_full_match(fec_candidate_id, '[HSP][0-9][A-Z0-9]{7}')
