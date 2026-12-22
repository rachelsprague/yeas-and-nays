import datetime as dt
import importlib.util
import json
from pathlib import Path

import pytest

from yan.export.json_export import (
    EASTERN,
    committees_document,
    dumps,
    floor_schedule_document,
    member_assignments,
    members_as_of_vote,
    meta_document,
    summary_document,
    vote_document,
    with_bot_posts,
    with_measure_label,
)


def test_dumps_is_valid_sorted_and_one_list_item_per_line():
    text = dumps({"b": [{"y": 1, "x": dt.date(2025, 1, 3)}, {"y": 2}], "a": 1})
    assert json.loads(text) == {"a": 1, "b": [{"x": "2025-01-03", "y": 1}, {"y": 2}]}
    assert text.splitlines() == ["{", '  "a": 1,', '  "b": [', '    {"x":"2025-01-03","y":1},', '    {"y":2}', "  ]", "}"]


def test_vote_document_lists_only_members_against_majority():
    positions = [
        {"bioguide_id": "A1", "member_label": "A (R-TX-1)", "party": "R", "caucus_party": "R",
         "position_raw": "Yea", "position": "yes", "caucus_majority_position": "yes",
         "voted_against_party_majority": False},
        {"bioguide_id": "A2", "member_label": "B (R-TX-2)", "party": "R", "caucus_party": "R",
         "position_raw": "Nay", "position": "no", "caucus_majority_position": "yes",
         "voted_against_party_majority": True},
        {"bioguide_id": "A3", "member_label": "C (I-VT)", "party": "I", "caucus_party": "D",
         "position_raw": "Not Voting", "position": "not_voting", "caucus_majority_position": "no",
         "voted_against_party_majority": None},
    ]
    seats = {"A1": ("TX", 1), "A2": ("TX", 2), "A3": ("VT", 0)}
    for p in positions:
        p["chamber"] = "house"
        p["state"], p["district"] = seats[p["bioguide_id"]]
    members = {p["bioguide_id"]: p for p in positions}
    doc = vote_document({"vote_id": "h119-1-0001"}, positions, members)

    assert doc["against_party_majority"] == [{"bioguide_id": "A2", "member_label": "B (R-TX-2)", "position": "Nay"}]
    assert doc["party_totals"] == {"R": {"yes": 1, "no": 1}, "I": {"not_voting": 1}}
    assert doc["caucus_majority_position"] == {"R": "yes", "D": "no"}
    assert doc["positions"] == {"A1": "Yea", "A2": "Nay", "A3": "Not Voting"}
    assert doc["summary"] is None
    assert doc["members_as_of_vote"] == {}


def test_vote_document_counts_a_speaker_election_by_candidate_and_party():
    def voter(i, label, party, raw, position="other"):
        return {"bioguide_id": i, "member_label": label, "party": party, "caucus_party": party, "chamber": "house",
                "state": "LA", "district": 1, "position_raw": raw, "position": position,
                "caucus_majority_position": None, "voted_against_party_majority": None}

    positions = [
        voter("J1", "Johnson (R-LA-4)", "R", "Johnson (LA)"),
        voter("R2", "Two (R-LA-1)", "R", "Johnson (LA)"),
        voter("R3", "Three (R-LA-2)", "R", "Present", "present"),
        voter("D1", "One (D-LA-3)", "D", "Jeffries"),
    ]
    members = {p["bioguide_id"]: p for p in positions}
    vote = {"vote_id": "h119-1-0002", "question": "Election of the Speaker", "result": "Johnson (LA)",
            "result_bioguide_id": "J1"}
    votes_by_party = {"R": {"Johnson (LA)": 2}, "D": {"Jeffries": 1}}
    assert vote_document(vote, positions, members)["speaker_election"] == {
        "result_label": "Johnson (R-LA-4)", "votes_by_party": votes_by_party}
    unmatched = vote_document({**vote, "result_bioguide_id": None}, positions, members)
    assert unmatched["speaker_election"] == {"result_label": None, "votes_by_party": votes_by_party}
    assert "speaker_election" not in vote_document({**vote, "question": "On Passage"}, positions, members)


def test_members_as_of_vote_lists_only_members_whose_party_or_seat_has_changed():
    def seat(chamber, state, district, party, caucus):
        return {"chamber": chamber, "state": state, "district": district, "party": party, "caucus_party": caucus}

    then = {
        "SAME": seat("house", "TX", 1, "R", "R"),
        "PARTY": seat("house", "CA", 3, "R", "R"),
        "CAUCUS": seat("house", "ME", 1, "I", "R"),
        "DISTRICT": seat("house", "CA", 9, "D", "D"),
        "CHAMBER": seat("house", "KY", 4, "R", "R"),
    }
    now = {
        **then,
        "PARTY": seat("house", "CA", 3, "I", "R"),
        "CAUCUS": seat("house", "ME", 1, "I", "D"),
        "DISTRICT": seat("house", "CA", 11, "D", "D"),
        "CHAMBER": seat("senate", "KY", None, "R", "R"),
    }
    positions = [{"bioguide_id": i, "position_raw": "Yea", **s} for i, s in then.items()]
    assert members_as_of_vote(positions, now) == {i: s for i, s in then.items() if i != "SAME"}


def test_meta_tracks_latest_roll_per_chamber_and_session():
    votes = [
        {"chamber": "house", "congress": 119, "session": 1, "roll_number": 362, "vote_date": dt.date(2025, 12, 18)},
        {"chamber": "house", "congress": 119, "session": 2, "roll_number": 5, "vote_date": dt.date(2026, 1, 7)},
        {"chamber": "senate", "congress": 119, "session": 1, "roll_number": 659, "vote_date": dt.date(2025, 12, 18)},
    ]
    meta = meta_document(votes, members=[{}, {}])
    assert meta["latest_roll_number"] == {"house": {"119": {"1": 362, "2": 5}}, "senate": {"119": {"1": 659}}}
    assert meta["latest_vote_date"] == dt.date(2026, 1, 7)
    assert meta["member_count"] == 2


def test_meta_keeps_each_congress_roll_numbers_apart():
    votes = [
        {"chamber": "house", "congress": 119, "session": 1, "roll_number": 362, "vote_date": dt.date(2025, 12, 18)},
        {"chamber": "house", "congress": 120, "session": 1, "roll_number": 4, "vote_date": dt.date(2027, 1, 7)},
    ]
    assert meta_document(votes, members=[])["latest_roll_number"] == {"house": {"119": {"1": 362}, "120": {"1": 4}}}


def test_votes_carry_measure_number_in_citation_form():
    assert with_measure_label({"chamber": "house", "measure_number": "H RES 1655"})["measure_label"] == "H.Res. 1655"
    assert with_measure_label({"chamber": "senate", "measure_number": "PN1129"})["measure_label"] == "PN1129"
    assert with_measure_label({"chamber": "house", "measure_number": None})["measure_label"] is None


def test_a_senate_amendment_vote_is_labeled_with_the_measure_it_amends():
    vote = {"chamber": "senate", "measure_number": None, "bill_type": "sconres", "bill_number": "7"}
    assert with_measure_label(vote)["measure_label"] == "S.Con.Res. 7"


def test_votes_carry_whether_the_bot_posts_them():
    passage = {"chamber": "house", "question": "On Passage", "measure_number": "H R 2102",
               "measure_title": "Major Richard Star Act", "result": "Passed", "yea_count": 392}
    rule = {**passage, "question": "On Agreeing to the Resolution", "measure_number": "H RES 1247",
            "measure_title": "Providing for consideration of the bill (H.R. 2102)"}
    assert with_bot_posts(passage)["bot_posts"] is True
    assert with_bot_posts(rule)["bot_posts"] is False


def test_summary_carries_the_version_it_describes():
    summary = {"summary_html": "<p>This bill&nbsp;allows X.</p>", "action_desc": "Introduced in House",
               "action_date": dt.date(2025, 2, 5), "version_code": "00"}
    assert summary_document(summary) == {
        "html": "<p>This bill allows X.</p>", "version": "Introduced in House",
        "version_date": dt.date(2025, 2, 5), "version_code": "00",
    }
    assert summary_document(None) is None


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
    con.execute("""create table floor_schedule (chamber varchar, item_id varchar, week_date date, filed_date date,
                   category varchar, category_order integer, item_order integer, question varchar,
                   measure_number varchar, bill_type varchar, bill_number varchar, title varchar,
                   amends varchar, congress_gov_url varchar, vote_id varchar, decided_date date,
                   decided_question varchar, decided_outcome varchar)""")
    con.execute("""create table senate_sessions (convene_time_et timestamp, adjourn_time_et timestamp,
                   next_convene_time_et timestamp, next_convene_pro_forma boolean)""")
    con.execute("""create table house_floor_days (legislative_day date, convene_time_et timestamp,
                   adjourned boolean, next_convene_time_et timestamp)""")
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
    con.close()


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


