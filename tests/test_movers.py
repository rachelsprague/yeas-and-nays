"""Who made the motion, or offered the amendment, a House roll call decided: the floor
proceedings parser, the running log, pairing and name matching (yan.export.movers)."""

import datetime as dt
import json

import httpx
import pytest

from yan.export import movers
from yan.export.movers import ClerkNames, amendment_author, merge_motions, paired_motions, vote_movers
from yan.http import Client
from yan.ingest import house_motions_backfill as backfill
from yan.stage.floor import motion_kind, parse_house_motions


def _action(uid: int, time: str, text: str, item: str | None = None) -> str:
    item_el = f"<action_item>{item}</action_item>" if item else ""
    return (f'<floor_action act-id="H00000" unique-id="{uid}"><action_time for-search="{time}">x</action_time>'
            f"{item_el}<action_description>\n{text}\n</action_description></floor_action>")


def _day(date: str, *actions: str, previous: str = "20251118T10:00:00") -> bytes:
    # The Clerk's files list the newest action first.
    return (f'<legislative_activity><legislative_day date="{date}" previous-legislative-day-convened="{previous}"/>'
            f'<legislative_congress congress="119" session="1"/><floor_actions>'
            + "".join(reversed(actions)) + "</floor_actions></legislative_activity>").encode()


# Nov. 19, 2025, much shortened: suspensions decided by voice vote and postponed, a roll
# call on a postponed one, a motion to refer, and an adjournment.
DAY = _day(
    "20251119",
    _action(1, "20251119T10:01:00", "Mr. Guest moved to suspend the rules and pass the bill, as amended. "
            '<a rel="bill" href="https://www.congress.gov/bill/119th-congress/house-bill/1327">H.R. 1327</a> '
            "&#8212; \"<b>To direct the Secretary ...</b>\".", "H.R. 1327"),
    _action(2, "20251119T10:30:00", "On motion to suspend the rules and pass the bill, as amended Agreed to by "
            "voice vote.", "H.R. 1327"),
    _action(3, "20251119T11:00:00", "Mr. Guest moved to suspend the rules and pass the bill.", "H.R. 4058"),
    _action(4, "20251119T11:40:00", "At the conclusion of debate, the Yeas and Nays were demanded and ordered.",
            "H.R. 4058"),
    _action(5, "20251119T18:00:00", "On motion to suspend the rules and pass the bill Agreed to by the Yeas and "
            'Nays: (2/3 required): 380 - 45 (<a rel="vote" href="https://clerk.house.gov/Votes/2025300">Roll no. '
            "300</a>).", "H.R. 4058"),
    _action(6, "20251119T19:00:00", "Mr. Mills moved to refer to Ethics.", "H. Res. 893"),
    _action(7, "20251119T19:01:00", "The previous question on the motion to refer was ordered without objection.",
            "H. Res. 893"),
    _action(8, "20251119T19:30:00", "On motion to refer Agreed to by the Yeas and Nays: 310 - 103, 12 Present "
            "(Roll no. 302).", "H. Res. 893"),
    _action(9, "20251119T19:40:00", "Motion to reconsider laid on the table Agreed to without objection.",
            "H. Res. 893"),
    _action(10, "20251119T21:59:11", "Mr. Carter (GA) moved that the House do now adjourn."),
    _action(11, "20251119T21:59:21", "On motion to adjourn Agreed to by voice vote."),
)


def test_motion_lines_name_the_member_and_result_lines_the_roll_call():
    rows = parse_house_motions(DAY, "house_days/2025-11-19.xml")
    assert [(r["action_id"], r["line"], r["motion"], r["mover"], r["roll_number"], r["measure_number"])
            for r in rows] == [
        ("11", "result", "adjourn", None, None, None),
        ("10", "motion", "adjourn", "Carter (GA)", None, None),
        ("8", "result", "refer", None, "302", "H. Res. 893"),
        ("6", "motion", "refer", "Mills", None, "H. Res. 893"),
        ("5", "result", "suspend", None, "300", "H.R. 4058"),
        ("3", "motion", "suspend", "Guest", None, "H.R. 4058"),
        ("2", "result", "suspend", None, None, "H.R. 1327"),
        ("1", "motion", "suspend", "Guest", None, "H.R. 1327"),
    ]
    assert {r["congress"] for r in rows} == {"119"}
    assert rows[0]["action_time"] == "20251119T21:59:21"


