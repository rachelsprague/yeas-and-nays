select
    cast(congress as integer) as congress,
    bill_type,
    bill_number,
    -- try_cast: a malformed date in the bulk data is null (and warns), not a failed build.
    try_cast(action_date as date) as action_date,
    action_code,
    action_type,
    action_text,
    source_file
from {{ source('staged', 'billstatus_actions') }}