def test_run_writes_one_file_per_member_with_their_bills_newest_first(tmp_path):
    from yan.export.json_export import run

    warehouse = tmp_path / "warehouse.duckdb"
    _warehouse(warehouse, [
        ("A000001", "hr", "9", dt.date(2025, 3, 1)),
        ("A000001", "hr", "10", dt.date(2025, 3, 1)),
        ("A000001", "hres", "2", dt.date(2025, 5, 1)),
    ], sponsored_lists=["A000001"])
    out = tmp_path / "out"
    (out / "members").mkdir(parents=True)
    (out / "members" / "Z000009.json").write_text("{}")  # member no longer in the warehouse

    run(warehouse, out)

    a = json.loads((out / "members" / "A000001.json").read_text())
    assert [g["congress"] for g in a["sponsored"]] == [120]
    assert [b["measure_label"] for b in a["sponsored"][0]["bills"]] == ["H.Res. 2", "H.R. 10", "H.R. 9"]
    assert a["bio"] == {
        "edition": "CDIR-2026-02-20", "date_issued": "2026-02-20", "opening": "of Town, AL; born in Town, AL",
        "education": "B.A., Example College", "professional_history": "teacher", "military_service": None,
    }
    assert [(c["committee_id"], c["title"]) for c in a["committees"]] == [("HSXX", "Chair"), ("HSXX01", None)]
    assert json.loads((out / "members" / "B000002.json").read_text()) == {
        "bioguide_id": "B000002", "sponsored": None, "cosponsored": None, "bio": None, "committees": [],
        "votes_by_area": [], "agreement": [],
    }
    [committee] = json.loads((out / "committees.json").read_text())["committees"]
    assert committee["committee_id"] == "HSXX"
    assert committee["members"] == [{"bioguide_id": "A000001", "side": "majority", "rank": 1, "title": "Chair"}]
    assert [s["committee_id"] for s in committee["subcommittees"]] == ["HSXX01"]
    assert sorted(p.name for p in (out / "members").iterdir()) == ["A000001.json", "B000002.json"]
    assert json.loads((out / "meta.json").read_text())["has_sponsored_bills"] is True


def test_run_writes_a_member_votes_by_area_per_congress_newest_first_most_roll_calls_first(tmp_path):
    from yan.export.json_export import run

    warehouse = tmp_path / "warehouse.duckdb"
    _warehouse(warehouse, [])
    out = tmp_path / "out"
    run(warehouse, out)

    a = json.loads((out / "members" / "A000001.json").read_text())
    assert [(g["congress"], [x["area"] for x in g["areas"]]) for g in a["votes_by_area"]] == [
        (120, ["Nominations"]), (119, ["Health", "Rules for floor debate"])]
    assert a["votes_by_area"][1]["areas"][0] == {
        "area": "Health", "area_kind": "policy_area", "roll_calls": 5, "yes_votes": 4, "no_votes": 0,
        "present_votes": 0, "missed_votes": 1, "with_party_majority_pct": 100.0,
    }
    assert a["votes_by_area"][0]["areas"][0]["with_party_majority_pct"] is None


def test_member_agreement_lists_each_pair_under_both_senators_newest_congress_first():
    from yan.export.json_export import member_agreement

    counts = {"shared_roll_calls": 9, "both_voted": 8, "same_votes": 6, "different_votes": 2,
              "same_votes_pct": 75.0}
    rows = [
        {"congress": 119, "bioguide_id_a": "A1", "bioguide_id_b": "C3", **counts},
        {"congress": 119, "bioguide_id_a": "A1", "bioguide_id_b": "B2", **counts, "both_voted": 1},
        {"congress": 120, "bioguide_id_a": "A1", "bioguide_id_b": "C3", **counts},
    ]

    out = member_agreement(rows)

    assert [(g["congress"], [c["bioguide_id"] for c in g["colleagues"]]) for g in out["A1"]] == [
        (120, ["C3"]), (119, ["C3", "B2"])]
    assert out["C3"][1] == {"congress": 119, "colleagues": [{"bioguide_id": "A1", **counts}]}
    assert [g["congress"] for g in out["B2"]] == [119]


def test_run_writes_a_senator_agreement_with_each_colleague(tmp_path):
    from yan.export.json_export import run

    warehouse = tmp_path / "warehouse.duckdb"
    _warehouse(warehouse, [])
    out = tmp_path / "out"
    run(warehouse, out)

    a = json.loads((out / "members" / "A000001.json").read_text())
    assert [(g["congress"], [c["bioguide_id"] for c in g["colleagues"]]) for g in a["agreement"]] == [
        (120, ["C000003"]), (119, ["C000003", "D000004"])]
    assert a["agreement"][1]["colleagues"][0] == {
        "bioguide_id": "C000003", "shared_roll_calls": 900, "both_voted": 880, "same_votes": 850,
        "different_votes": 30, "same_votes_pct": 96.6,
    }
    assert a["agreement"][0]["colleagues"][0]["same_votes_pct"] is None


def test_run_groups_a_member_bills_by_congress_newest_first(tmp_path):
    from yan.export.json_export import run

    warehouse = tmp_path / "warehouse.duckdb"
    _warehouse(warehouse, [
        ("A000001", "119", "hr", "9", dt.date(2025, 3, 1)),
        ("A000001", "120", "hr", "9", dt.date(2027, 3, 1)),
    ], sponsored_lists=[("A000001", 119), ("A000001", 120)])
    out = tmp_path / "out"
    run(warehouse, out)

    a = json.loads((out / "members" / "A000001.json").read_text())
    assert [(g["congress"], [b["introduced_date"] for b in g["bills"]]) for g in a["sponsored"]] == [
        (120, ["2027-03-01"]), (119, ["2025-03-01"])]


def test_run_gives_each_member_stats_for_their_last_congress_and_every_congress(tmp_path):
    from yan.export.json_export import run

    warehouse = tmp_path / "warehouse.duckdb"
    _warehouse(warehouse, [])
    out = tmp_path / "out"
    run(warehouse, out)

    members = {m["bioguide_id"]: m for m in json.loads((out / "members.json").read_text())["members"]}
    a = members["A000001"]
    assert a["votes_cast"] == 1  # the 120th's, not the 119th's
    assert [(c["congress"], c["served_from"], c["votes_cast"]) for c in a["congresses"]] == [
        (120, "2027-01-03", 1), (119, "2025-01-03", 10)]
    assert members["B000002"]["votes_cast"] is None
    assert [c["congress"] for c in members["B000002"]["congresses"]] == [119]


def test_run_leaves_stats_null_when_the_last_congress_has_none(tmp_path):
    """A returning member before their chamber's first roll call of the new Congress:
    a row for their last Congress with no stats, or no row at all. Earlier Congresses keep theirs."""
    import duckdb

    from yan.export.json_export import run

    warehouse = tmp_path / "warehouse.duckdb"
    _warehouse(warehouse, [])
    con = duckdb.connect(str(warehouse))
    con.execute("update members set last_congress = 120 where bioguide_id = 'B000002'")
    con.execute("""insert into member_congresses values
                   ('A000001', 121, true, date '2029-01-03', date '2031-01-03', null)""")
    con.execute("update members set last_congress = 121 where bioguide_id = 'A000001'")
    con.close()
    out = tmp_path / "out"
    run(warehouse, out)

    members = {m["bioguide_id"]: m for m in json.loads((out / "members.json").read_text())["members"]}
    a, b = members["A000001"], members["B000002"]
    assert a["votes_cast"] is None
    assert [(c["congress"], c["votes_cast"]) for c in a["congresses"]] == [(121, None), (120, 1), (119, 10)]
    # No row for the last Congress at all: still exported, stats null.
    assert b["last_congress"] == 120 and b["votes_cast"] is None
    assert [c["congress"] for c in b["congresses"]] == [119]


def test_run_writes_each_vote_with_its_measures_path(tmp_path):
    from yan.export.json_export import run

    warehouse = tmp_path / "warehouse.duckdb"
    _warehouse(warehouse, [])
    out = tmp_path / "out"
    run(warehouse, out)

    doc = json.loads((out / "votes" / "h119-1-0001.json").read_text())
    # The fixture's member now holds TX-2.
    assert doc["members_as_of_vote"] == {
        "A000001": {"chamber": "house", "state": "TX", "district": 1, "party": "R", "caucus_party": "R"}}
    path = doc["path"]
    assert path["track"] == "law"
    passed = next(s for s in path["steps"] if s["key"] == "passed_house")
    assert passed == {"key": "passed_house", "label": "Passed House", "date": "2025-01-03", "status": "done",
                      "anchor": "first-chamber", "current": True}