@pytest.mark.parametrize("text, mover, kind", [
    ("Mr. Scott, Austin moved to suspend the rules and pass the bill.", "Scott, Austin", "suspend"),
    ("Mrs. Trahan moved to recommit to the Committee on the Budget.", "Trahan", "recommit"),
    ("Ms. Houlahan moved to commit to the Committee on Armed Services.", "Houlahan", "commit"),
    ("Mr. Rogers (AL) moved that the committee rise.", "Rogers (AL)", "rise"),
    ("Ms. Velázquez moved to table the motion.", "Velázquez", "table"),
    ("Ms. DeLauro moved that the House instruct conferees.", "DeLauro", "instruct"),
    ("Pursuant to the provisions of H. Res. 873, Mr. Cole moved that the House agree to the Senate amendment "
     "to H.R. 5371.", "Cole", "concur"),
    ("MOTION TO DISCHARGE COMMITTEE - Pursuant to clause 2 of Rule XV, Mr. Golden (ME) called up motion No. 3, "
     "to discharge the Committee on Rules from further consideration of H. Res. 432.", "Golden (ME)", "discharge"),
    ("Mr. Schweikert moved that the House suspend the rules and pass the bill.", "Schweikert", "suspend"),
])
def test_motion_lines_in_the_clerks_wordings(text, mover, kind):
    [row] = parse_house_motions(_day("20251119", _action(1, "20251119T10:00:00", text, "H.R. 1")), "f.xml")
    assert (row["line"], row["mover"], row["motion"]) == ("motion", mover, kind)


@pytest.mark.parametrize("text", [
    "Today's prayer was offered by the House Chaplain, Chaplain Margaret Grun Kibben.",
    "Mr. Cole moved to take from the Speaker's table the bill H.R. 3944, with the Senate amendment thereto, "
    "disagree to the Senate amendment and request a conference.",
    "On passage Passed by the Yeas and Nays: 237 - 179 (Roll no. 298).",
    "On ordering the previous question Agreed to by the Yeas and Nays: 213 - 211 (Roll no. 141).",
    "On agreeing to the Meeks amendment; Agreed to by recorded vote: 261 - 167 (Roll no. 244).",
    "POSTPONED PROCEEDINGS - At the conclusion of debate on the Mace amendment No. 14, the Chair put the question "
    "on agreeing to the amendment and by voice vote, announced the ayes had prevailed. Mr. Smith (WA) demanded a "
    "recorded vote.",
])
def test_lines_that_make_or_decide_no_recorded_kind_of_motion_are_left_out(text):
    assert parse_house_motions(_day("20251119", _action(1, "20251119T10:00:00", text, "H.R. 1")), "f.xml") == []


@pytest.mark.parametrize("words, kind", [
    ("to suspend the rules and pass the bill", "suspend"),
    ("to recommit", "recommit"),
    ("to commit", "commit"),
    ("to table the motion to discharge", "table"),
    ("that the House disagree to the Senate amendment", None),
    ("to concur in the Senate amendment", "concur"),
])
def test_motion_kind(words, kind):
    assert motion_kind(words) == kind


def _log(content: bytes = DAY, day: dt.date = dt.date(2025, 11, 19)) -> list[dict]:
    return merge_motions([], backfill.mart_rows(content, day))


def test_mart_rows_build_the_vote_id_as_staging_does():
    rows = {r["action_id"]: r for r in backfill.mart_rows(DAY, dt.date(2025, 11, 19))}
    assert rows["5"]["vote_id"] == "h119-1-0300"
    assert rows["2"]["vote_id"] is None
    assert rows["5"]["action_time_et"] == dt.datetime(2025, 11, 19, 18, 0)
    # The second session runs to Jan. 3, when the next Congress begins.
    assert backfill.vote_id(119, dt.date(2026, 3, 4), 5) == "h119-2-0005"
    assert backfill.vote_id(119, dt.date(2027, 1, 2), 5) == "h119-2-0005"


def test_a_roll_call_after_midnight_on_dec_31_stays_in_the_first_session():
    day = _day("20251231",
               _action(1, "20251231T23:40:00", "Mr. Guest moved to suspend the rules and pass the bill.", "H.R. 1"),
               _action(2, "20260101T00:30:00", "On motion to suspend the rules and pass the bill Agreed to by the "
                       "Yeas and Nays: (2/3 required): 380 - 45 (Roll no. 360).", "H.R. 1"))
    rows = {r["action_id"]: r for r in backfill.mart_rows(day, dt.date(2025, 12, 31))}
    assert rows["2"]["vote_id"] == "h119-1-0360"


