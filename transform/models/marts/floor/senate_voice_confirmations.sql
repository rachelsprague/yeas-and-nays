{#-
  One row per nomination the Senate confirmed by voice vote, from its daily floor
  activity log (ingest keeps its last few session days; export keeps a running
  log of the counts per day). A voice vote records no senator's position, so
  these have no vote page.

  A nomination is numbered as the Senate numbers it (PN975, or PN730-7 for one
  part of a nomination it split up). One nomination can name many people: a
  military promotion list's title begins "183 nominations in the Army
  beginning with ...". nominees is that count, or 1.

  is_military: the title names one of the armed forces as the nominee's service
  ("in the Army", "in the Coast Guard"), as the Senate titles military
  nominations. A civilian post in a military department ("to be an Assistant
  Secretary of the Army") isn't.

  action_date is the floor log's date, the Senate's legislative day, as in
  senate_floor_actions: a session that runs past midnight is logged under the
  day it began.

  yan.ingest.senate_confirmations_backfill builds the same rows in Python from
  older floor logs; a change here needs the same change there.
-#}

with confirmed as (
    select
        congress,
        activity_date as action_date,
        docnum,
        document_title as title,
        status_order
    from {{ ref('stg_floor__senate_actions') }}
    where document_prefix = 'PN'
        and regexp_matches(status_text, '^Confirmed by the Senate by Voice Vote\b', 'i')
        -- A row whose Congress or date doesn't parse is dropped, as in senate_floor_actions.
        and congress is not null and activity_date is not null
        and {{ id_part('docnum') }} is not null
    -- The same nomination listed twice on a day counts once.
    qualify row_number() over (
        partition by {{ id_part('docnum') }}, activity_date
        order by status_order, docnum, document_title
    ) = 1
)

select
    {{ id_part('docnum') }} || ':' || action_date as confirmation_id,
    congress,
    action_date,
    docnum,
    title,
    coalesce(
        try_cast(replace(regexp_extract(title, '^([0-9][0-9,]*) nominations? in the ', 1, 'i'), ',', '') as integer),
        1
    ) as nominees,
    coalesce(
        regexp_matches(title, '\bin the (Army|Navy|Air Force|Marine Corps|Space Force|Coast Guard)\b', 'i'),
        false
    ) as is_military
from confirmed