def test_run_keeps_the_floor_schedule_name_after_its_week_drops_off(tmp_path):
    import duckdb

    from yan.export.json_export import run

    warehouse = tmp_path / "warehouse.duckdb"
    _warehouse(warehouse, [])
    con = duckdb.connect(str(warehouse))
    con.execute("""insert into floor_schedule (chamber, item_id, week_date, measure_number, bill_type, bill_number,
                   title, vote_id)
                   values ('house', 'h-1', date '2025-01-03', 'Senate Amendment to H.R. 1', 'hr', '1',
                           'Renamed  Act of 2025', 'h119-1-0001')""")
    con.close()
    out = tmp_path / "out"
    vote_file = out / "votes" / "h119-1-0001.json"

    run(warehouse, out)
    listed = {"measure": "Senate amendment to H.R. 1", "title": "Renamed Act of 2025", "week_date": "2025-01-03"}
    assert json.loads(vote_file.read_text())["floor_schedule_name"] == listed

    con = duckdb.connect(str(warehouse))
    con.execute("delete from floor_schedule")
    con.close()
    run(warehouse, out)
    assert json.loads(vote_file.read_text())["floor_schedule_name"] == listed


def _schedule_item(measure_number, title, vote_id="v1", chamber="house", week="2026-11-30"):
    return {"chamber": chamber, "measure_number": measure_number, "bill_type": "hr", "bill_number": "2347",
            "title": title, "vote_id": vote_id, "week_date": week}


def test_schedule_names_only_an_amendment_between_the_houses_renamed():
    from yan.export.json_export import schedule_names

    votes = {"v1": {"measure_title": "Survivor Justice Tax Prevention Act"}}
    renamed = _schedule_item("Senate amendment to H.R. 2347", "Bipartisan American Affordability and Jobs Act of 2026")
    assert schedule_names([renamed, {**renamed, "title": "Later", "week_date": "2026-12-07"}], votes) == {
        "v1": {"measure": "Senate amendment to H.R. 2347",
               "title": "Bipartisan American Affordability and Jobs Act of 2026", "week_date": "2026-11-30"}}
    # Not an amendment between the houses, the same name in another form, no vote, or the Senate.
    for item in (
        _schedule_item("H.R. 2347", "Bipartisan American Affordability and Jobs Act of 2026"),
        _schedule_item("Senate amendment to H.R. 2347", "Survivor Justice Tax Prevention Act of 2026, as amended"),
        _schedule_item("Senate amendment to H.R. 2347", "survivor  justice tax prevention act"),
        _schedule_item("Senate amendment to H.R. 2347", "Other", vote_id=None),
        _schedule_item("Senate amendment to H.R. 2347", "Other", chamber="senate"),
        _schedule_item("Senate amendment to H.R. 2347", None),
    ):
        assert schedule_names([item], votes) == {}, item


def _senate_action(bill_type, bill_number, day, kind="passed", method="unanimous_consent", source="floor_log",
                   title="A title"):
    return {"action_id": f"119-{bill_type}-{bill_number}:{day}:{kind}", "congress": 119, "bill_type": bill_type,
            "bill_number": bill_number, "action_date": dt.date.fromisoformat(day), "kind": kind,
            "method": method, "action_text": "Passed Senate without amendment by Unanimous Consent.",
            "title": title, "source": source,
            "congress_gov_url": f"https://www.congress.gov/bill/119th-congress/x/{bill_number}"}


def test_run_gives_an_untitled_vote_the_amendment_track_from_the_bill_title(tmp_path):
    # A Senate amendment vote has no measure title; the joint resolution's own title
    # says it proposes a constitutional amendment.
    import duckdb

    from yan.export.json_export import run

    warehouse = tmp_path / "warehouse.duckdb"
    _warehouse(warehouse, [])
    con = duckdb.connect(str(warehouse))
    con.execute("update votes set bill_type = 'sjres', bill_number = '4', measure_title = null")
    con.execute("insert into bills values (119, 'sjres', '4', "
                "'Proposing an amendment to the Constitution of the United States relative to a title.')")
    con.close()
    out = tmp_path / "out"
    out.mkdir()
    run(warehouse, out)

    assert json.loads((out / "votes" / "h119-1-0001.json").read_text())["path"]["track"] == "amendment"


def test_run_logs_senate_actions_without_a_roll_call_and_marks_the_vote_path(tmp_path):
    import duckdb

    from yan.export.json_export import run

    warehouse = tmp_path / "warehouse.duckdb"
    _warehouse(warehouse, [])
    con = duckdb.connect(str(warehouse))
    for a in (_senate_action("hr", "1", "2025-01-06"), _senate_action("s", "9", "2025-01-06", method="voice_vote"),
              # Congress.gov only: on the vote path, not in the log
              _senate_action("hr", "1", "2025-01-02", kind="agreed_to", source="congress_gov")):
        con.execute("insert into senate_floor_actions values (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                    [a["action_id"], "x", a["congress"], a["bill_type"], a["bill_number"], a["action_date"],
                     a["kind"], a["method"], a["action_text"], a["title"], a["source"], a["congress_gov_url"]])
    con.execute("insert into senate_floor_log_days values (date '2025-01-06')")
    con.close()
    out = tmp_path / "out"
    out.mkdir()
    # Logged by an earlier export, on a day the floor log on hand no longer covers: kept.
    earlier = {**_senate_action("s", "5", "2024-12-20"), "action_date": "2024-12-20"}
    (out / "senate_floor_actions.json").write_text(json.dumps({"actions": [earlier]}))
    run(warehouse, out)

    actions = json.loads((out / "senate_floor_actions.json").read_text())["actions"]
    assert [a["action_id"] for a in actions] == [
        "119-hr-1:2025-01-06:passed", "119-s-9:2025-01-06:passed", "119-s-5:2024-12-20:passed"]
    assert actions[0] == {
        "action_id": "119-hr-1:2025-01-06:passed", "action_date": "2025-01-06", "congress": 119,
        "bill_type": "hr", "bill_number": "1", "measure_label": "H.R. 1", "title": "A title", "kind": "passed",
        "method": "unanimous_consent", "action_text": "Passed Senate without amendment by Unanimous Consent.",
        "congress_gov_url": "https://www.congress.gov/bill/119th-congress/x/1",
        "floor_log_url": "https://www.senate.gov/legislative/LIS/floor_activity/01_06_2025_Senate_Floor.xml",
        "vote_id": "h119-1-0001"}
    assert actions[1]["vote_id"] is None
    path = json.loads((out / "votes" / "h119-1-0001.json").read_text())["path"]
    passed = next(s for s in path["steps"] if s["key"] == "passed_senate")
    assert (passed["date"], passed["method"]) == ("2025-01-06", "unanimous_consent")


def test_run_logs_voice_vote_confirmations_per_day(tmp_path):
    import duckdb

    from yan.export.json_export import run

    warehouse = tmp_path / "warehouse.duckdb"
    _warehouse(warehouse, [])
    con = duckdb.connect(str(warehouse))
    con.execute("""insert into senate_voice_confirmations values
                   ('pn975:2025-01-06', 119, date '2025-01-06', 'PN975', '183 nominations in the Army', 183, true),
                   ('pn1135:2025-01-06', 119, date '2025-01-06', 'PN1135', 'A, in the Army', 1, true),
                   ('pn1255-6:2025-01-06', 119, date '2025-01-06', 'PN1255-6', 'B, to be Ambassador', 1, false)""")
    con.execute("insert into senate_floor_log_days values (date '2025-01-06'), (date '2025-01-07')")
    con.close()
    out = tmp_path / "out"
    out.mkdir()
    # Logged by an earlier export: Dec. 20 is kept, as the floor log on hand no longer covers
    # it; Jan. 7 is covered and now lists none, so it's dropped.
    earlier = {"date": "2024-12-20", "congress": 118, "nominations": 2, "nominees": 2, "military_nominations": 0,
               "military_nominees": 0, "floor_log_url": "https://www.senate.gov/x"}
    (out / "senate_voice_confirmations.json").write_text(json.dumps(
        {"days": [{**earlier, "date": "2025-01-07"}, earlier]}))
    run(warehouse, out)

    assert json.loads((out / "senate_voice_confirmations.json").read_text())["days"] == [
        {"date": "2025-01-06", "congress": 119, "nominations": 3, "nominees": 185, "military_nominations": 2,
         "military_nominees": 184,
         "floor_log_url": "https://www.senate.gov/legislative/LIS/floor_activity/01_06_2025_Senate_Floor.xml"},
        earlier,
    ]


def test_run_writes_laws_and_vetoes_with_the_measures_latest_vote(tmp_path):
    from yan.export.json_export import run

    warehouse = tmp_path / "warehouse.duckdb"
    _warehouse(warehouse, [])
    out = tmp_path / "out"
    run(warehouse, out)

    assert json.loads((out / "laws_and_vetoes.json").read_text())["outcomes"] == [{
        "outcome_id": "119-hr-1:became_law", "outcome": "became_law", "outcome_date": "2025-02-01",
        "congress": 119, "bill_type": "hr", "bill_number": "1", "measure_label": "H.R. 1", "title": "An Act",
        "law_type": "public", "law_number": "119-3", "over_veto": False,
        "congress_gov_url": "https://www.congress.gov/bill/119th-congress/house-bill/1", "vote_id": "h119-1-0001",
    }]


