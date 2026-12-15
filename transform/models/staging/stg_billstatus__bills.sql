select
    cast(congress as integer) as congress,
    bill_type,
    bill_number,
    cast(introduced_date as date) as introduced_date,
    source_file
from {{ source('staged', 'billstatus_bills') }}
