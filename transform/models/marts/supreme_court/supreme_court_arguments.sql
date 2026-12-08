{#-
  One row per Supreme Court case on a saved argument calendar or on a term's
  list of argument transcripts or audio (supremecourt.gov).

  case_name is the Court's short name from the transcript or audio list once
  the case is argued ("Wassily v. Blanche, Att'y Gen."). Before then it's the
  parties as titled on the docket, without the closing "Petitioners" or
  "Respondents" ("International Partners for Ethical Care, Inc., et al. v. Bob
  Ferguson, Governor of Washington, et al."); case_name_source says which.

  argument_date is the date argued, from the lists or the docket's "Argued."
  entry, or, for a case not yet argued (or set to be argued again), the date
  the docket says it's set for. A case dropped from a calendar the Court has
  revised leaves once that calendar is fetched again, unless it was argued.

  Links: the docket page, the question presented (a PDF), and, once posted,
  the transcript (a PDF, posted the day of the argument) and the audio page
  (posted at the end of the week). argued_with lists the cases the Court hears
  with this one (its docket's "Vide" cases); the lists show such cases once,
  so each takes the transcript and audio listed under the other.
-#}

-- Each list's latest row per case: a case argued again is listed again.
with listed as (
    select
        list,
        docket,
        arg_max(case_name, argued_date) as case_name,
        max(argued_date) as argued_date,
        arg_max(url, argued_date) as url
    from {{ ref('stg_supreme_court__argument_lists') }}
    where argued_date is not null
    group by list, docket
),

transcripts as (select * from listed where list = 'transcript'),

audio as (select * from listed where list = 'audio'),

cases as (
    select docket from {{ ref('stg_supreme_court__calendar_cases') }}
    union
    select docket from listed
),

joined as (
    select
        cases.docket,
        coalesce(transcripts.case_name, audio.case_name) as listed_name,
        regexp_replace(dockets.petitioner_title, ',\s*(Petitioners?|Applicants?|Appellants?)\s*$', '')
            || ' v. '
            || regexp_replace(dockets.respondent_title, ',\s*(Respondents?|Appellees?)\s*$', '') as docket_name,
        -- greatest() skips nulls.
        greatest(transcripts.argued_date, audio.argued_date, dockets.argued_date) as argued_date,
        dockets.scheduled_date,
        dockets.lower_court,
        dockets.question_presented_url,
        transcripts.url as transcript_url,
        audio.url as audio_url,
        coalesce(dockets.argued_with, []) as argued_with
    from cases
    left join transcripts using (docket)
    left join audio using (docket)
    left join {{ ref('stg_supreme_court__dockets') }} as dockets using (docket)
),

dated as (
    select
        *,
        case
            when argued_date is null or scheduled_date > argued_date then scheduled_date
            else argued_date
        end as argument_date
    from joined
),

-- The lists show cases heard together once, under one number: such a case takes the
-- other's transcript and audio when they're listed for the same date.
shared as (
    select
        dated.docket,
        min(listed.url) filter (where listed.list = 'transcript') as transcript_url,
        min(listed.url) filter (where listed.list = 'audio') as audio_url
    from dated
    cross join unnest(dated.argued_with) as other (docket)
    inner join listed on listed.docket = other.docket and listed.argued_date = dated.argument_date
    group by dated.docket
)

select
    docket,
    coalesce(listed_name, docket_name) as case_name,
    case
        when listed_name is not null then 'argument_list'
        when docket_name is not null then 'docket'
    end as case_name_source,
    argument_date,
    coalesce(argument_date = argued_date, false) as is_argued,
    case when month(argument_date) >= 10 then year(argument_date) else year(argument_date) - 1 end as term,
    lower_court,
    'https://www.supremecourt.gov/docket/docketfiles/html/public/' || docket || '.html' as docket_url,
    question_presented_url,
    -- Only for the argument dated here: an earlier argument's transcript isn't this one's.
    coalesce(case when argument_date = argued_date then dated.transcript_url end, shared.transcript_url)
        as transcript_url,
    coalesce(case when argument_date = argued_date then dated.audio_url end, shared.audio_url) as audio_url,
    list_sort(argued_with) as argued_with
from dated
left join shared using (docket)