def test_run_writes_measures_awaiting_the_president_with_their_deadline(tmp_path):
    from yan.export.json_export import run

    warehouse = tmp_path / "warehouse.duckdb"
    _warehouse(warehouse, [])
    out = tmp_path / "out"
    run(warehouse, out)

    assert json.loads((out / "laws_and_vetoes.json").read_text())["awaiting"] == [{
        "bill_id": "119-hr-1", "congress": 119, "bill_type": "hr", "bill_number": "1", "measure_label": "H.R. 1",
        "presented_date": "2025-02-03", "deadline_date": "2025-02-14", "title": "An Act",
        "congress_gov_url": "https://www.congress.gov/bill/119th-congress/house-bill/1", "vote_id": "h119-1-0001",
    }]


def test_run_writes_the_bill_funnel_newest_congress_first(tmp_path):
    from yan.export.json_export import run

    warehouse = tmp_path / "warehouse.duckdb"
    _warehouse(warehouse, [])
    out = tmp_path / "out"
    run(warehouse, out)

    doc = json.loads((out / "bill_funnel.json").read_text())
    assert (doc["newest_congress"], doc["as_of_date"], doc["days_into_term"]) == (119, "2026-12-03", 700)
    assert [s["funnel_id"] for s in doc["stages"]] == [
        "119-bills:introduced", "119-bills:became_law", "118-bills:introduced"]
    assert doc["stages"][2] == {
        "funnel_id": "118-bills:introduced", "congress": 118, "measure_group": "bills", "stage": "introduced",
        "stage_order": 1, "measures": 100, "measures_at_same_point": 60, "term_start_date": "2023-01-03",
        "same_point_date": "2024-12-03",
    }


def test_the_exported_bill_funnel_passes_the_data_artifact_check(tmp_path):
    from yan.export.json_export import run

    script = Path(__file__).resolve().parent.parent / "scripts" / "check_data_artifact.py"
    spec = importlib.util.spec_from_file_location("check_data_artifact", script)
    cda = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(cda)

    warehouse = tmp_path / "warehouse.duckdb"
    _warehouse(warehouse, [])
    out = tmp_path / "out"
    run(warehouse, out)

    assert cda.check_bill_funnel(out / "bill_funnel.json") == []


def test_run_writes_policy_area_introduced_most_introduced_first_unassigned_last(tmp_path):
    from yan.export.json_export import run

    warehouse = tmp_path / "warehouse.duckdb"
    _warehouse(warehouse, [])
    out = tmp_path / "out"
    run(warehouse, out)

    doc = json.loads((out / "policy_area_introduced.json").read_text())
    assert doc == {"congresses": [{
        "congress": 119, "as_of_date": "2026-12-20", "introduced": 80, "with_roll_call": 5,
        # 6.25 rounds half up.
        "with_roll_call_pct": 6.3,
        "areas": [
            {"area": "Health", "area_kind": "policy_area", "introduced": 20, "with_roll_call": 1,
             "with_roll_call_pct": 5.0},
            {"area": "Congress", "area_kind": "policy_area", "introduced": 10, "with_roll_call": 4,
             "with_roll_call_pct": 40.0},
            {"area": "Not yet assigned", "area_kind": "unassigned", "introduced": 50, "with_roll_call": 0,
             "with_roll_call_pct": 0.0},
        ],
    }]}


def test_policy_area_introduced_document_groups_each_congress_newest_first():
    from yan.export.json_export import policy_area_introduced_document

    assert policy_area_introduced_document([]) == {"congresses": []}
    rows = [{"congress": c, "area": "Health", "area_kind": "policy_area", "introduced": n, "with_roll_call": 1,
             "with_roll_call_pct": 0.0, "as_of_date": d}
            for c, n, d in ((120, 4, "2027-01-09"), (119, 10, "2026-12-20"))]
    doc = policy_area_introduced_document(rows)
    assert [(c["congress"], c["as_of_date"], c["introduced"], c["with_roll_call_pct"]) for c in doc["congresses"]] == [
        (120, "2027-01-09", 4, 25.0), (119, "2026-12-20", 10, 10.0)]


def test_bill_funnel_document_is_null_with_no_stages_before_the_first_download():
    from yan.export.json_export import bill_funnel_document

    assert bill_funnel_document([]) == {
        "newest_congress": None, "as_of_date": None, "days_into_term": None, "stages": []}


def test_run_writes_trends_newest_congress_first_then_by_chamber_and_month(tmp_path):
    from yan.export.json_export import run

    warehouse = tmp_path / "warehouse.duckdb"
    _warehouse(warehouse, [])
    out = tmp_path / "out"
    run(warehouse, out)

    doc = json.loads((out / "trends.json").read_text())
    assert list(doc) == ["months"]
    assert [(m["congress"], m["chamber"], m["month"]) for m in doc["months"]] == [
        (119, "house", "2026-03-01"), (119, "house", "2026-04-01"), (119, "senate", "2026-03-01"),
        (118, "house", "2024-12-01")]
    assert doc["months"][2] == {
        "congress": 119, "chamber": "senate", "month": "2026-03-01", "roll_calls": 10,
        "both_majorities_votes": 9, "majorities_opposed_votes": 6, "majorities_agreed_votes": 3,
        "member_positions": 1000, "not_voting_positions": 30, "margin_votes": 9, "margin_1_votes": 1,
        "margin_2_5_votes": 5, "margin_6_10_votes": 2, "margin_11_25_votes": 1, "margin_over_25_votes": 0,
    }


def test_the_exported_trends_pass_the_data_artifact_check(tmp_path):
    from yan.export.json_export import run

    script = Path(__file__).resolve().parent.parent / "scripts" / "check_data_artifact.py"
    spec = importlib.util.spec_from_file_location("check_data_artifact", script)
    cda = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(cda)

    warehouse = tmp_path / "warehouse.duckdb"
    _warehouse(warehouse, [])
    out = tmp_path / "out"
    run(warehouse, out)

    assert cda.check_trends(out / "trends.json") == []


def _awaiting(bill_type, bill_number, deadline, title=None):
    return {"bill_id": f"119-{bill_type}-{bill_number}", "congress": 119, "bill_type": bill_type,
            "bill_number": bill_number, "presented_date": dt.date(2026, 12, 1),
            "deadline_date": dt.date.fromisoformat(deadline), "title": title, "congress_gov_url": None}


def test_awaiting_document_orders_soonest_deadline_first_then_by_measure():
    from yan.export.json_export import awaiting_document

    docs = awaiting_document([
        _awaiting("hjres", "2", "2026-12-12"), _awaiting("s", "10", "2026-12-12"),
        _awaiting("hr", "9", "2026-12-14"), _awaiting("hr", "20", "2026-12-12", title="An Act\nto provide"),
        _awaiting("s", "9", "2026-12-12"),
    ], {(119, "hr", "20"): "h119-2-0300"})
    assert [(d["measure_label"], d["deadline_date"]) for d in docs] == [
        ("H.R. 20", "2026-12-12"), ("S. 9", "2026-12-12"), ("S. 10", "2026-12-12"),
        ("H.J.Res. 2", "2026-12-12"), ("H.R. 9", "2026-12-14")]
    assert [d["vote_id"] for d in docs] == ["h119-2-0300", None, None, None, None]
    assert docs[0]["title"] == "An Act to provide"
    assert docs[0]["presented_date"] == "2026-12-01"


def test_run_writes_supreme_court_arguments_earliest_first_without_unnamed_cases(tmp_path):
    from yan.export.json_export import run

    warehouse = tmp_path / "warehouse.duckdb"
    _warehouse(warehouse, [])
    out = tmp_path / "out"
    run(warehouse, out)

    arguments = json.loads((out / "supreme_court_arguments.json").read_text())["arguments"]
    assert [a["docket"] for a in arguments] == ["25-1", "25-2"]
    assert arguments[0] == {
        "docket": "25-1", "case_name": "A v. B", "case_name_source": "argument_list", "argument_date": "2026-12-01",
        "is_argued": True, "term": 2026, "lower_court": None, "docket_url": "https://www.supremecourt.gov/d/25-1",
        "question_presented_url": "https://www.supremecourt.gov/qp/25-00001qp.pdf",
        "transcript_url": "https://www.supremecourt.gov/t/25-1.pdf", "audio_url": None, "argued_with": [],
    }
    assert arguments[1]["argued_with"] == ["25-1"]


def _outcome(bill_type, bill_number, day, outcome="became_law"):
    return {"outcome_id": f"119-{bill_type}-{bill_number}:{outcome}", "outcome": outcome,
            "outcome_date": dt.date.fromisoformat(day), "congress": 119, "bill_type": bill_type,
            "bill_number": bill_number, "title": None, "law_type": None, "law_number": None, "over_veto": False,
            "congress_gov_url": None}


