{#-
  One row per Congressional Research Service summary of a bill or
  resolution with a recorded vote: CRS writes one for each version it
  summarizes (Introduced in House, Passed Senate, Public Law...). Oldest
  first (summary_order from 1), by the version's action date; versions on
  the same day by version code, with the public law last.

  CRS sometimes carries a summary forward word for word to a later
  version. same_as_previous is true when a summary's text is identical
  to the one before it (whitespace aside), so a page can say so instead
  of repeating it.
-#}

with summaries as (
    select * from {{ ref('stg_congress_gov__bill_summaries') }}
),

ordered as (
    select
        *,
        row_number() over (
            partition by congress, bill_type, bill_number
            order by
                action_date nulls last,
                -- Same-day versions by version code, which runs in step order
                -- except the public law (49), which comes last.
                version_code = '49',
                version_code,
                updated_at nulls last
        ) as summary_order
    from summaries
)

select
    congress || '-' || bill_type || '-' || bill_number as bill_id,
    congress,
    bill_type,
    bill_number,
    summary_order,
    version_code,
    action_date,
    action_desc,
    summary_html,
    coalesce(
        compared_text = lag(compared_text) over (
            partition by congress, bill_type, bill_number order by summary_order
        ),
        false
    ) as same_as_previous
from (
    -- Compared with runs of whitespace taken as one space, so a reflowed copy still counts.
    select *, trim(regexp_replace(summary_html, '\s+', ' ', 'g')) as compared_text
    from ordered
)
