"""Shared by the export tests (test_json_export.py, test_export_*.py,
test_corrections.py): a minimal warehouse for run(), and rows to add to it."""

import datetime as dt


def _warehouse(path, sponsored_rows, cosponsored_rows=(), cosponsored_lists=(), sponsored_lists=(),
               committees=True):
    """A minimal warehouse with the tables run() reads: two members, one vote."""
    import duckdb

    con = duckdb.connect(str(path))
    con.execute("""create table members as select * from (values
                   ('A000001', 120, 'house', 'TX', 2, 'R', 'R'), ('B000002', 119, 'house', 'TX', 3, 'R', 'R'))
                   t(bioguide_id, last_congress, chamber, state, district, party, caucus_party)""")
    con.execute("""create table member_congresses as select * from (values
                   ('A000001', 119, true, date '2025-01-03', date '2027-01-03', 10),
                   ('A000001', 120, true, date '2027-01-03', date '2029-01-03', 1),
                   ('B000002', 119, true, date '2025-01-03', date '2025-06-01', null))
                   t(bioguide_id, congress, served_in_congress, served_from, served_to, votes_cast)""")
    _committee_tables(con, committees)
    con.execute("""create table votes as select 'h119-1-0001' as vote_id, 'house' as chamber, 1 as session,
                   1 as roll_number, date '2025-01-03' as vote_date, timestamp '2025-01-03 12:00' as vote_time_et,
                   'H R 1' as measure_number, 'On Passage' as question, 'Passed' as result,
                   1 as yea_count, 119 as congress, 'hr' as bill_type, '1' as bill_number,
                   'An Act' as measure_title""")
    con.execute("""create table bill_milestones as select 119 as congress, 'hr' as bill_type, '1' as bill_number,
                   'passed_house' as milestone, date '2025-01-03' as first_date, date '2025-01-03' as last_date""")
    con.execute("create table bills (congress integer, bill_type varchar, bill_number varchar, title varchar)")
    con.execute("""create table positions as select 'h119-1-0001' as vote_id, 'A000001' as bioguide_id,
                   'A (R-TX-1)' as member_label, 'house' as chamber, 'TX' as state, 1 as district,
                   'R' as party, 'R' as caucus_party, 'Yea' as position_raw,
                   'yes' as position, 'yes' as caucus_majority_position, false as voted_against_party_majority""")
    for table, rows in (("sponsored_bills", sponsored_rows), ("cosponsored_bills", cosponsored_rows)):
        con.execute(f"""create table {table} (bioguide_id varchar, congress varchar, bill_id varchar, bill_type varchar,
                       bill_number varchar, title varchar, introduced_date date, latest_action_date date,
                       latest_action_text varchar, policy_area varchar, congress_gov_url varchar,
                       latest_vote_id varchar, sponsor_bioguide_id varchar, cosponsored_date date)""")
        for row in rows:
            con.execute(f"insert into {table} (bioguide_id, congress, bill_type, bill_number, introduced_date) "
                        "values (?, ?, ?, ?, ?)", row if len(row) == 5 else (row[0], "120", *row[1:]))
    for table, ids in (("sponsored_lists", sponsored_lists), ("cosponsored_lists", cosponsored_lists)):
        con.execute(f"create table {table} (bioguide_id varchar, congress integer, bill_count integer)")
        for bioguide_id in ids:
            # A bare ID is a list fetched for the 120th; (ID, congress) names the Congress.
            bioguide_id, congress = (bioguide_id, 120) if isinstance(bioguide_id, str) else bioguide_id
            con.execute(f"insert into {table} values (?, ?, 0)", [bioguide_id, congress])
    con.execute("""create table vote_summaries (vote_id varchar, version_code varchar, action_date date,
                   action_desc varchar, summary_html varchar)""")
    con.execute("""create table bill_text_versions (bill_id varchar, congress integer, bill_type varchar,
                   bill_number varchar, version_order bigint, version_type varchar, version_date date,
                   text_url varchar, pdf_url varchar)""")
    con.execute("""create table bill_version_summaries (bill_id varchar, congress integer, bill_type varchar,
                   bill_number varchar, summary_order bigint, version_code varchar, action_date date,
                   action_desc varchar, summary_html varchar, same_as_previous boolean)""")
    con.execute("""create table bill_lobbying (bill_id varchar, congress integer, bill_type varchar,
                   bill_number varchar, organization_count bigint, filing_count bigint, first_year bigint,
                   first_quarter bigint, last_year bigint, last_quarter bigint, congress_measure_count bigint,
                   congress_median_organizations double)""")
    con.execute("""create table bill_lobbying_filings (bill_id varchar, congress integer, bill_type varchar,
                   bill_number varchar, filing_uuid varchar, filing_type varchar, filing_year bigint,
                   quarter integer, posted_date date, filing_url varchar, client_id bigint, client_name varchar,
                   registrant_id bigint, registrant_name varchar)""")
    con.execute("""create table floor_schedule (chamber varchar, item_id varchar, week_date date, filed_date date,
                   category varchar, category_order integer, item_order integer, question varchar,
                   measure_number varchar, bill_type varchar, bill_number varchar, title varchar,
                   amends varchar, congress_gov_url varchar, vote_id varchar, decided_date date,
                   decided_question varchar, decided_outcome varchar)""")
    con.execute("""create table senate_sessions (convene_time_et timestamp, adjourn_time_et timestamp,
                   next_convene_time_et timestamp, pro_forma boolean, next_pro_forma boolean)""")
    con.execute("""create table house_floor_days (legislative_day date, convene_time_et timestamp,
                   adjourned boolean, next_convene_time_et timestamp)""")
    con.execute("""create table house_floor_motions (action_id varchar, congress integer, action_time_et timestamp,
                   legislative_day date, measure_number varchar, line varchar, motion varchar, mover varchar,
                   vote_id varchar)""")
    con.execute("""create table house_clerk_names (congress integer, clerk_name varchar, bioguide_id varchar,
                   state varchar, first_vote_date date, last_vote_date date)""")
    con.execute("create table senate_amendment_sponsors (vote_id varchar, amendment_number varchar, bioguide_id varchar)")
    con.execute("""create table session_days (chamber varchar, congress integer, session_date date,
                   convene_time_et timestamp, adjourn_time_et timestamp, pro_forma boolean)""")
    con.execute("""create table senate_floor_actions (action_id varchar, bill_id varchar, congress integer,
                   bill_type varchar, bill_number varchar, action_date date, kind varchar, method varchar,
                   action_text varchar, title varchar, source varchar, congress_gov_url varchar)""")
    con.execute("create table senate_floor_log_days (activity_date date)")
    con.execute("""create table senate_voice_confirmations (confirmation_id varchar, congress integer,
                   action_date date, docnum varchar, title varchar, nominees integer, is_military boolean)""")
    con.execute("""create table laws_and_vetoes as select * from (values
                   ('119-hr-1:became_law', 'became_law', date '2025-02-01', 119, 'hr', '1', 'An Act',
                    'public', '119-3', false, 'https://www.congress.gov/bill/119th-congress/house-bill/1'))
                   t(outcome_id, outcome, outcome_date, congress, bill_type, bill_number, title,
                     law_type, law_number, over_veto, congress_gov_url)""")
    con.execute("""create table awaiting_president as select * from (values
                   ('119-hr-1', 119, 'hr', '1', date '2025-02-03', date '2025-02-14', 'An Act',
                    'https://www.congress.gov/bill/119th-congress/house-bill/1'))
                   t(bill_id, congress, bill_type, bill_number, presented_date, deadline_date, title,
                     congress_gov_url)""")
    con.execute("""create table supreme_court_arguments as select * from (values
                   ('25-2', 'B v. C', 'docket', date '2026-12-09', false, 2026, 'Court X',
                    'https://www.supremecourt.gov/d/25-2', null, null, null, ['25-1']),
                   ('25-1', 'A v. B', 'argument_list', date '2026-12-01', true, 2026, null,
                    'https://www.supremecourt.gov/d/25-1', 'https://www.supremecourt.gov/qp/25-00001qp.pdf',
                    'https://www.supremecourt.gov/t/25-1.pdf', null, []::varchar[]),
                   ('25-3', null, null, date '2026-12-09', false, 2026, null,
                    'https://www.supremecourt.gov/d/25-3', null, null, null, []::varchar[]))
                   t(docket, case_name, case_name_source, argument_date, is_argued, term, lower_court,
                     docket_url, question_presented_url, transcript_url, audio_url, argued_with)""")
    con.execute("""create table bill_funnel as select * from (values
                   ('118-bills:introduced', 118, 'bills', 'introduced', 1, 100, 60, false,
                    date '2023-01-03', 700, date '2024-12-03', date '2026-12-03'),
                   ('119-bills:became_law', 119, 'bills', 'became_law', 5, 2, 2, true,
                    date '2025-01-03', 700, date '2026-12-03', date '2026-12-03'),
                   ('119-bills:introduced', 119, 'bills', 'introduced', 1, 50, 50, true,
                    date '2025-01-03', 700, date '2026-12-03', date '2026-12-03'))
                   t(funnel_id, congress, measure_group, stage, stage_order, measures,
                     measures_at_same_point, is_newest_congress, term_start_date, days_into_term,
                     same_point_date, as_of_date)""")
    con.execute("""create table policy_area_introduced as select * from (values
                   (119, 'Not yet assigned', 'unassigned', 50::bigint, 0::bigint, 0.0::double, date '2026-12-20'),
                   (119, 'Health', 'policy_area', 20::bigint, 1::bigint, 5.0::double, date '2026-12-20'),
                   (119, 'Congress', 'policy_area', 10::bigint, 4::bigint, 40.0::double, date '2026-12-20'))
                   t(congress, area, area_kind, introduced, with_roll_call, with_roll_call_pct, as_of_date)""")
    con.execute("""create table vote_trends_monthly as select * from (values
                   (119, 'senate', date '2026-03-01', 10, 9, 6, 3, 1000::bigint, 30::bigint, 9, 1, 5, 2, 1, 0),
                   (119, 'house', date '2026-04-01', 20, 18, 12, 6, 8600::bigint, 200::bigint, 19, 2, 6, 3, 2, 6),
                   (119, 'house', date '2026-03-01', 30, 28, 20, 8, 12900::bigint, 500::bigint, 30, 3, 10, 5, 4, 8),
                   (118, 'house', date '2024-12-01', 5, 5, 1, 4, 2150::bigint, 40::bigint, 5, 0, 1, 0, 0, 4))
                   t(congress, chamber, month, roll_calls, both_majorities_votes, majorities_opposed_votes,
                     majorities_agreed_votes, member_positions, not_voting_positions, margin_votes,
                     margin_1_votes, margin_2_5_votes, margin_6_10_votes, margin_11_25_votes,
                     margin_over_25_votes)""")
    con.execute("""create table member_bios as select 'A000001' as bioguide_id, 'CDIR-2026-02-20' as edition,
                   date '2026-02-20' as date_issued, 'of Town, AL; born in Town, AL' as opening,
                   'B.A., Example College' as education, 'teacher' as professional_history,
                   null::varchar as military_service""")
    con.execute("""create table member_policy_area_stats as select * from (values
                   ('A000001', 119, 'Rules for floor debate', 'rules', 3, 2, 1, 0, 0, 66.7::double),
                   ('A000001', 119, 'Health', 'policy_area', 5, 4, 0, 0, 1, 100.0::double),
                   ('A000001', 120, 'Nominations', 'nominations', 1, 1, 0, 0, 0, null))
                   t(bioguide_id, congress, area, area_kind, roll_calls, yes_votes, no_votes, present_votes,
                     missed_votes, with_party_majority_pct)""")
    con.execute("""create table senator_pair_agreement as select * from (values
                   (119, 'AL', 'A000001', 'C000003', 900, 880, 850, 30, 96.6::double),
                   (119, 'AL', 'A000001', 'D000004', 2, 1, 1, 0, 100.0::double),
                   (120, 'AL', 'A000001', 'C000003', 4, 0, 0, 0, null))
                   t(congress, state, bioguide_id_a, bioguide_id_b, shared_roll_calls, both_voted, same_votes,
                     different_votes, same_votes_pct)""")
    con.execute(f"create table member_campaign_finance as select * from ({CAMPAIGN_FINANCE_SQL})")
    con.close()