def test_laws_document_orders_newest_first_then_laws_before_vetoes_then_by_measure():
    from yan.export.json_export import laws_document

    docs = laws_document([
        _outcome("hjres", "2", "2026-12-01", "vetoed"), _outcome("s", "10", "2026-12-01"),
        _outcome("hr", "9", "2026-11-01", "pocket_vetoed"), _outcome("s", "9", "2026-12-01"),
        _outcome("hr", "20", "2026-12-01"), _outcome("hr", "9", "2026-12-02"),
    ], {(119, "hr", "20"): "h119-2-0300"})
    assert [(d["measure_label"], d["outcome"], d["outcome_date"]) for d in docs] == [
        ("H.R. 9", "became_law", "2026-12-02"), ("H.R. 20", "became_law", "2026-12-01"),
        ("S. 9", "became_law", "2026-12-01"), ("S. 10", "became_law", "2026-12-01"),
        ("H.J.Res. 2", "vetoed", "2026-12-01"), ("H.R. 9", "pocket_vetoed", "2026-11-01")]
    assert [d["vote_id"] for d in docs] == [None, "h119-2-0300", None, None, None, None]


def test_titles_with_line_breaks_are_exported_on_one_line():
    from yan.export.json_export import laws_document, one_line, senate_action_entry

    assert one_line("A bill\nto do\r\n\u2028things") == "A bill to do things"
    assert one_line("Two  spaces stay") == "Two  spaces stay"
    assert one_line(None) is None
    assert one_line("") == ""
    assert one_line("a\x00b\x7fc\x85d\u202ee\u2066f") == "a b c d e f"
    entry = senate_action_entry(_senate_action("s", "1", "2026-12-01", title="To amend\nthe Act"), {})
    assert entry["title"] == "To amend the Act"
    assert senate_action_entry({**_senate_action("s", "1", "2026-12-01"), "action_text": "Passed\u202e."},
                               {})["action_text"] == "Passed ."
    outcome = {**_outcome("hr", "9", "2026-12-01"), "title": "An Act\nto provide"}
    assert laws_document([outcome], {})[0]["title"] == "An Act to provide"


def test_merge_senate_actions_replaces_logged_entries_on_days_the_floor_log_covers():
    from yan.export.json_export import merge_senate_actions, senate_action_entry

    logged = [senate_action_entry(_senate_action("s", "1", "2026-12-01"), {}),
              senate_action_entry(_senate_action("s", "2", "2026-11-01"), {})]
    # The Dec. 1 log no longer lists S. 1 (corrected): dropped. Nov. 1 is out of the window: kept.
    merged = merge_senate_actions(logged, [_senate_action("s", "3", "2026-12-01")], {"2026-12-01"},
                                  {(119, "s", "2"): "s119-2-0100"})
    assert [(e["bill_number"], e["vote_id"]) for e in merged] == [("3", None), ("2", "s119-2-0100")]


def test_merge_senate_actions_orders_newest_day_first_then_bills_before_resolutions():
    from yan.export.json_export import merge_senate_actions

    merged = merge_senate_actions(
        [], [_senate_action("sres", "5", "2026-12-01", kind="agreed_to")]
        + [_senate_action("s", n, "2026-12-01") for n in ("10", "9")]
        + [_senate_action("hr", "4", "2026-12-01"), _senate_action("sres", "1", "2026-12-02", kind="agreed_to")],
        {"2026-12-01", "2026-12-02"}, {})
    assert [e["measure_label"] for e in merged] == ["S.Res. 1", "H.R. 4", "S. 9", "S. 10", "S.Res. 5"]


def test_senate_passages_take_the_latest_passage_and_skip_concurrences():
    from yan.export.json_export import senate_passages

    passages = senate_passages(
        [_senate_action("hr", "1", "2026-03-01", method="voice_vote"),
         _senate_action("hr", "1", "2026-11-01", kind="concurred")],
        [{**_senate_action("hr", "1", "2026-06-01"), "action_date": "2026-06-01"}])
    assert passages == {(119, "hr", "1"): {"date": "2026-06-01", "method": "unanimous_consent", "unamended": True}}
    amended = {**_senate_action("hr", "2", "2026-06-01"), "action_text": "Passed Senate with an amendment by Voice Vote."}
    assert senate_passages([amended], [])[(119, "hr", "2")]["unamended"] is False
    joint = {**_senate_action("hjres", "3", "2026-06-01"), "action_text": "Joint resolution passed Senate without amendment by Voice Vote."}
    assert senate_passages([joint], [])[(119, "hjres", "3")]["unamended"] is True


def test_run_writes_nothing_when_a_past_congress_vote_is_missing(tmp_path):
    import pytest

    from yan.export.json_export import run

    warehouse = tmp_path / "warehouse.duckdb"
    _warehouse(warehouse, [])
    out = tmp_path / "out"
    out.mkdir()
    before = json.dumps({"congress": 118, "votes": [{"vote_id": "h118-2-0500", "congress": 118}]})
    (out / "votes.json").write_text(before)

    with pytest.raises(RuntimeError, match="h118-2-0500"):
        run(warehouse, out)
    assert [p.name for p in out.iterdir()] == ["votes.json"]
    assert (out / "votes.json").read_text() == before


def test_run_writes_cosponsored_bills_and_null_until_a_list_is_fetched(tmp_path):
    from yan.export.json_export import run

    warehouse = tmp_path / "warehouse.duckdb"
    _warehouse(warehouse, [],
               cosponsored_rows=[("A000001", "s", "7", dt.date(2025, 2, 1)),
                                 ("A000001", "sres", "3", dt.date(2025, 4, 1))],
               cosponsored_lists=["A000001"])
    out = tmp_path / "out"
    run(warehouse, out)

    a = json.loads((out / "members" / "A000001.json").read_text())
    assert [b["measure_label"] for b in a["cosponsored"][0]["bills"]] == ["S.Res. 3", "S. 7"]
    # B000002's list hasn't been fetched yet: null, not an empty list.
    assert json.loads((out / "members" / "B000002.json").read_text())["cosponsored"] is None


def test_run_writes_each_cosponsored_bills_sponsor(tmp_path):
    import duckdb
    from yan.export.json_export import run

    warehouse = tmp_path / "warehouse.duckdb"
    _warehouse(warehouse, [],
               cosponsored_rows=[("A000001", "s", "7", dt.date(2025, 2, 1)),
                                 ("A000001", "sres", "3", dt.date(2025, 4, 1))],
               cosponsored_lists=["A000001"])
    con = duckdb.connect(str(warehouse))
    con.execute("update cosponsored_bills set sponsor_bioguide_id = 'B000002' where bill_type = 's'")
    con.close()
    out = tmp_path / "out"
    run(warehouse, out)

    bills = json.loads((out / "members" / "A000001.json").read_text())["cosponsored"][0]["bills"]
    # A bill whose sponsor isn't known yet exports null.
    assert {b["measure_label"]: b["sponsor_bioguide_id"] for b in bills} == {"S.Res. 3": None, "S. 7": "B000002"}


def test_run_writes_the_date_a_member_cosponsored_each_bill(tmp_path):
    import duckdb
    from yan.export.json_export import run

    warehouse = tmp_path / "warehouse.duckdb"
    _warehouse(warehouse, [("A000001", "hr", "5", dt.date(2025, 1, 9))],
               cosponsored_rows=[("A000001", "s", "7", dt.date(2025, 2, 1)),
                                 ("A000001", "sres", "3", dt.date(2025, 4, 1))],
               cosponsored_lists=["A000001"], sponsored_lists=["A000001"])
    con = duckdb.connect(str(warehouse))
    con.execute("update cosponsored_bills set cosponsored_date = date '2025-03-04' where bill_type = 's'")
    con.close()
    out = tmp_path / "out"
    run(warehouse, out)

    doc = json.loads((out / "members" / "A000001.json").read_text())
    # Null until the weekly bulk data lists it; a sponsored list has no such field.
    assert {b["measure_label"]: b["cosponsored_date"] for b in doc["cosponsored"][0]["bills"]} == {
        "S.Res. 3": None, "S. 7": "2025-03-04"}
    assert "cosponsored_date" not in doc["sponsored"][0]["bills"][0]


def test_run_writes_an_empty_cosponsored_list_once_fetched(tmp_path):
    from yan.export.json_export import run

    warehouse = tmp_path / "warehouse.duckdb"
    _warehouse(warehouse, [], cosponsored_lists=["B000002"])
    run(warehouse, tmp_path / "out")
    assert json.loads((tmp_path / "out" / "members" / "B000002.json").read_text())["cosponsored"] == [
        {"congress": 120, "bills": []}]


def test_run_writes_an_empty_sponsored_list_once_fetched(tmp_path):
    from yan.export.json_export import run

    warehouse = tmp_path / "warehouse.duckdb"
    _warehouse(warehouse, [], sponsored_lists=["B000002"])
    run(warehouse, tmp_path / "out")
    # B000002's list was fetched and is empty; A000001's wasn't (a failed fetch): null.
    assert json.loads((tmp_path / "out" / "members" / "B000002.json").read_text())["sponsored"] == [
        {"congress": 120, "bills": []}]
    assert json.loads((tmp_path / "out" / "members" / "A000001.json").read_text())["sponsored"] is None
    # A fetched list counts even with no bills on it, so the section shows "none".
    assert json.loads((tmp_path / "out" / "meta.json").read_text())["has_sponsored_bills"] is True


