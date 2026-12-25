{#-
  One row per bill or resolution with a recorded vote that any current
  lobbying report names (bill_lobbying_filings): how many organizations
  (clients) and reports named it in the Congress, its first and last quarter
  named, and, for context, the median number of organizations among the
  measures with a vote in the same Congress that any report named.

  An organization is a client: one that hired several registrants, or lobbied
  for itself and hired a firm, counts once. A client with no ID counts by its
  name. No ranks: only the median, per STYLE.md.
-#}

with filings as (
    select
        *,
        coalesce(cast(client_id as varchar), 'name:' || client_name, 'filing:' || filing_uuid) as organization
    from {{ ref('bill_lobbying_filings') }}
),

per_measure as (
    select
        bill_id,
        congress,
        bill_type,
        bill_number,
        count(distinct organization) as organization_count,
        count(*) as filing_count,
        min(filing_year * 10 + quarter) as first_period,
        max(filing_year * 10 + quarter) as last_period
    from filings
    group by bill_id, congress, bill_type, bill_number
)

select
    bill_id,
    congress,
    bill_type,
    bill_number,
    organization_count,
    filing_count,
    first_period // 10 as first_year,
    first_period % 10 as first_quarter,
    last_period // 10 as last_year,
    last_period % 10 as last_quarter,
    count(*) over (partition by congress) as congress_measure_count,
    median(organization_count) over (partition by congress) as congress_median_organizations
from per_measure
