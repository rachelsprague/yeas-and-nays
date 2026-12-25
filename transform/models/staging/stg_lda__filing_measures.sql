select
    filing_uuid,
    congress,
    bill_type,
    bill_number
from {{ source('staged', 'lda_filing_measures') }}