# One FEC election for A000001; test_export_members checks its block.
CAMPAIGN_FINANCE_SQL = """
    select 'A000001' as bioguide_id, 'house' as chamber, 'H0AL00001' as candidate_id,
           2026 as election_year, true as is_latest, true as is_full_period,
           date '2025-01-01' as period_start, date '2025-01-01' as coverage_start_date,
           date '2026-11-23' as coverage_end_date, 'POST-GENERAL' as last_report_type,
           date '2026-12-03' as filed_date, 'https://docquery.fec.gov/pdf/1/1.pdf' as filing_url,
           false as filing_amended,
           1000::double as receipts, 800::double as disbursements, 300::double as cash_on_hand,
           650::double as individual_contributions, 500::double as individual_itemized_contributions,
           150::double as individual_unitemized_contributions,
           200::double as other_political_committee_contributions,
           10::double as political_party_committee_contributions, 0::double as candidate_contribution,
           0::double as loans_made_by_candidate, 140::double as other_receipts,
           140::double as remaining_receipts,
           350::double as in_state_itemized, 100::double as out_of_state_itemized,
           date '2026-09-30' as transaction_coverage_date,
           900::double as chamber_median_receipts,
           100::double as chamber_median_individual_unitemized_contributions,
           400::double as chamber_median_individual_itemized_contributions,
           250::double as chamber_median_other_political_committee_contributions,
           5::double as chamber_median_political_party_committee_contributions,
           0::double as chamber_median_candidate_contribution,
           0::double as chamber_median_loans_made_by_candidate,
           60::double as chamber_median_remaining_receipts,
           400::bigint as chamber_median_count
"""