def test_log_entries_are_strings_oldest_first():
    log = _log()
    assert [e["action_id"] for e in log] == [str(n) for n in (1, 2, 3, 5, 6, 8, 10, 11)]
    assert log[0] == {"action_id": "1", "congress": 119, "day": "2025-11-19", "time": "2025-11-19T10:01:00",
                      "measure": "H.R. 1327", "line": "motion", "motion": "suspend", "mover": "Guest",
                      "vote_id": None}
    json.dumps(log)


def test_a_roll_call_is_paired_with_the_motion_it_decided():
    pairs = paired_motions(_log())
    assert {vote_id: (m["mover"], m["motion"]) for vote_id, m in pairs.items()} == {
        "h119-1-0300": ("Guest", "suspend"),
        "h119-1-0302": ("Mills", "refer"),
    }


def test_a_motion_to_table_a_motion_to_discharge_is_paired_with_its_roll_call():
    day = _day("20250915",
               _action(1, "20250915T10:00:00", "MOTION TO DISCHARGE COMMITTEE - Mr. Meeks moved that the Committee "
                       "on Foreign Affairs be discharged from further consideration of H.J. Res. 117.",
                       "H.J. Res. 117"),
               _action(2, "20250915T10:05:00", "Mr. Mast moved to table the motion to discharge", "H.J. Res. 117"),
               _action(3, "20250915T10:30:00", "Table Motion to Discharge Agreed to by the Yeas and Nays: 200 - 198 "
                       "(Roll no. 265).", "H.J. Res. 117"))
    log = _log(day, dt.date(2025, 9, 15))
    assert [(e["line"], e["motion"], e["mover"]) for e in log] == [
        ("motion", "discharge", "Meeks"), ("motion", "table", "Mast"), ("result", "table", None)]
    assert paired_motions(log)["h119-1-0265"]["mover"] == "Mast"


def test_a_motion_decided_by_voice_vote_is_not_credited_with_a_later_roll_call():
    later = _day("20251120", _action(20, "20251120T12:00:00", "On motion to suspend the rules and pass the bill, as "
                                     "amended Agreed to by the Yeas and Nays: 400 - 2 (Roll no. 310).", "H.R. 1327"))
    log = merge_motions(_log(), backfill.mart_rows(later, dt.date(2025, 11, 20)))
    assert "h119-1-0310" not in paired_motions(log)


def test_a_motion_made_on_an_earlier_day_is_paired_with_its_roll_call():
    later = _day("20251201", _action(30, "20251201T18:30:00", "On motion that the House suspend the rules and "
                                     "agree to the resolution Agreed to by the Yeas and Nays: 350 - 50 "
                                     "(Roll no. 320).", "H. Res. 900"))
    earlier = _day("20251121", _action(25, "20251121T10:00:00", "Ms. Foxx moved that the House suspend the rules "
                                       "and agree to the resolution.", "H. Res. 900"))
    log = merge_motions(merge_motions([], backfill.mart_rows(earlier, dt.date(2025, 11, 21))),
                        backfill.mart_rows(later, dt.date(2025, 12, 1)))
    assert paired_motions(log)["h119-1-0320"]["mover"] == "Foxx"


def test_a_roll_call_is_paired_only_with_a_motion_of_its_kind_on_its_measure():
    day = _day("20251212",
               _action(1, "20251212T10:00:00", "Mr. Landsman moved to recommit to the Committee on Energy and "
                       "Commerce.", "H.R. 3668"),
               _action(2, "20251212T10:30:00", "On motion to recommit Failed by the Yeas and Nays: 194 - 204 "
                       "(Roll no. 333).", "H.R. 3668"),
               _action(3, "20251212T10:40:00", "On motion to suspend the rules and pass the bill Agreed to by the "
                       "Yeas and Nays: 213 - 184 (Roll no. 334).", "H.R. 3668"),
               _action(4, "20251212T10:50:00", "On motion to recommit Failed by the Yeas and Nays: 1 - 2 "
                       "(Roll no. 335).", "H.R. 9"))
    assert {k: v["mover"] for k, v in paired_motions(_log(day, dt.date(2025, 12, 12))).items()} == {
        "h119-1-0333": "Landsman"}


