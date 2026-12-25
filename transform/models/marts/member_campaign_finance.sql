{#-
  One row per member per election their campaign reported to the FEC: the FEC's
  totals for the candidate's authorized committees over the whole election period
  (election_full: two years for the House, six for the Senate), from the member's
  FEC candidate ID for their latest chamber. Only an ID for that chamber counts (H
  for the House, S for the Senate), so a senator's old House runs don't appear.

  is_latest marks the newest election with receipts reported: the one a member page
  shows in full. Earlier elections are its history; a newer one with no receipts yet
  is left in the history until it has some.

  in_state_itemized / out_of_state_itemized split itemized individual contributions
  (over $200) by the contributor's state, for the newest election only. They come
  from the FEC's processed records, through transaction_coverage_date, so they
  can add up to less than individual_itemized_contributions.

  filed_date / filing_url: when the FEC received the report the totals run through
  (last_report_type), and a link to it, for the newest election only (STYLE.md: every
  figure says when it was filed). Null when no report matched the totals' end date.
  filing_amended: whether that filing is an amendment, so filed_date is the amendment's
  receipt date; null when filed_date is.

  Context by median (STYLE.md): chamber_median_receipts is the median of receipts
  among members of the same chamber in the same election, never by party.
  Only full-period members count (is_full_period): a member who took the seat
  partway through the election period (a special election or appointment) or
  left it before the period ended is left out (their own row still carries the
  median, and the page says they aren't counted in it). chamber_median_count says
  how many members the median covers; with fewer than min_peers there's no median.
-#}

{% set min_peers = var('fec_median_min_members', 10) %}

with members as (
    select bioguide_id, fec_candidate_id, chamber, state
    from {{ ref('members') }}
    where fec_candidate_id is not null
),

totals as (
    select * from {{ ref('stg_fec__totals') }}
),

member_totals as (
    select
        members.bioguide_id,
        members.chamber,
        members.state,
        totals.*,
        -- The election period: two years for the House, six for the Senate, through Dec. 31 of the election year.
        make_date(totals.election_year - case members.chamber when 'senate' then 5 else 1 end, 1, 1) as period_start,
        make_date(totals.election_year, 12, 31) as period_end,
        -- The newest election with receipts reported; a row with none yet isn't shown in full.
        totals.receipts is not null
            and totals.election_year = max(case when totals.receipts is not null then totals.election_year end)
                over (partition by members.bioguide_id) as is_latest
    from members
    inner join totals
        on totals.candidate_id = members.fec_candidate_id
        and left(totals.candidate_id, 1) = case members.chamber when 'senate' then 'S' else 'H' end
),

terms as (
    select bioguide_id, chamber, term_start, term_end
    from {{ ref('stg_legislators__terms') }}
),

-- A term in this chamber that began partway through the period: an appointment or a
-- special election. Regular terms begin Jan. 3 (allowing a few days' slack).
partial_start as (
    select distinct mt.bioguide_id, mt.election_year
    from member_totals as mt
    inner join terms
        on terms.bioguide_id = mt.bioguide_id and terms.chamber = mt.chamber
    where terms.term_start > mt.period_start + interval 10 day
        and terms.term_start <= mt.period_end
),

-- The member's service in this chamber ended before the period did (or before today,
-- for a period still under way): a departure.
service_end as (
    select bioguide_id, chamber, max(term_end) as last_term_end
    from terms
    group by bioguide_id, chamber
),

flagged as (
    select
        mt.*,
        partial_start.bioguide_id is null
            and coalesce(service_end.last_term_end >= least(mt.period_end, current_date), false)
            as is_full_period
    from member_totals as mt
    left join partial_start
        on partial_start.bioguide_id = mt.bioguide_id and partial_start.election_year = mt.election_year
    left join service_end
        on service_end.bioguide_id = mt.bioguide_id and service_end.chamber = mt.chamber
),

medians as (
    select
        chamber,
        election_year,
        median(receipts) as chamber_median_receipts,
        count(*) as chamber_median_count
    from flagged
    where is_full_period and receipts is not null
    group by chamber, election_year
    having count(*) >= {{ min_peers }}
),

by_state as (
    select
        mt.bioguide_id,
        mt.election_year,
        sum(case when s.state = mt.state then s.total else 0 end) as in_state_itemized,
        sum(case when s.state != mt.state then s.total else 0 end) as out_of_state_itemized
    from member_totals as mt
    inner join {{ ref('stg_fec__contributions_by_state') }} as s
        on s.candidate_id = mt.candidate_id and s.election_year = mt.election_year
    where mt.is_latest
    group by mt.bioguide_id, mt.election_year
)

select
    flagged.bioguide_id,
    flagged.chamber,
    flagged.candidate_id,
    flagged.election_year,
    flagged.is_latest,
    flagged.is_full_period,
    flagged.period_start,
    flagged.coverage_start_date,
    flagged.coverage_end_date,
    flagged.last_report_type,
    flagged.filed_date,
    flagged.filing_url,
    flagged.filing_amended,
    flagged.receipts,
    flagged.disbursements,
    flagged.cash_on_hand,
    flagged.individual_contributions,
    flagged.individual_itemized_contributions,
    flagged.individual_unitemized_contributions,
    flagged.other_political_committee_contributions,
    flagged.political_party_committee_contributions,
    flagged.candidate_contribution,
    flagged.loans_made_by_candidate,
    flagged.other_receipts,
    by_state.in_state_itemized,
    by_state.out_of_state_itemized,
    flagged.transaction_coverage_date,
    medians.chamber_median_receipts,
    medians.chamber_median_count
from flagged
left join by_state
    on by_state.bioguide_id = flagged.bioguide_id and by_state.election_year = flagged.election_year
left join medians
    on medians.chamber = flagged.chamber and medians.election_year = flagged.election_year
