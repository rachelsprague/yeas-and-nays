{#-
  One row per official text version of a bill or resolution with a recorded
  vote, oldest first (version_order from 1), with links to its formatted
  text and PDF on Congress.gov.

  Congress.gov lists versions newest first, but with the enrolled bill
  (often undated) at the top and the public law at the bottom. So the
  order here is by date, with an undated version after the dated ones
  and the public law last; versions on the same day keep the API's order
  (older further down its list).

  A link is kept only when it is on www.congress.gov or www.govinfo.gov
  over https; any other address becomes null, so the page shows no link
  rather than one to an unexpected site.
-#}

with versions as (
    select * from {{ ref('stg_congress_gov__bill_text_versions') }}
),

official as (
    select
        *,
        case when regexp_full_match(coalesce(text_url, ''), 'https://www\.(congress|govinfo)\.gov/[^\s"<>]*')
            then text_url end as official_text_url,
        case when regexp_full_match(coalesce(pdf_url, ''), 'https://www\.(congress|govinfo)\.gov/[^\s"<>]*')
            then pdf_url end as official_pdf_url
    from versions
)

select
    congress || '-' || bill_type || '-' || bill_number as bill_id,
    congress,
    bill_type,
    bill_number,
    row_number() over (
        partition by congress, bill_type, bill_number
        order by
            version_type = 'Public Law',
            version_date is null,
            version_date,
            position desc
    ) as version_order,
    version_type,
    version_date,
    official_text_url as text_url,
    official_pdf_url as pdf_url
from official
