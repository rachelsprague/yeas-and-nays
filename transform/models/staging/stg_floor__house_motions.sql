-- Motions made and results of motions in the Clerk's floor proceedings (yan.stage.floor.
-- parse_house_motions). vote_id is the House roll call a result line names, built as
-- stg_house__votes builds it; a Congress's session is the year of the legislative day
-- counted from its first (the 119th's first session is 2025), so a roll call after
-- midnight on Dec. 31 stays in the first, and stays the second through Jan. 3, when the
-- next Congress begins. legislative_day is the file's date, from its name
-- (house_days/2025-11-19.xml). Times are Eastern. try_ functions: a malformed value becomes
-- null instead of failing the build.

with source as (
    select * from {{ source('staged', 'house_floor_motions') }}
),

typed as (
    select
        try_cast(congress as integer) as congress,
        action_id,
        try_strptime(action_time, '%Y%m%dT%H:%M:%S') as action_time_et,
        try_strptime(regexp_extract(source_file, '(\d{4}-\d{2}-\d{2})\.xml$', 1), '%Y-%m-%d')::date
            as legislative_day,
        measure_number,
        line,
        motion,
        mover,
        try_cast(roll_number as integer) as roll_number
    from source
)

select
    congress,
    action_id,
    action_time_et,
    legislative_day,
    measure_number,
    line,
    motion,
    mover,
    roll_number,
    case when roll_number is not null and congress is not null and legislative_day is not null then
        'h' || congress || '-' || least(year(legislative_day) - (1787 + 2 * congress) + 1, 2)
        || '-' || lpad(roll_number::varchar, 4, '0')
    end as vote_id
from typed