def test_run_flags_missing_sponsored_lists(tmp_path):
    from yan.export.json_export import run

    warehouse = tmp_path / "warehouse.duckdb"
    _warehouse(warehouse, [])
    run(warehouse, tmp_path / "out")
    assert json.loads((tmp_path / "out" / "meta.json").read_text())["has_sponsored_bills"] is False


def test_run_writes_the_floor_schedule_in_numeric_order(tmp_path):
    import duckdb

    from yan.export.json_export import run

    warehouse = tmp_path / "warehouse.duckdb"
    _warehouse(warehouse, [])
    con = duckdb.connect(str(warehouse))
    for measure in ("PN1272-13", "PN1272-3", "H.R. 2347"):
        con.execute("""insert into floor_schedule (chamber, item_id, filed_date, question, measure_number, title)
                       values ('senate', 's-' || ?, date '2026-11-11', 'On the Cloture Motion', ?, 'T')""",
                    [measure, measure])
    con.execute("""insert into floor_schedule (chamber, item_id, filed_date, question, measure_number, title, amends)
                   values ('senate', 's-none', date '2026-11-11', 'On the Cloture Motion', null, 'T', 'H.R. 2347')""")
    con.execute("""insert into floor_schedule (chamber, item_id, week_date, measure_number, title, decided_date,
                   decided_question, decided_outcome)
                   values ('house', 'h-1', date '2026-11-09', 'H.R. 5', 'T', date '2026-11-10', 'On passage',
                           'Passed by voice vote')""")
    con.execute("insert into senate_sessions values ('2026-11-12 12:00', '2026-11-12 16:52', '2026-11-16 15:00', false)")
    con.execute("insert into house_floor_days values ('2026-11-17', '2026-11-17 12:00:04', false, null)")
    con.close()

    run(warehouse, tmp_path / "out")

    doc = json.loads((tmp_path / "out" / "floor_schedule.json").read_text())
    # An item with no number sorts last.
    assert [i["measure_label"] for i in doc["items"]] == [
        "H.R. 5", "H.R. 2347", "PN1272-3", "PN1272-13", "Amendment to H.R. 2347",
    ]
    decided = [(i["decided_date"], i["decided_question"], i["decided_outcome"]) for i in doc["items"]]
    assert decided == [("2026-11-10", "On passage", "Passed by voice vote")] + [(None, None, None)] * 4
    assert doc["senate_next_convene_et"] == "2026-11-16T15:00:00"
    assert doc["floor_status"] == {
        "house": {"convened_at": "2026-11-17T12:00:04-05:00", "next_convene_at": None, "next_convene_pro_forma": None},
        "senate": {"convened_at": None, "next_convene_at": "2026-11-16T15:00:00-05:00", "next_convene_pro_forma": False},
    }


def test_floor_schedule_labels_items_and_takes_the_latest_next_convene():
    items = [
        {"measure_number": "H. Res. 1650", "bill_type": "hres", "bill_number": "1650", "amends": None},
        {"measure_number": "PN1272-3", "bill_type": None, "bill_number": None, "amends": None},
        {"measure_number": "S.Amdt. 6883", "bill_type": None, "bill_number": None, "amends": "H.R. 2347"},
        {"measure_number": "H. Res. ___", "bill_type": None, "bill_number": None, "amends": None},
        {"measure_number": "Senate Amendment to H.R.1520", "bill_type": "hr", "bill_number": "1520", "amends": None},
        {"measure_number": "House amendment to the Senate amendment to S. 5", "bill_type": "s", "bill_number": "5",
         "amends": None},
    ]
    sessions = [
        {"next_convene_time_et": dt.datetime(2026, 11, 12, 12)},
        {"next_convene_time_et": dt.datetime(2026, 11, 16, 15)},
    ]
    doc = floor_schedule_document(items, sessions, [])
    assert [i["measure_label"] for i in doc["items"]] == [
        "H.Res. 1650", "PN1272-3", "S.Amdt. 6883 to H.R. 2347", "H. Res. ___",
        "Senate amendment to H.R. 1520", "House amendment to the Senate amendment to S. 5",
    ]
    assert doc["senate_next_convene_et"] == dt.datetime(2026, 11, 16, 15)
    assert floor_schedule_document([], [], [])["senate_next_convene_et"] is None


def test_floor_schedule_item_with_no_measure_number():
    items = [
        {"measure_number": None, "bill_type": None, "bill_number": None, "amends": None},
        {"measure_number": None, "bill_type": None, "bill_number": None, "amends": "H.R. 2347"},
        {"measure_number": "", "bill_type": None, "bill_number": None, "amends": None},
        {"measure_number": "", "bill_type": None, "bill_number": None, "amends": "H.R. 2347"},
    ]
    doc = floor_schedule_document(items, [], [])
    assert [i["measure_label"] for i in doc["items"]] == [
        None, "Amendment to H.R. 2347", None, "Amendment to H.R. 2347",
    ]


def test_floor_status_is_in_session_until_adjourned_then_the_next_convening():
    convened = {"convene_time_et": dt.datetime(2026, 11, 16, 15), "adjourn_time_et": None,
                "next_convene_time_et": None, "next_convene_pro_forma": None}
    adjourned = {"convene_time_et": dt.datetime(2026, 11, 16, 15), "adjourn_time_et": dt.datetime(2026, 11, 16, 19, 2),
                 "next_convene_time_et": dt.datetime(2026, 11, 17, 10), "next_convene_pro_forma": True}
    house_in = {"convene_time_et": dt.datetime(2026, 11, 17, 12), "adjourned": False,
                "next_convene_time_et": None}
    house_out = {"convene_time_et": dt.datetime(2026, 11, 13, 10), "adjourned": True,
                 "next_convene_time_et": dt.datetime(2026, 11, 17, 12)}

    status = floor_schedule_document([], [convened], [house_in])["floor_status"]
    assert status["senate"]["convened_at"] == dt.datetime(2026, 11, 16, 15, tzinfo=EASTERN)
    assert status["senate"]["next_convene_at"] is None
    assert status["house"]["convened_at"] == dt.datetime(2026, 11, 17, 12, tzinfo=EASTERN)
    assert status["house"]["next_convene_at"] is None

    status = floor_schedule_document([], [adjourned], [house_out])["floor_status"]
    assert status["senate"] == {"convened_at": None, "next_convene_at": dt.datetime(2026, 11, 17, 10, tzinfo=EASTERN),
                                "next_convene_pro_forma": True}
    assert status["house"] == {"convened_at": None, "next_convene_at": dt.datetime(2026, 11, 17, 12, tzinfo=EASTERN),
                               "next_convene_pro_forma": None}

    # A session under way that the row before flagged as pro forma isn't listed as convened.
    status = floor_schedule_document([], [adjourned, convened], [])["floor_status"]
    assert status["senate"]["convened_at"] is None
    not_pro_forma = {**adjourned, "next_convene_pro_forma": False}
    status = floor_schedule_document([], [not_pro_forma, convened], [])["floor_status"]
    assert status["senate"]["convened_at"] == dt.datetime(2026, 11, 16, 15, tzinfo=EASTERN)

    # Before any data.
    empty = {"convened_at": None, "next_convene_at": None, "next_convene_pro_forma": None}
    assert floor_schedule_document([], [], [])["floor_status"] == {"house": empty, "senate": empty}


def test_floor_status_times_carry_the_eastern_offset_in_summer_too():
    sessions = [{"convene_time_et": dt.datetime(2026, 7, 1, 10), "adjourn_time_et": dt.datetime(2026, 7, 1, 18),
                 "next_convene_time_et": dt.datetime(2026, 7, 2, 10), "next_convene_pro_forma": False}]
    doc = json.loads(dumps(floor_schedule_document([], sessions, [])))
    assert doc["floor_status"]["senate"]["next_convene_at"] == "2026-07-02T10:00:00-04:00"


def test_run_writes_no_committees_when_none_are_staged(tmp_path):
    from yan.export.json_export import run

    warehouse = tmp_path / "warehouse.duckdb"
    _warehouse(warehouse, [], committees=False)
    out = tmp_path / "out"
    run(warehouse, out)

    assert json.loads((out / "committees.json").read_text()) == {"committees": []}
    assert json.loads((out / "members" / "A000001.json").read_text())["committees"] == []
    assert json.loads((out / "closed_meetings.json").read_text()) == {"meetings": []}
    assert json.loads((out / "hearings.json").read_text()) == {"hearings": []}
    assert json.loads((out / "open_meetings.json").read_text()) == {"meetings": []}


