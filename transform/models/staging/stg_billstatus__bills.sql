select
    cast(congress as integer) as congress,
    bill_type,
    bill_number,
    -- try_cast: a malformed date in the bulk data is null (and warns), not a failed build.
    try_cast(introduced_date as date) as introduced_date,
    source_file
from {{ source('staged', 'billstatus_bills') }}
