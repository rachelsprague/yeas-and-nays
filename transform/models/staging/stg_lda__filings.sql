{#-
  One row per quarterly lobbying report from LDA.gov. The quarter comes from
  the filing period; the posting time is kept as a timestamp and as its date
  in Eastern time. The report's link is built from its ID (the address LDA.gov
  documents for a filing), and only for an ID shaped like a UUID, so nothing
  from the file goes into a link.
-#}

select
    filing_uuid,
    filing_type,
    filing_year,
    case filing_period
        when 'first_quarter' then 1
        when 'second_quarter' then 2
        when 'third_quarter' then 3
        when 'fourth_quarter' then 4
    end as quarter,
    try_cast(dt_posted as timestamptz) as posted_at,
    cast(timezone('America/New_York', try_cast(dt_posted as timestamptz)) as date) as posted_date,
    case when regexp_full_match(filing_uuid, '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}')
        then 'https://lda.gov/filings/public/filing/' || filing_uuid || '/print/'
    end as filing_url,
    registrant_id,
    registrant_name,
    client_id,
    client_name
from {{ source('staged', 'lda_filings') }}