def test_merge_replaces_the_lines_of_days_on_hand_and_keeps_older_days():
    logged = _log()
    corrected = _day("20251119", _action(1, "20251119T10:01:00", "Mr. Garbarino moved to suspend the rules and pass "
                                         "the bill, as amended.", "H.R. 1327"))
    newer = _day("20251120", _action(40, "20251120T10:00:00", "Mr. Grothman moved that the House do now adjourn."))
    merged = merge_motions(logged, backfill.mart_rows(corrected, dt.date(2025, 11, 19))
                           + backfill.mart_rows(newer, dt.date(2025, 11, 20)))
    assert [(e["action_id"], e["mover"]) for e in merged] == [("1", "Garbarino"), ("40", "Grothman")]
    # A day not on hand is kept as logged.
    assert merge_motions(logged, backfill.mart_rows(newer, dt.date(2025, 11, 20)))[:-1] == logged


def _name(clerk_name, bioguide_id, state, first="2025-01-03", last="2026-12-18", congress=119):
    return {"congress": congress, "clerk_name": clerk_name, "bioguide_id": bioguide_id, "state": state,
            "first_vote_date": dt.date.fromisoformat(first), "last_vote_date": dt.date.fromisoformat(last)}


NAMES = ClerkNames([
    _name("Guest", "G000591", "MS"),
    _name("Mills", "M001216", "FL"),
    _name("Carter (GA)", "C001103", "GA"),
    _name("Carter (TX)", "C001051", "TX"),
    _name("Scott, Austin", "S001189", "GA"),
    _name("Scott, David", "S001157", "GA"),
    _name("Velazquez", "V000081", "NY"),
    _name("Roy", "R000614", "TX"),
    # A name that stood for one member, then another: each only over its own dates.
    _name("Fine", "F000999", "FL", last="2025-06-30"),
    _name("Fine", "F000998", "FL", first="2025-07-01"),
    # Two members under one name on the same dates: neither is matched.
    _name("Doe", "D000001", "OH"),
    _name("Doe", "D000002", "OH"),
])
ON = dt.date(2025, 11, 19)


@pytest.mark.parametrize("name, on, member", [
    ("Guest", ON, "G000591"),
    ("Carter (GA)", ON, "C001103"),
    ("Carter", ON, None),
    ("Scott, Austin", ON, "S001189"),
    ("Velázquez", ON, "V000081"),
    ("Fine", dt.date(2025, 3, 1), "F000999"),
    ("Fine", ON, "F000998"),
    ("Doe", ON, None),
    ("Guest", dt.date(2027, 1, 10), None),
    ("Nobody", ON, None),
])
def test_a_clerk_name_is_matched_only_to_the_one_member_it_stood_for_that_day(name, on, member):
    assert NAMES.member(119, name, on) == member


@pytest.mark.parametrize("author, parsed", [
    ("Roy of Texas Amendment No. 6", ("Roy", "TX")),
    ("Waters of California Part B Amendment No. 3", ("Waters", "CA")),
    ("Carter of Texas Amendment En Bloc No. 2", ("Carter", "TX")),
    ("Austin Scott of Georgia Amendment", ("Austin Scott", "GA")),
    ("Huizenga of Michigan Part A Amendment", ("Huizenga", "MI")),
    ("Norton of District of Columbia Amendment No. 1", ("Norton", "DC")),
    ("Roy of Atlantis Amendment No. 6", None),
    ("", None),
    (None, None),
])
def test_amendment_author(author, parsed):
    assert amendment_author(author) == parsed


@pytest.mark.parametrize("name, state, member", [
    ("Roy", "TX", "R000614"),
    ("Carter", "TX", "C001051"),
    ("Carter", "GA", "C001103"),
    ("Austin Scott", "GA", "S001189"),
    ("Scott", "GA", None),
    ("Roy", "GA", None),
])
def test_an_amendment_author_is_matched_by_surname_and_state(name, state, member):
    assert NAMES.member_from(119, state, name, ON) == member


def _vote(vote_id, chamber="house", amendment_author=None, on=ON):
    return {"vote_id": vote_id, "chamber": chamber, "congress": 119, "vote_date": on,
            "amendment_author": amendment_author}


