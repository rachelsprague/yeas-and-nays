import datetime as dt
import importlib.util
import json
from pathlib import Path

from export_helpers import _warehouse, _senate_action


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
    from yan.export.laws import policy_area_introduced_document

    assert policy_area_introduced_document([]) == {"congresses": []}
    rows = [{"congress": c, "area": "Health", "area_kind": "policy_area", "introduced": n, "with_roll_call": 1,
             "with_roll_call_pct": 0.0, "as_of_date": d}
            for c, n, d in ((120, 4, "2027-01-09"), (119, 10, "2026-12-20"))]
    doc = policy_area_introduced_document(rows)
    assert [(c["congress"], c["as_of_date"], c["introduced"], c["with_roll_call_pct"]) for c in doc["congresses"]] == [
        (120, "2027-01-09", 4, 25.0), (119, "2026-12-20", 10, 10.0)]


def test_bill_funnel_document_is_null_with_no_stages_before_the_first_download():
    from yan.export.laws import bill_funnel_document

    assert bill_funnel_document([]) == {
        "newest_congress": None, "as_of_date": None, "days_into_term": None, "stages": []}


def _awaiting(bill_type, bill_number, deadline, title=None):
    return {"bill_id": f"119-{bill_type}-{bill_number}", "congress": 119, "bill_type": bill_type,
            "bill_number": bill_number, "presented_date": dt.date(2026, 12, 1),
            "deadline_date": dt.date.fromisoformat(deadline), "title": title, "congress_gov_url": None}


def test_awaiting_document_orders_soonest_deadline_first_then_by_measure():
    from yan.export.laws import awaiting_document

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


def _outcome(bill_type, bill_number, day, outcome="became_law"):
    return {"outcome_id": f"119-{bill_type}-{bill_number}:{outcome}", "outcome": outcome,
            "outcome_date": dt.date.fromisoformat(day), "congress": 119, "bill_type": bill_type,
            "bill_number": bill_number, "title": None, "law_type": None, "law_number": None, "over_veto": False,
            "congress_gov_url": None}


def test_laws_document_orders_newest_first_then_laws_before_vetoes_then_by_measure():
    from yan.export.laws import laws_document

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
    from yan.export.common import one_line
    from yan.export.laws import laws_document
    from yan.export.senate_log import senate_action_entry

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
