select
    cast(congress as integer) as congress,
    bill_type,
    bill_number,
    bioguide_id,
    -- try_cast: a malformed date in the bulk data is null (and warns), not a failed build.
    try_cast(cosponsored_date as date) as cosponsored_date,
    source_file
from {{ source('staged', 'billstatus_cosponsors') }}
