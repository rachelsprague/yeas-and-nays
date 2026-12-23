select
    bioguide_id,
    lis_id,
    first_name,
    last_name,
    official_full_name,
    fec_candidate_id,
    is_current
from {{ source('staged', 'legislators') }}