def test_run_writes_open_hearings_this_congress_earliest_first_with_witnesses_and_video(tmp_path):
    from yan.export.json_export import run

    warehouse = tmp_path / "warehouse.duckdb"
    _warehouse(warehouse, [])
    out = tmp_path / "out"
    run(warehouse, out)

    hearings = json.loads((out / "hearings.json").read_text())["hearings"]
    # Closed meetings, markups and past Congresses' hearings are left out.
    assert [h["meeting_id"] for h in hearings] == ["h-3", "s-5"]
    assert "closed_basis" not in hearings[0]
    assert hearings[0]["committees"] == [{"committee_id": "HSXX01", "name": "Small Examples"}]
    assert hearings[0]["witnesses"] == [
        {"name": "Ms. A", "organization": "Org A", "position": "Director"},
        {"name": "Mr. B", "organization": None, "position": "Chair"},
    ]
    assert hearings[1]["witnesses"] == []
    assert hearings[0]["video_url"] == "https://www.youtube.com/watch?v=abc"
    assert hearings[1]["video_url"] is None


def test_run_writes_open_markups_and_business_meetings_this_congress_earliest_first(tmp_path):
    from yan.export.json_export import run

    warehouse = tmp_path / "warehouse.duckdb"
    _warehouse(warehouse, [])
    out = tmp_path / "out"
    run(warehouse, out)

    meetings = json.loads((out / "open_meetings.json").read_text())["meetings"]
    # Hearings, closed meetings and past Congresses' markups are left out.
    assert [m["meeting_id"] for m in meetings] == ["h-6", "s-8"]
    assert meetings[0]["meeting_type"] == "Markup"
    assert meetings[0]["committees"] == [{"committee_id": "HSXX", "name": "House Committee on Examples"}]
    assert meetings[0]["video_url"] is None
    assert meetings[1]["committees"] == []
    assert meetings[1]["video_url"] == "https://www.senate.gov/isvp/?comm=judiciary"
    assert "closed_basis" not in meetings[0] and "witnesses" not in meetings[0]


def test_run_keeps_open_meetings_the_warehouse_lost(tmp_path):
    from yan.export.json_export import run

    warehouse = tmp_path / "warehouse.duckdb"
    _warehouse(warehouse, [])
    out = tmp_path / "out"
    out.mkdir()
    lost = {**_logged_meeting("h-90", 119, "2026-11-01T10:00:00", title="Logged markup"), "video_url": None}
    del lost["closed_basis"]
    (out / "open_meetings.json").write_text(dumps({"meetings": [
        lost,
        {**lost, "meeting_id": "h-91", "congress": 118, "meeting_time_et": "2024-11-01T10:00:00"},  # past Congress: dropped
        {**lost, "meeting_id": "h-6", "title": "Old title"},  # in the warehouse
    ]}))
    run(warehouse, out)

    meetings = json.loads((out / "open_meetings.json").read_text())["meetings"]
    assert [m["meeting_id"] for m in meetings] == ["h-90", "h-6", "s-8"]
    assert meetings[0] == lost
    assert meetings[1]["title"] == "Various Measures"

    # A second run over its own output changes nothing.
    text = (out / "open_meetings.json").read_text()
    run(warehouse, out)
    assert (out / "open_meetings.json").read_text() == text


def test_run_moves_a_logged_open_meeting_the_warehouse_now_calls_a_hearing(tmp_path):
    # A House "Meeting" logged as an open meeting moves to hearings.json once its
    # witnesses are listed: the warehouse has it, so the logged copy isn't kept.
    from yan.export.json_export import run

    warehouse = tmp_path / "warehouse.duckdb"
    _warehouse(warehouse, [])
    out = tmp_path / "out"
    out.mkdir()
    logged = {**_logged_meeting("h-3", 119, "2026-11-01T10:00:00", title="Logged as a meeting"), "video_url": None}
    del logged["closed_basis"]
    (out / "open_meetings.json").write_text(dumps({"meetings": [logged]}))
    run(warehouse, out)

    meetings = json.loads((out / "open_meetings.json").read_text())["meetings"]
    hearings = json.loads((out / "hearings.json").read_text())["hearings"]
    assert "h-3" not in [m["meeting_id"] for m in meetings]
    assert "h-3" in [h["meeting_id"] for h in hearings]


def test_run_with_a_malformed_open_meetings_file_writes_nothing(tmp_path):
    from yan.export.json_export import run

    warehouse = tmp_path / "warehouse.duckdb"
    _warehouse(warehouse, [])
    out = tmp_path / "out"
    out.mkdir()
    (out / "open_meetings.json").write_text('{"hearings": []}\n')
    with pytest.raises(KeyError):
        run(warehouse, out)
    assert [p.name for p in out.iterdir()] == ["open_meetings.json"]


def test_run_writes_closed_meetings_this_congress_earliest_first(tmp_path):
    from yan.export.json_export import run

    warehouse = tmp_path / "warehouse.duckdb"
    _warehouse(warehouse, [])
    out = tmp_path / "out"
    run(warehouse, out)

    meetings = json.loads((out / "closed_meetings.json").read_text())["meetings"]
    # Open meetings and past Congresses' are left out.
    assert [m["meeting_id"] for m in meetings] == ["h-1", "s-2"]
    assert meetings[0]["meeting_time_et"] == "2026-12-01T10:00:00"
    assert meetings[0]["closed_basis"] == "title"
    assert meetings[0]["committees"] == [
        {"committee_id": "HSXX", "name": "House Committee on Examples"},
        {"committee_id": None, "name": "Joint Panel"},
    ]
    assert meetings[1]["committees"] == [{"committee_id": "SLIN", "name": "Intelligence"}]


def _logged_meeting(meeting_id, congress, when, chamber="house", title="Logged (Closed)"):
    return {"building": "Capitol", "chamber": chamber, "closed_basis": "title", "committees": [],
            "congress": congress, "meeting_date": when[:10], "meeting_id": meeting_id,
            "meeting_status": "scheduled", "meeting_time_et": when, "meeting_type": "Markup",
            "room": "H-1", "title": title, "url": None}


def test_run_keeps_closed_meetings_the_warehouse_lost(tmp_path):
    from yan.export.json_export import run

    warehouse = tmp_path / "warehouse.duckdb"
    _warehouse(warehouse, [])
    out = tmp_path / "out"
    out.mkdir()
    lost = _logged_meeting("h-90", 119, "2026-11-01T10:00:00")
    (out / "closed_meetings.json").write_text(dumps({"meetings": [
        lost,
        _logged_meeting("h-91", 118, "2024-11-01T10:00:00"),  # a past Congress's: dropped
        _logged_meeting("h-1", 119, "2026-12-01T10:00:00", title="Old title"),  # in the warehouse
        _logged_meeting("h-3", 119, "2026-12-01T09:00:00"),  # in the warehouse, now open
    ]}))
    run(warehouse, out)

    meetings = json.loads((out / "closed_meetings.json").read_text())["meetings"]
    assert [m["meeting_id"] for m in meetings] == ["h-90", "h-1", "s-2"]
    assert meetings[0] == lost
    assert meetings[1]["title"] != "Old title"

    # A second run over its own output changes nothing.
    text = (out / "closed_meetings.json").read_text()
    run(warehouse, out)
    assert (out / "closed_meetings.json").read_text() == text


def test_run_keeps_hearings_the_warehouse_lost(tmp_path):
    from yan.export.json_export import run

    warehouse = tmp_path / "warehouse.duckdb"
    _warehouse(warehouse, [])
    out = tmp_path / "out"
    out.mkdir()
    lost = {**_logged_meeting("h-90", 119, "2026-11-01T10:00:00", title="Logged hearing"),
            "meeting_type": "Hearing", "witnesses": [], "video_url": None}
    del lost["closed_basis"]
    (out / "hearings.json").write_text(dumps({"hearings": [
        lost,
        {**lost, "meeting_id": "h-91", "congress": 118, "meeting_time_et": "2024-11-01T10:00:00"},  # past Congress: dropped
        {**lost, "meeting_id": "h-3", "title": "Old title"},  # in the warehouse
    ]}))
    run(warehouse, out)

    hearings = json.loads((out / "hearings.json").read_text())["hearings"]
    assert [h["meeting_id"] for h in hearings] == ["h-90", "h-3", "s-5"]
    assert hearings[0] == lost
    assert hearings[1]["title"] != "Old title"

    # A second run over its own output changes nothing.
    text = (out / "hearings.json").read_text()
    run(warehouse, out)
    assert (out / "hearings.json").read_text() == text


def test_run_with_a_malformed_hearings_file_writes_nothing(tmp_path):
    from yan.export.json_export import run

    warehouse = tmp_path / "warehouse.duckdb"
    _warehouse(warehouse, [])
    out = tmp_path / "out"
    out.mkdir()
    (out / "hearings.json").write_text('{"meetings": []}\n')
    with pytest.raises(KeyError):
        run(warehouse, out)
    assert [p.name for p in out.iterdir()] == ["hearings.json"]


