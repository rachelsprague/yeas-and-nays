{#-
  One row per bill or resolution the Senate passed, agreed to, or concurred in
  without a roll call: by unanimous consent (no senator objected) or by voice
  vote. Neither records how each senator voted, so these have no vote page.
  Nominations and amendments are left out.

  From two sources:

  - The Senate's daily floor activity log (source 'floor_log'), which covers
    only its last few session days (ingest keeps about ten), the same day.
  - Congress.gov actions (source 'congress_gov'), for bills and resolutions
    with a recorded vote on this site (the only ones fetched), which go back
    further but can trail the floor by several days.

  The same action from both sources (same measure, day and kind) is kept once,
  from the floor log.
-#}

with floor_log as (
    select
        congress,
        activity_date as action_date,
        bill_type,
        bill_number,
        document_title as floor_title,
        status_text as action_text,
        'floor_log' as source,
        status_order
    from {{ ref('stg_floor__senate_actions') }}
    -- A measure (not a nomination or amendment): amendments are documents of their own.
    -- A row whose Congress or date doesn't parse is dropped, as the floor schedule is
    -- secondary and mustn't fail the build.
    where bill_type is not null and amends is null
        and congress is not null and activity_date is not null
),

congress_gov as (
    select
        congress,
        action_date,
        bill_type,
        bill_number,
        null as floor_title,
        action_text,
        'congress_gov' as source,
        0 as status_order
    from {{ ref('stg_congress_gov__bill_actions') }}
    -- 17000: passed or agreed to in the Senate (Library of Congress codes). A concurrence
    -- is recorded under resolving differences, by the Senate or the Library.
    where (source_system_code = '9' and action_code = '17000')
        or action_text ilike 'Resolving differences -- Senate actions: Senate concurred%'
),

actions as (
    select
        *,
        case
            when regexp_matches(action_text, '\bby Unanimous Consent\b', 'i') then 'unanimous_consent'
            when regexp_matches(action_text, '\bby Voice Vote\b', 'i') then 'voice_vote'
        end as method,
        case
            when regexp_matches(action_text, '^(Resolving differences -- Senate actions: )?Senate concurred in', 'i')
                then 'concurred'
            when regexp_matches(action_text, '^(Passed Senate|Joint resolution passed Senate)', 'i')
                then 'passed'
            when regexp_matches(action_text,
                    '^((Resolution|Concurrent resolution|Joint resolution) agreed to in Senate|Submitted in the Senate, considered, and agreed to)',
                    'i')
                then 'agreed_to'
        end as kind
    from (select * from floor_log union all by name select * from congress_gov)
),

chosen as (
    select *
    from actions
    where method is not null and kind is not null
    qualify row_number() over (
        partition by congress, bill_type, bill_number, action_date, kind
        order by case source when 'floor_log' then 0 else 1 end, status_order
    ) = 1
)

select
    chosen.congress || '-' || chosen.bill_type || '-' || chosen.bill_number
        || ':' || chosen.action_date || ':' || chosen.kind as action_id,
    chosen.congress || '-' || chosen.bill_type || '-' || chosen.bill_number as bill_id,
    chosen.congress,
    chosen.bill_type,
    chosen.bill_number,
    chosen.action_date,
    chosen.kind,
    chosen.method,
    chosen.action_text,
    -- Congress.gov's title for a measure with a recorded vote; otherwise the floor log's.
    coalesce(bills.title, chosen.floor_title) as title,
    chosen.source,
    {{ congress_gov_url('chosen.congress', 'chosen.bill_type', 'chosen.bill_number') }} as congress_gov_url
from chosen
left join {{ ref('bills') }} as bills
    on bills.congress = chosen.congress
    and bills.bill_type = chosen.bill_type
    and bills.bill_number = chosen.bill_number
