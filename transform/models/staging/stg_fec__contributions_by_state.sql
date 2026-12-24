select
    candidate_id,
    election_year,
    state,
    total,
    contribution_count
from {{ source('staged', 'fec_contributions_by_state') }}
