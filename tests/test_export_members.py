import datetime as dt
import json

from export_helpers import _warehouse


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
    from yan.export.members import member_agreement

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