def test_run_with_a_malformed_closed_meetings_file_writes_nothing(tmp_path):
    from yan.export.json_export import run

    warehouse = tmp_path / "warehouse.duckdb"
    _warehouse(warehouse, [])
    out = tmp_path / "out"
    out.mkdir()
    (out / "closed_meetings.json").write_text('{"hearings": []}\n')
    with pytest.raises(KeyError):
        run(warehouse, out)
    assert [p.name for p in out.iterdir()] == ["closed_meetings.json"]


def _sitting(date, convened, adjourned=None, pro_forma=None, congress=119):
    return {"date": date, "congress": congress, "convened_at": convened, "adjourned_at": adjourned,
            "pro_forma": pro_forma}


def test_run_logs_session_days_and_keeps_them_after_the_floor_files_move_on(tmp_path):
    import duckdb

    from yan.export.json_export import run

    warehouse = tmp_path / "warehouse.duckdb"
    _warehouse(warehouse, [])
    con = duckdb.connect(str(warehouse))
    con.execute("""insert into session_days values
                   ('senate', 119, '2026-11-24', '2026-11-24 11:00', '2026-11-24 11:00:30', true),
                   ('house', 119, '2026-12-14', '2026-12-14 12:00', null, null),
                   ('senate', 119, '2026-11-20', '2026-11-20 10:00', '2026-11-20 16:00', null)""")
    con.close()
    out = tmp_path / "out"
    out.mkdir()
    # Logged by an earlier run: a House day this week's files no longer hold, and an entry
    # for a date the Senate's file still covers, recorded before it adjourned.
    (out / "session_days.json").write_text(json.dumps({
        "house": [_sitting("2026-12-09", "2026-12-09T10:00:00-05:00", "2026-12-09T18:00:00-05:00")],
        "senate": [_sitting("2026-11-24", "2026-11-24T11:00:00-05:00")],
    }))

    run(warehouse, out)

    doc = json.loads((out / "session_days.json").read_text())
    assert doc == {
        "house": [
            _sitting("2026-12-09", "2026-12-09T10:00:00-05:00", "2026-12-09T18:00:00-05:00"),
            _sitting("2026-12-14", "2026-12-14T12:00:00-05:00"),
        ],
        "senate": [
            _sitting("2026-11-20", "2026-11-20T10:00:00-05:00", "2026-11-20T16:00:00-05:00"),
            _sitting("2026-11-24", "2026-11-24T11:00:00-05:00", "2026-11-24T11:00:30-05:00", pro_forma=True),
        ],
    }


@pytest.mark.parametrize("logged", [
    [],
    {"house": None},
    {"senate": [{"date": "2026-12-01"}]},
    {"senate": ["2026-12-01"]},
])
def test_run_with_a_malformed_session_days_log_writes_nothing(tmp_path, logged):
    from yan.export.json_export import run

    warehouse = tmp_path / "warehouse.duckdb"
    _warehouse(warehouse, [])
    out = tmp_path / "out"
    out.mkdir()
    (out / "session_days.json").write_text(json.dumps(logged))
    with pytest.raises(ValueError):
        run(warehouse, out)
    assert [p.name for p in out.iterdir()] == ["session_days.json"]


def test_session_days_with_nothing_logged_or_on_hand_is_empty():
    from yan.export.json_export import merge_session_days, session_days_document

    assert merge_session_days({"house": [], "senate": []}, session_days_document([])) == {"house": [], "senate": []}


def test_merge_session_days_replaces_every_logged_sitting_on_a_covered_date():
    from yan.export.json_export import merge_session_days

    # The Senate met twice on Dec. 1; its file now lists only the later sitting's corrected time.
    logged = {"senate": [_sitting("2026-12-01", "2026-12-01T10:00:00-05:00"),
                         _sitting("2026-12-01", "2026-12-01T18:00:00-05:00")]}
    current = {"senate": [_sitting("2026-12-01", "2026-12-01T18:05:00-05:00")]}
    assert merge_session_days(logged, current) == {"house": [], "senate": current["senate"]}


def test_merge_logged_meetings_orders_warehouse_and_kept_meetings_together():
    from yan.export.json_export import merge_logged_meetings

    warehouse = [{**_logged_meeting("s-2", 119, "x", chamber="senate"),
                  "meeting_time_et": dt.datetime(2026, 12, 2, 15)}]
    logged = [_logged_meeting("h-9", 119, "2026-12-02T15:00:00"),  # same time: house first
              _logged_meeting("h-8", 119, "2026-12-03T09:00:00")]
    merged = merge_logged_meetings(logged, warehouse, {"s-2"})
    assert [m["meeting_id"] for m in merged] == ["h-9", "s-2", "h-8"]


def test_meeting_titles_are_exported_on_one_line():
    from yan.export.json_export import closed_meetings_document, hearings_document

    meetings = [{"meeting_id": "h-1", "title": "Markup of:\n\u2022 H.R. 1\n\u2022 H.R. 2\t(Rules)"},
                {"meeting_id": "h-2", "title": "A plain title"},
                {"meeting_id": "h-3", "title": None}]
    titles = [m["title"] for m in closed_meetings_document(meetings, [])]
    assert titles == ["Markup of: \u2022 H.R. 1 \u2022 H.R. 2 (Rules)", "A plain title", None]
    assert [h["title"] for h in hearings_document(meetings[:1], [], [])] == [titles[0]]


def test_merge_logged_meetings_puts_a_kept_meetings_title_on_one_line():
    from yan.export.json_export import merge_logged_meetings

    logged = [_logged_meeting("h-1", 119, "2026-12-01T10:00:00", title="Markup of:\n\u2022 H.R. 1\t(Rules)"),
              _logged_meeting("h-2", 119, "2026-12-02T10:00:00", title=None),
              _logged_meeting("h-3", 119, "2026-12-03T10:00:00", title="A plain title")]
    titles = [m["title"] for m in merge_logged_meetings(logged, [], set())]
    assert titles == ["Markup of: \u2022 H.R. 1 (Rules)", None, "A plain title"]


def test_merge_logged_meetings_with_nothing_logged_is_the_warehouse():
    from yan.export.json_export import merge_logged_meetings

    warehouse = [_logged_meeting("h-1", 119, "2026-12-01T10:00:00")]
    assert merge_logged_meetings([], warehouse, {"h-1"}) == warehouse


def _committee(committee_id, chamber, name, parent=None):
    return {"committee_id": committee_id, "parent_committee_id": parent, "chamber": chamber, "name": name,
            "url": None, "minority_url": None, "jurisdiction": None, "jurisdiction_source": None,
            "member_count": 0}


COMMITTEES = [
    _committee("HSAA", "house", "House Committee on Zebras"),
    _committee("HSAA02", "house", "Stripes", parent="HSAA"),
    _committee("HSAA01", "house", "Hooves", parent="HSAA"),
    _committee("HSBB", "house", "House Committee on Apples"),
    _committee("JSAA", "joint", "Joint Committee on Aardvarks"),
    _committee("SSAA", "senate", "Senate Committee on Bees"),
]


def test_committees_document_orders_by_chamber_then_name_with_subcommittees_by_name():
    members = [
        {"committee_id": "HSAA", "bioguide_id": "X000001", "side": "majority", "rank": 1, "title": "Chair"},
        {"committee_id": "HSAA01", "bioguide_id": "X000001", "side": "majority", "rank": 1, "title": None},
    ]
    docs = committees_document(COMMITTEES, members)

    assert [d["committee_id"] for d in docs] == ["HSBB", "HSAA", "SSAA", "JSAA"]
    zebras = docs[1]
    assert "parent_committee_id" not in zebras
    assert zebras["members"] == [{"bioguide_id": "X000001", "side": "majority", "rank": 1, "title": "Chair"}]
    assert [(s["committee_id"], s["name"]) for s in zebras["subcommittees"]] == [
        ("HSAA01", "Hooves"), ("HSAA02", "Stripes")]
    assert zebras["subcommittees"][0]["members"] == [
        {"bioguide_id": "X000001", "side": "majority", "rank": 1, "title": None}]
    assert docs[0]["members"] == [] and docs[0]["subcommittees"] == []


def test_member_assignments_follow_each_committee_with_its_subcommittees():
    def row(committee_id, title=None):
        return {"committee_id": committee_id, "bioguide_id": "X000001", "side": "minority", "rank": 2,
                "title": title}

    # Listed out of order, and a subcommittee (HSAA02) whose committee the member isn't on.
    by_member = member_assignments(COMMITTEES, [row("HSAA01"), row("SSAA", "Ranking Member"),
                                                row("HSBB"), row("HSAA02")])
    rows = by_member["X000001"]

    # Apples, then Zebras' subcommittees (under their committee's name), then Bees.
    assert [r["committee_id"] for r in rows] == ["HSBB", "HSAA01", "HSAA02", "SSAA"]
    assert rows[1] == {"committee_id": "HSAA01", "name": "Hooves", "chamber": "house",
                       "parent_committee_id": "HSAA", "parent_name": "House Committee on Zebras",
                       "side": "minority", "rank": 2, "title": None}
    assert rows[3]["title"] == "Ranking Member"
    assert rows[3]["parent_name"] is None
