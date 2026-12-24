select
    candidate_id,
    election_year,
    last_report_type,
    receipts,
    disbursements,
    cash_on_hand,
    individual_contributions,
    individual_itemized_contributions,
    individual_unitemized_contributions,
    other_political_committee_contributions,
    political_party_committee_contributions,
    candidate_contribution,
    loans_made_by_candidate,
    other_receipts,
    cast(coverage_start_date as date) as coverage_start_date,
    cast(coverage_end_date as date) as coverage_end_date,
    cast(transaction_coverage_date as date) as transaction_coverage_date,
    -- When the report these totals run through was filed, and a link to it: newest election only.
    cast(filed_date as date) as filed_date,
    filing_url
from {{ source('staged', 'fec_totals') }}
