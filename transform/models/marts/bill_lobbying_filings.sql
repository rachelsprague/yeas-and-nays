{#-
  One row per bill or resolution with a recorded vote and each lobbying report
  (LD-2) that names it, for bill pages: the report's year and quarter, client,
  registrant, posting date and link.

  A registrant files one report a quarter for each client, and an amendment
  is a complete new version of it. So only the newest filing for a
  registrant, client, year and quarter counts: an amended report that no
  longer names the measure (or reports no activity) takes the original's
  mention away. A filing missing its registrant or client ID stands alone.

  The match is by bill number as the filer wrote it (stg_lda__filing_measures),
  so a report that wrote the number another way isn't here. Nothing in a
  report says whether its client supported or opposed the measure, and its
  income or expenses cover every issue in it, so neither is here either.
-#}

with filings as (
    select * from {{ ref('stg_lda__filings') }}
    where filing_year is not null and quarter is not null and posted_at is not null
),

current_reports as (
    select *
    from filings
    qualify row_number() over (
        partition by
            coalesce(cast(registrant_id as varchar), filing_uuid),
            coalesce(cast(client_id as varchar), filing_uuid),
            filing_year,
            quarter
        order by posted_at desc, filing_uuid desc
    ) = 1
),

measures_with_votes as (
    select distinct congress, bill_type, bill_number
    from {{ ref('votes') }}
    where bill_type is not null and bill_number is not null
)

select
    m.congress || '-' || m.bill_type || '-' || m.bill_number as bill_id,
    m.congress,
    m.bill_type,
    m.bill_number,
    r.filing_uuid,
    r.filing_type,
    r.filing_year,
    r.quarter,
    r.posted_date,
    r.filing_url,
    r.client_id,
    r.client_name,
    r.registrant_id,
    r.registrant_name
from current_reports as r
inner join {{ ref('stg_lda__filing_measures') }} as m
    on r.filing_uuid = m.filing_uuid
inner join measures_with_votes as v
    on m.congress = v.congress
    and m.bill_type = v.bill_type
    and m.bill_number = v.bill_number
