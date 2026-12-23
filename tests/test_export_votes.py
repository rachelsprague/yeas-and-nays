import datetime as dt
import json

from export_helpers import _warehouse
from yan.export.votes import (
    members_as_of_vote,
    meta_document,
    summary_document,
    vote_document,
    with_bot_posts,
    with_measure_label,
)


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
