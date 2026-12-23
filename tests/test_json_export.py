import datetime as dt
import importlib.util
import json
from pathlib import Path

from export_helpers import _warehouse
from yan.export.json_export import dumps


def test_dumps_is_valid_sorted_and_one_list_item_per_line():
    text = dumps({"b": [{"y": 1, "x": dt.date(2025, 1, 3)}, {"y": 2}], "a": 1})
    assert json.loads(text) == {"a": 1, "b": [{"x": "2025-01-03", "y": 1}, {"y": 2}]}
    assert text.splitlines() == ["{", '  "a": 1,', '  "b": [', '    {"x":"2025-01-03","y":1},', '    {"y":2}', "  ]", "}"]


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
