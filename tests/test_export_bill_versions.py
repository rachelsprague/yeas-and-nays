"""bills/{bill_id}.json: text versions and CRS summaries of measures whose chambers had
differences to resolve (yan.export.bill_versions)."""

import importlib.util
import json
from pathlib import Path

import duckdb

from export_helpers import _warehouse


def _add_versions(warehouse, bill_id="119-hr-1"):
    congress, bill_type, number = bill_id.split("-")
    con = duckdb.connect(str(warehouse))
    con.execute("insert into bill_text_versions values "
                "(?, ?, ?, ?, 2, 'Engrossed Amendment Senate', date '2025-07-01', "
                " 'https://www.congress.gov/eas.htm', 'https://www.congress.gov/eas.pdf'), "
                "(?, ?, ?, ?, 1, 'Engrossed in House', date '2025-05-22', 'https://www.congress.gov/eh.htm', null), "
                "(?, ?, ?, ?, 3, 'Enrolled Bill', null, null, null)",
                [bill_id, int(congress), bill_type, number] * 3)
    con.execute("insert into bill_version_summaries values "
                "(?, ?, ?, ?, 1, '00', date '2025-05-20', 'Introduced in House', '<p>First</p>', false), "
                "(?, ?, ?, ?, 2, '53', date '2025-05-22', 'Passed House', '<p>First</p>', true), "
                "(?, ?, ?, ?, 3, '55', date '2025-07-01', 'Passed Senate', "
                " '<p>Second <a href=\"x\">link</a></p><script>x</script>', false)",
                [bill_id, int(congress), bill_type, number] * 3)
    con.close()


def _set_milestone(warehouse, milestone):
    con = duckdb.connect(str(warehouse))
    con.execute("insert into bill_milestones values (119, 'hr', '1', ?, date '2025-07-03', date '2025-07-03')",
                [milestone])
    con.close()


def test_run_writes_a_file_for_a_measure_whose_chambers_had_differences(tmp_path):
    from yan.export.json_export import run

    warehouse = tmp_path / "warehouse.duckdb"
    _warehouse(warehouse, [])
    _add_versions(warehouse)
    _set_milestone(warehouse, "differences")
    out = tmp_path / "out"
    run(warehouse, out)

    doc = json.loads((out / "bills" / "119-hr-1.json").read_text())
    assert doc == {
        "bill_id": "119-hr-1",
        "text_versions": [
            {"version": "Engrossed in House", "date": "2025-05-22", "text_url": "https://www.congress.gov/eh.htm",
             "pdf_url": None},
            {"version": "Engrossed Amendment Senate", "date": "2025-07-01",
             "text_url": "https://www.congress.gov/eas.htm", "pdf_url": "https://www.congress.gov/eas.pdf"},
            {"version": "Enrolled Bill", "date": None, "text_url": None, "pdf_url": None},
        ],
        "summaries": [
            {"version": "Introduced in House", "version_code": "00", "date": "2025-05-20",
             "same_as_previous": False, "html": "<p>First</p>"},
            # A repeat carries no text; the page points to the version it repeats.
            {"version": "Passed House", "version_code": "53", "date": "2025-05-22",
             "same_as_previous": True, "html": None},
            # Cleaned to the allowed tags, as on vote pages.
            {"version": "Passed Senate", "version_code": "55", "date": "2025-07-01",
             "same_as_previous": False, "html": "<p>Second link</p>"},
        ],
    }
    # The data artifact check, which the pipeline runs on this file, accepts what export writes.
    assert _artifact_check().check_bill(out / "bills" / "119-hr-1.json") == []


def _artifact_check():
    script = Path(__file__).resolve().parent.parent / "scripts" / "check_data_artifact.py"
    spec = importlib.util.spec_from_file_location("check_data_artifact", script)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def test_no_file_for_a_measure_both_chambers_passed_the_same(tmp_path):
    from yan.export.json_export import run

    warehouse = tmp_path / "warehouse.duckdb"
    _warehouse(warehouse, [])  # H.R. 1 only passed the House
    _add_versions(warehouse)
    out = tmp_path / "out"
    stale = out / "bills" / "119-hr-1.json"
    stale.parent.mkdir(parents=True)
    stale.write_text("{}")
    run(warehouse, out)

    assert not stale.exists()


def test_a_measure_with_differences_resolved_only_still_gets_a_file(tmp_path):
    from yan.export.json_export import run

    warehouse = tmp_path / "warehouse.duckdb"
    _warehouse(warehouse, [])
    _add_versions(warehouse)
    _set_milestone(warehouse, "differences_resolved")
    out = tmp_path / "out"
    run(warehouse, out)

    assert (out / "bills" / "119-hr-1.json").exists()


def test_a_bill_with_text_versions_but_no_summaries_lists_none():
    from yan.export.bill_versions import bill_versions_documents

    docs = bill_versions_documents(
        [{"bill_id": "119-s-5", "version_order": 1, "version_type": "Introduced in Senate",
          "version_date": "2025-01-05", "text_url": None, "pdf_url": None}], [])
    assert docs["119-s-5"]["summaries"] == []
