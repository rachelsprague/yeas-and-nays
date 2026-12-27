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

  remaining_receipts is the rest of receipts after the six source categories below
  (transfers from other authorized committees, other loans, offsets and refunds), so
  the parts add up to receipts. It's null when receipts or every category is unreported
  (the remainder would be all of receipts), or when the categories add up to more than
  receipts (amended reports can briefly disagree).

  chamber_median_<source> is the median of that source among the same members as
  chamber_median_receipts, over those who reported it (a member whose
  remaining_receipts is null isn't in that one's median).
-#}

{% set min_peers = var('fec_median_min_members', 10) %}
{% set sources = [
    'individual_unitemized_contributions',
    'individual_itemized_contributions',
    'other_political_committee_contributions',
    'political_party_committee_contributions',
    'candidate_contribution',
    'loans_made_by_candidate',
    'remaining_receipts',
] %}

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
        case
            when mt.receipts is null
                or coalesce(
                    mt.individual_unitemized_contributions, mt.individual_itemized_contributions,
                    mt.other_political_committee_contributions, mt.political_party_committee_contributions,
                    mt.candidate_contribution, mt.loans_made_by_candidate
                ) is null
                then null
            else round(mt.receipts
                - coalesce(mt.individual_unitemized_contributions, 0)
                - coalesce(mt.individual_itemized_contributions, 0)
                - coalesce(mt.other_political_committee_contributions, 0)
                - coalesce(mt.political_party_committee_contributions, 0)
                - coalesce(mt.candidate_contribution, 0)
                - coalesce(mt.loans_made_by_candidate, 0), 2)
        end as receipts_rest,
        partial_start.bioguide_id is null
            and coalesce(service_end.last_term_end >= least(mt.period_end, current_date), false)
            as is_full_period
    from member_totals as mt
    left join partial_start
        on partial_start.bioguide_id = mt.bioguide_id and partial_start.election_year = mt.election_year
    left join service_end
        on service_end.bioguide_id = mt.bioguide_id and service_end.chamber = mt.chamber
),

-- The remainder can't be negative: categories over receipts mean the reports disagree.
parts as (
    select
        * exclude (receipts_rest),
        case when receipts_rest >= 0 then receipts_rest end as remaining_receipts
    from flagged
),

medians as (
    select
        chamber,
        election_year,
        median(receipts) as chamber_median_receipts,
        {%- for s in sources %}
        median({{ s }}) as chamber_median_{{ s }},
        {%- endfor %}
        count(*) as chamber_median_count
    from parts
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
    parts.bioguide_id,
    parts.chamber,
    parts.candidate_id,
    parts.election_year,
    parts.is_latest,
    parts.is_full_period,
    parts.period_start,
    parts.coverage_start_date,
    parts.coverage_end_date,
    parts.last_report_type,
    parts.filed_date,
    parts.filing_url,
    parts.filing_amended,
    parts.receipts,
    parts.disbursements,
    parts.cash_on_hand,
    parts.individual_contributions,
    parts.individual_itemized_contributions,
    parts.individual_unitemized_contributions,
    parts.other_political_committee_contributions,
    parts.political_party_committee_contributions,
    parts.candidate_contribution,
    parts.loans_made_by_candidate,
    parts.other_receipts,
    parts.remaining_receipts,
    by_state.in_state_itemized,
    by_state.out_of_state_itemized,
    parts.transaction_coverage_date,
    medians.chamber_median_receipts,
    {%- for s in sources %}
    medians.chamber_median_{{ s }},
    {%- endfor %}
    medians.chamber_median_count
from parts
left join by_state
    on by_state.bioguide_id = parts.bioguide_id and by_state.election_year = parts.election_year
left join medians
    on medians.chamber = parts.chamber and medians.election_year = parts.election_year
