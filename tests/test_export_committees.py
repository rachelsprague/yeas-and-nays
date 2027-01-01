import datetime as dt
import json

import pytest

from congress_pin import pin_congress
from export_helpers import _warehouse
from yan.export.committees import (
    committees_document,
    member_assignments,
)
from yan.export.json_export import dumps


@pytest.fixture(autouse=True)
def in_the_119th(monkeypatch):
    """The fixtures are 119th Congress meetings."""
    pin_congress(monkeypatch, 119)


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


def test_merge_logged_meetings_orders_warehouse_and_kept_meetings_together():
    from yan.export.committees import merge_logged_meetings

    warehouse = [{**_logged_meeting("s-2", 119, "x", chamber="senate"),
                  "meeting_time_et": dt.datetime(2026, 12, 2, 15)}]
    logged = [_logged_meeting("h-9", 119, "2026-12-02T15:00:00"),  # same time: house first
              _logged_meeting("h-8", 119, "2026-12-03T09:00:00")]
    merged = merge_logged_meetings(logged, warehouse, {"s-2"})
    assert [m["meeting_id"] for m in merged] == ["h-9", "s-2", "h-8"]


def test_meeting_titles_are_exported_on_one_line():
    from yan.export.committees import closed_meetings_document, hearings_document

    meetings = [{"meeting_id": "h-1", "title": "Markup of:\n\u2022 H.R. 1\n\u2022 H.R. 2\t(Rules)"},
                {"meeting_id": "h-2", "title": "A plain title"},
                {"meeting_id": "h-3", "title": None}]
    titles = [m["title"] for m in closed_meetings_document(meetings, [])]
    assert titles == ["Markup of: \u2022 H.R. 1 \u2022 H.R. 2 (Rules)", "A plain title", None]
    assert [h["title"] for h in hearings_document(meetings[:1], [], [])] == [titles[0]]


def test_merge_logged_meetings_puts_a_kept_meetings_title_on_one_line():
    from yan.export.committees import merge_logged_meetings

    logged = [_logged_meeting("h-1", 119, "2026-12-01T10:00:00", title="Markup of:\n\u2022 H.R. 1\t(Rules)"),
              _logged_meeting("h-2", 119, "2026-12-02T10:00:00", title=None),
              _logged_meeting("h-3", 119, "2026-12-03T10:00:00", title="A plain title")]
    titles = [m["title"] for m in merge_logged_meetings(logged, [], set())]
    assert titles == ["Markup of: \u2022 H.R. 1 (Rules)", None, "A plain title"]


def test_merge_logged_meetings_with_nothing_logged_is_the_warehouse():
    from yan.export.committees import merge_logged_meetings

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