def test_vote_movers_names_the_motions_maker_and_the_amendments_sponsor():
    votes = [_vote("h119-1-0300"), _vote("h119-1-0302"), _vote("h119-1-0244", amendment_author="Roy of Texas "
                                                                                    "Amendment No. 6"),
             _vote("h119-1-0245", amendment_author="Doe of Ohio Amendment No. 1"), _vote("h119-1-0001"),
             _vote("s119-1-0001", chamber="senate")]
    assert vote_movers(votes, _log(), NAMES) == {
        "h119-1-0300": {"motion_by": {"bioguide_id": "G000591", "motion": "suspend", "day": "2025-11-19"}},
        "h119-1-0302": {"motion_by": {"bioguide_id": "M001216", "motion": "refer", "day": "2025-11-19"}},
        "h119-1-0244": {"amendment_by": {"bioguide_id": "R000614"}},
    }


def test_export_writes_the_log_and_the_votes_mover_and_keeps_both_after_the_files_drop_off(tmp_path):
    import duckdb

    from export_helpers import _warehouse
    from yan.export.json_export import run

    warehouse = tmp_path / "warehouse.duckdb"
    _warehouse(warehouse, [])
    con = duckdb.connect(str(warehouse))
    con.execute("""insert into house_floor_motions values
                   ('7', 119, timestamp '2025-01-03 11:00', date '2025-01-03', 'H.R. 1', 'motion', 'recommit',
                    'Smith (TX)', null),
                   ('8', 119, timestamp '2025-01-03 11:30', date '2025-01-03', 'H.R. 1', 'result', 'recommit',
                    null, 'h119-1-0001')""")
    con.execute("insert into house_clerk_names values (119, 'Smith (TX)', 'A000001', 'TX', date '2025-01-03', "
                "date '2026-12-18')")
    con.close()
    out = tmp_path / "out"
    run(warehouse, out)
    assert json.loads((out / "votes" / "h119-1-0001.json").read_text())["motion_by"] == {
        "bioguide_id": "A000001", "motion": "recommit", "day": "2025-01-03"}
    logged = json.loads((out / "house_floor_motions.json").read_text())["lines"]
    assert [e["action_id"] for e in logged] == ["7", "8"]

    # The week's files drop off: the lines are kept as logged, and the vote keeps its mover.
    con = duckdb.connect(str(warehouse))
    con.execute("delete from house_floor_motions")
    con.close()
    run(warehouse, out)
    assert json.loads((out / "house_floor_motions.json").read_text())["lines"] == logged
    assert "motion_by" in json.loads((out / "votes" / "h119-1-0001.json").read_text())


def test_load_motions(tmp_path):
    assert movers.load_motions(tmp_path / "missing.json") == []
    (tmp_path / "log.json").write_text(json.dumps({"lines": _log()}))
    assert movers.load_motions(tmp_path / "log.json") == _log()


def _client(files: dict[str, bytes]) -> Client:
    def handler(request):
        body = files.get(str(request.url))
        return httpx.Response(200, content=body) if body else httpx.Response(404, content=b"not found")
    return Client(delay=0, transport=httpx.MockTransport(handler))


def _url(day: str) -> str:
    return f"https://clerk.house.gov/floor/{day}.xml"


def test_backfill_walks_back_adding_only_days_not_logged():
    first = _day("20250103", _action(1, "20250103T13:00:00", "Mr. Smith moved that the House do now adjourn."),
                 previous="20241231T12:00:00")
    second = _day("20250106", _action(2, "20250106T13:00:00", "Mr. Jones moved that the House do now adjourn."),
                  previous="20250103T12:00:00")
    third = _day("20250107", _action(3, "20250107T13:00:00", "Mr. Lee moved that the House do now adjourn."),
                 previous="20250106T12:00:00")
    logged = merge_motions([], backfill.mart_rows(third, dt.date(2025, 1, 7)))
    merged = backfill.backfill(_client({_url("20250103"): first, _url("20250106"): second,
                                        _url("20250107"): third}), logged, dt.date(2025, 1, 7))
    assert [(e["day"], e["mover"]) for e in merged] == [
        ("2025-01-03", "Smith"), ("2025-01-06", "Jones"), ("2025-01-07", "Lee")]


def test_backfill_stops_on_a_missing_file():
    with pytest.raises(ValueError, match="not published"):
        backfill.backfill(_client({}), [], dt.date(2025, 1, 7))
