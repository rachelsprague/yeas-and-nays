import datetime as dt
import json

import pytest

from export_helpers import _warehouse
from yan.export.common import EASTERN
from yan.export.floor import floor_schedule_document
from yan.export.json_export import dumps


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
    from yan.export.floor import schedule_names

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


def test_run_drops_the_pro_forma_flag_when_the_senate_holds_a_roll_call_that_day(tmp_path):
    import duckdb

    from yan.export.json_export import run

    warehouse = tmp_path / "warehouse.duckdb"
    _warehouse(warehouse, [])
    con = duckdb.connect(str(warehouse))
    con.execute("insert into senate_sessions values ('2026-11-13 10:00', '2026-11-13 10:01', '2026-11-16 15:00', true)")
    con.close()

    def senate_status():
        run(warehouse, tmp_path / "out")
        return json.loads((tmp_path / "out" / "floor_schedule.json").read_text())["floor_status"]["senate"]

    assert senate_status()["next_convene_pro_forma"] is True
    con = duckdb.connect(str(warehouse))
    con.execute("""insert into votes (vote_id, chamber, session, roll_number, vote_date, vote_time_et, congress)
                   values ('s119-2-0400', 'senate', 2, 400, date '2026-11-16', timestamp '2026-11-16 17:30', 119)""")
    con.close()
    assert senate_status() == {"convened_at": None, "next_convene_at": "2026-11-16T15:00:00-05:00",
                               "next_convene_pro_forma": False}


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


def test_floor_status_lists_a_scheduled_pro_forma_session_that_holds_a_roll_call():
    flagged = {"convene_time_et": dt.datetime(2026, 11, 13, 10), "adjourn_time_et": dt.datetime(2026, 11, 13, 10, 1),
               "next_convene_time_et": dt.datetime(2026, 11, 16, 15), "next_convene_pro_forma": True}
    under_way = {"convene_time_et": dt.datetime(2026, 11, 16, 15), "adjourn_time_et": None,
                 "next_convene_time_et": None, "next_convene_pro_forma": None}

    def senate(roll_call):
        return floor_schedule_document([], [flagged, under_way], [], roll_call)["floor_status"]["senate"]

    # A roll call since it convened: business, so a real session.
    assert senate(dt.datetime(2026, 11, 16, 17, 30))["convened_at"] == dt.datetime(2026, 11, 16, 15, tzinfo=EASTERN)
    # One from before it convened, or none at all, isn't evidence.
    assert senate(dt.datetime(2026, 11, 12, 14))["convened_at"] is None
    assert senate(None)["convened_at"] is None


def test_floor_status_drops_the_pro_forma_flag_once_the_flagged_sitting_holds_a_roll_call():
    # The usual case: senate.gov hasn't listed the sitting under way, so the latest
    # row is the one before, flagging it as pro forma.
    flagged = {"convene_time_et": dt.datetime(2026, 11, 13, 10), "adjourn_time_et": dt.datetime(2026, 11, 13, 10, 1),
               "next_convene_time_et": dt.datetime(2026, 11, 16, 15), "next_convene_pro_forma": True}

    def senate(roll_call, row=flagged):
        return floor_schedule_document([], [row], [], roll_call)["floor_status"]["senate"]

    assert senate(dt.datetime(2026, 11, 16, 15)) == {
        "convened_at": None, "next_convene_at": dt.datetime(2026, 11, 16, 15, tzinfo=EASTERN),
        "next_convene_pro_forma": False}
    # A roll call before the sitting, or none, leaves the flag as recorded.
    assert senate(dt.datetime(2026, 11, 12, 14))["next_convene_pro_forma"] is True
    assert senate(None)["next_convene_pro_forma"] is True
    # A blank flag stays blank.
    assert senate(dt.datetime(2026, 11, 16, 17), {**flagged, "next_convene_pro_forma": None})[
        "next_convene_pro_forma"] is None


def test_floor_status_times_carry_the_eastern_offset_in_summer_too():
    sessions = [{"convene_time_et": dt.datetime(2026, 7, 1, 10), "adjourn_time_et": dt.datetime(2026, 7, 1, 18),
                 "next_convene_time_et": dt.datetime(2026, 7, 2, 10), "next_convene_pro_forma": False}]
    doc = json.loads(dumps(floor_schedule_document([], sessions, [])))
    assert doc["floor_status"]["senate"]["next_convene_at"] == "2026-07-02T10:00:00-04:00"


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
    from yan.export.floor import merge_session_days, session_days_document

    assert merge_session_days({"house": [], "senate": []}, session_days_document([])) == {"house": [], "senate": []}


def test_merge_session_days_replaces_every_logged_sitting_on_a_covered_date():
    from yan.export.floor import merge_session_days

    # The Senate met twice on Dec. 1; its file now lists only the later sitting's corrected time.
    logged = {"senate": [_sitting("2026-12-01", "2026-12-01T10:00:00-05:00"),
                         _sitting("2026-12-01", "2026-12-01T18:00:00-05:00")]}
    current = {"senate": [_sitting("2026-12-01", "2026-12-01T18:05:00-05:00")]}
    assert merge_session_days(logged, current) == {"house": [], "senate": current["senate"]}