def _committee_tables(con, with_rows: bool) -> None:
    """One committee with one subcommittee, A000001 on both; or the tables empty, as they
    are when the raw folder predates the committee files."""
    con.execute("""create table committees (committee_id varchar, parent_committee_id varchar, chamber varchar,
                   name varchar, url varchar, minority_url varchar, jurisdiction varchar,
                   jurisdiction_source varchar, member_count bigint)""")
    con.execute("""create table committee_members (committee_id varchar, bioguide_id varchar, side varchar,
                   rank bigint, title varchar)""")
    if with_rows:
        con.execute("""insert into committees values
                       ('HSXX', null, 'house', 'House Committee on Examples', 'https://example.house.gov/', null,
                        'Examples.', null, 1),
                       ('HSXX01', 'HSXX', 'house', 'Small Examples', null, null, null, null, 1)""")
        con.execute("""insert into committee_members values
                       ('HSXX', 'A000001', 'majority', 1, 'Chair'), ('HSXX01', 'A000001', 'majority', 1, null)""")
    con.execute("""create table committee_meetings (meeting_id varchar, chamber varchar, congress integer,
                   meeting_time_et timestamp, meeting_date date, meeting_type varchar, meeting_status varchar,
                   title varchar, building varchar, room varchar, is_closed boolean, closed_basis varchar,
                   is_hearing boolean, url varchar, is_open_meeting boolean default false)""")
    con.execute("""create table committee_meeting_committees (meeting_id varchar, committee_id varchar,
                   name varchar)""")
    con.execute("""create table committee_meeting_witnesses (meeting_id varchar, ordinal integer, name varchar,
                   organization varchar, position varchar)""")
    con.execute("create table committee_meeting_videos (meeting_id varchar, video_url varchar)")
    if with_rows:
        con.execute("""insert into committee_meetings (meeting_id, chamber, congress, meeting_time_et,
                   meeting_date, meeting_type, meeting_status, title, building, room, is_closed,
                   closed_basis, is_hearing, url) values
            ('s-2', 'senate', 119, timestamp '2026-12-02 15:00', date '2026-12-02', 'Closed Hearing', 'scheduled',
             'To receive a closed briefing.', 'Hart', '219', true, 'type', false, 'https://www.congress.gov/event/2'),
            ('h-1', 'house', 119, timestamp '2026-12-01 10:00', date '2026-12-01', 'Hearing', 'scheduled',
             'Closed Hearing: Threats', null, null, true, 'title', false, 'https://www.congress.gov/event/1'),
            ('h-3', 'house', 119, timestamp '2026-12-01 09:00', date '2026-12-01', 'Hearing', 'scheduled',
             'An open hearing', null, null, false, null, true, 'https://www.congress.gov/event/3'),
            ('h-4', 'house', 118, timestamp '2024-12-01 09:00', date '2024-12-01', 'Hearing', 'scheduled',
             'Closed hearing', null, null, true, 'title', false, 'https://www.congress.gov/event/4'),
            ('s-5', 'senate', 119, timestamp '2026-12-03 10:00', date '2026-12-03', 'Open Hearing', 'scheduled',
             'Hearings to examine export controls.', 'Dirksen', '538', false, null, true,
             'https://www.congress.gov/event/5'),
            ('h-6', 'house', 119, timestamp '2026-12-01 11:00', date '2026-12-01', 'Markup', 'scheduled',
             'Various Measures', null, null, false, null, false, 'https://www.congress.gov/event/6'),
            ('h-7', 'house', 118, timestamp '2024-11-01 09:00', date '2024-11-01', 'Hearing', 'scheduled',
             'An earlier hearing', null, null, false, null, true, 'https://www.congress.gov/event/7')""")
        con.execute("update committee_meetings set is_open_meeting = true where meeting_id = 'h-6'")
        con.execute("""insert into committee_meetings values
            ('s-8', 'senate', 119, timestamp '2026-12-02 09:30', date '2026-12-02', 'Open Business Meeting',
             'scheduled', 'Business meeting to consider S. 1.', 'Dirksen', '406', false, null, false,
             'https://www.congress.gov/event/8', true),
            ('h-9', 'house', 118, timestamp '2024-11-02 09:00', date '2024-11-02', 'Markup', 'scheduled',
             'An earlier markup', null, null, false, null, false, 'https://www.congress.gov/event/9', true)""")
        con.execute("""insert into committee_meeting_committees values
            ('s-2', 'SLIN', 'Intelligence'), ('h-1', 'HSXX', 'House Committee on Examples'),
            ('h-1', null, 'Joint Panel'), ('h-3', 'HSXX01', 'Small Examples'), ('h-6', 'HSXX', 'House Committee on Examples')""")
        con.execute("""insert into committee_meeting_witnesses values
            ('h-3', 2, 'Mr. B', null, 'Chair'), ('h-3', 1, 'Ms. A', 'Org A', 'Director')""")
        con.execute("""insert into committee_meeting_videos values ('h-3', 'https://www.youtube.com/watch?v=abc'),
            ('s-8', 'https://www.senate.gov/isvp/?comm=judiciary')""")


def _senate_action(bill_type, bill_number, day, kind="passed", method="unanimous_consent", source="floor_log",
                   title="A title"):
    return {"action_id": f"119-{bill_type}-{bill_number}:{day}:{kind}", "congress": 119, "bill_type": bill_type,
            "bill_number": bill_number, "action_date": dt.date.fromisoformat(day), "kind": kind,
            "method": method, "action_text": "Passed Senate without amendment by Unanimous Consent.",
            "title": title, "source": source,
            "congress_gov_url": f"https://www.congress.gov/bill/119th-congress/x/{bill_number}"}
