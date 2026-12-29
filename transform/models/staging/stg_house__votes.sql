with source as (
    select * from {{ source('staged', 'house_votes') }}
),

typed as (
    select
        cast(congress as integer) as congress,
        cast(regexp_extract(session, '^(\d+)', 1) as integer) as session,
        cast(rollcall_num as integer) as roll_number,
        strptime(action_date, '%d-%b-%Y')::date as vote_date,
        strptime(action_date || ' ' || action_time_etz, '%d-%b-%Y %H:%M') as vote_time_et,
        vote_question as question,
        vote_type,
        vote_result as result,
        legis_num as measure_number,
        bill_type,
        bill_number,
        vote_desc as measure_title,
        amendment_num as amendment_number,
        amendment_author,
        cast(yea_total as integer) as yea_count,
        cast(nay_total as integer) as nay_count,
        cast(present_total as integer) as present_count,
        cast(not_voting_total as integer) as not_voting_count,
        source_file
    from source
)

select
    'h' || congress || '-' || session || '-' || lpad(roll_number::varchar, 4, '0') as vote_id,
    'house' as chamber,
    *,
    -- The Clerk files a vote under its session's year, not the year it was cast: a
    -- second-session vote on Jan. 1-2 (e.g. 112th Congress roll 659, Jan. 1, 2013)
    -- is in evs/2012/. Session 1 of Congress c is year 1787 + 2c.
    'https://clerk.house.gov/Votes/' || (1786 + 2 * congress + session) || roll_number as source_url,
    'https://clerk.house.gov/evs/' || (1786 + 2 * congress + session) || '/roll'
        || lpad(roll_number::varchar, 3, '0') || '.xml' as xml_url
from typed
