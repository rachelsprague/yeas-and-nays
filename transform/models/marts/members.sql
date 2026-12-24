{#-
  One row per member who served in a Congress on the site (the congresses
  seed), plus anyone the official record lists on a roll call without such a
  term in congress-legislators (e.g. a member-elect listed on the opening
  quorum call who never took the seat). Chamber, state, district, party, and
  caucus reflect the member's most recent period of service; positions carry
  the values in effect on each vote's date. last_congress is the latest
  Congress the member served in or is recorded in, and served_from/served_to
  are their dates in it (member_congresses has every Congress). chamber_terms and
  chamber_first_term_start count every term in the member's latest chamber, on the
  site or not; other_chamber_* give years in the other chamber. Official links (website, contact form,
  phone, office, social media) are filled only for members in office now:
  former members' records keep links that no longer work. leadership_roles lists the
  leadership roles a member in office holds now (null for none), from congress-legislators,
  each with the date their unbroken stretch in it began.
-#}

with periods as (
    select * from {{ ref('int_member_periods') }}
),

on_site as (
    select * from periods where overlaps_site_congress
),

recorded as (
    select distinct bioguide_id, chamber
    from {{ ref('int_positions_resolved') }}
    where bioguide_id is not null
),

-- Members on a vote with no term in a Congress on the site: their most recent period in that chamber.
recorded_only as (
    select periods.*
    from periods
    inner join recorded
        on recorded.bioguide_id = periods.bioguide_id
        and recorded.chamber = periods.chamber
    where periods.bioguide_id not in (select bioguide_id from on_site)
    qualify row_number() over (partition by periods.bioguide_id order by periods.period_start desc) = 1
),

member_periods as (
    select * from on_site
    union all
    select * from recorded_only
),

latest as (
    select *
    from member_periods
    qualify row_number() over (partition by bioguide_id order by period_start desc) = 1
),

-- The member's latest Congress on the site.
service as (
    select *
    from {{ ref('member_congresses') }}
    qualify row_number() over (partition by bioguide_id order by congress desc) = 1
),

people as (
    select * from {{ ref('stg_legislators__people') }}
),

latest_term as (
    select *
    from {{ ref('stg_legislators__terms') }}
    qualify row_number() over (partition by bioguide_id order by term_start desc) = 1
),

-- Every term begun so far in each chamber (a partial term after an appointment or special
-- election counts as one), for the service line on member pages.
chamber_service as (
    select
        bioguide_id,
        chamber,
        count(*) as terms,
        min(term_start) as first_term_start,
        max(term_end) as last_term_end
    from {{ ref('stg_legislators__terms') }}
    where term_start <= current_date
    group by bioguide_id, chamber
),

-- Roles held now, begun in the Congress in session: on the day a new Congress begins,
-- the last one's roles drop off until congress-legislators lists the new holders, so a
-- page never names a past holder as current.
congress_in_session as (
    select start_date from {{ ref('congresses') }} where congress = {{ var('congress') }}
),

-- The source lists a role again each Congress (a Speaker elected in October 2023 has one
-- entry to Jan. 3, 2025 and another from then), so back-to-back entries for the same title,
-- one ending the day the next begins, are one stretch in the post: `tenure_start` is when
-- it began. After a gap, the stretch starts over.
role_stretches as (
    select
        *,
        sum(case when previous_end = role_start then 0 else 1 end)
            over (partition by bioguide_id, chamber, title order by role_start) as stretch
    from (
        select
            *,
            lag(role_end) over (partition by bioguide_id, chamber, title order by role_start) as previous_end
        from {{ ref('stg_legislators__leadership_roles') }}
        where role_start is not null
    )
),

roles as (
    select
        *,
        min(role_start) over (partition by bioguide_id, chamber, title, stretch) as tenure_start
    from role_stretches
),

leadership as (
    select
        roles.bioguide_id,
        list({'title': roles.title, 'chamber': roles.chamber, 'start': roles.tenure_start}
            order by roles.tenure_start, roles.title) as leadership_roles
    from roles
    cross join congress_in_session
    where roles.role_start >= congress_in_session.start_date
        and roles.role_start <= current_date
        and (roles.role_end is null or roles.role_end > current_date)
    group by roles.bioguide_id
),

-- One row per member, so a repeated entry in the source can't duplicate a member.
social as (
    select *
    from {{ ref('stg_legislators__social_media') }}
    qualify row_number() over (partition by bioguide_id order by x_url, facebook_url) = 1
)

select
    latest.bioguide_id,
    people.lis_id,
    people.first_name,
    people.last_name,
    people.official_full_name,
    people.fec_candidate_id,
    latest.member_label,
    latest.chamber,
    latest.state,
    latest.district,
    latest.party,
    latest.caucus_party,
    -- Delegates and the Resident Commissioner vote only in the Committee of the Whole.
    latest.chamber = 'senate' or latest.state not in ('AS', 'DC', 'GU', 'MP', 'PR', 'VI') as is_voting_member,
    service.congress as last_congress,
    service.served_in_congress,
    service.served_from,
    service.served_to,
    this_chamber.terms as chamber_terms,
    this_chamber.first_term_start as chamber_first_term_start,
    -- Service in the other chamber, before or after: first and last year.
    year(other_chamber.first_term_start) as other_chamber_from_year,
    year(other_chamber.last_term_end) as other_chamber_to_year,
    people.is_current,
    latest_term.website_url,
    latest_term.contact_form_url,
    latest_term.phone,
    -- For tel: links; null unless the recorded number is a 10-digit U.S. number.
    case when length(regexp_replace(latest_term.phone, '[^0-9]', '', 'g')) = 10
        then '+1' || regexp_replace(latest_term.phone, '[^0-9]', '', 'g') end as phone_tel,
    latest_term.office,
    social.x_url,
    social.facebook_url,
    social.instagram_url,
    social.youtube_url,
    social.mastodon_url,
    social.bluesky_url,
    leadership.leadership_roles
from latest
inner join people on people.bioguide_id = latest.bioguide_id
left join service on service.bioguide_id = latest.bioguide_id
left join chamber_service as this_chamber
    on this_chamber.bioguide_id = latest.bioguide_id and this_chamber.chamber = latest.chamber
left join chamber_service as other_chamber
    on other_chamber.bioguide_id = latest.bioguide_id and other_chamber.chamber != latest.chamber
left join latest_term on latest_term.bioguide_id = latest.bioguide_id and people.is_current
left join social on social.bioguide_id = latest.bioguide_id and people.is_current
left join leadership on leadership.bioguide_id = latest.bioguide_id and people.is_current
