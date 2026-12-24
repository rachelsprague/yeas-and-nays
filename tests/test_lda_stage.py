import json

import pyarrow as pa

from yan.stage import lda
from yan.stage.run import SCHEMAS


def filing(uuid="a", year=2026, descriptions=("H.R. 1 and S. 2",), **extra):
    """A saved report, as yan.ingest.lda trims it (names and text invented)."""
    return {
        "filing_uuid": uuid, "filing_type": "Q3", "filing_year": year, "filing_period": "third_quarter",
        "dt_posted": "2026-10-20T12:00:01-04:00",
        "filing_document_url": f"https://lda.gov/filings/public/filing/{uuid}/print/",
        "registrant": {"id": 1, "name": " EXAMPLE FIRM LLC "},
        "client": {"id": 2, "name": "EXAMPLE CLIENT"},
        "lobbying_activities": [{"general_issue_code": "TAX", "description": d} for d in descriptions],
        **extra,
    }


def test_parse_stages_the_report_and_each_measure_it_names_once():
    row, measures = lda.parse(filing(descriptions=["H.R. 1 and S. 2", "HR 1; H.Res. 5", None]), "2026-10.json")
    assert row == {
        "source_file": "2026-10.json", "filing_uuid": "a", "filing_type": "Q3", "filing_year": 2026,
        "filing_period": "third_quarter", "dt_posted": "2026-10-20T12:00:01-04:00",
        "registrant_id": 1, "registrant_name": "EXAMPLE FIRM LLC", "client_id": 2, "client_name": "EXAMPLE CLIENT",
    }
    assert measures == [
        {"filing_uuid": "a", "congress": 119, "bill_type": "hr", "bill_number": "1"},
        {"filing_uuid": "a", "congress": 119, "bill_type": "s", "bill_number": "2"},
        {"filing_uuid": "a", "congress": 119, "bill_type": "hres", "bill_number": "5"},
    ]


def test_a_congress_named_in_the_text_wins_over_the_reports_year():
    _, measures = lda.parse(filing(descriptions=["H.R. 5376 (117th Congress)"]), "f")
    assert [(m["congress"], m["bill_number"]) for m in measures] == [(117, "5376")]


def test_a_report_for_an_untracked_year_names_no_measures():
    row, measures = lda.parse(filing(year=2019), "f")
    assert row["filing_year"] == 2019 and measures == []
    # Unless the text names the Congress itself.
    _, measures = lda.parse(filing(year=2019, descriptions=["S. 4 (116th Congress)"]), "f")
    assert [(m["congress"], m["bill_type"]) for m in measures] == [(116, "s")]


def test_missing_parts_stage_null():
    row, measures = lda.parse({"filing_uuid": "b", "dt_posted": "2026-10-20T12:00:01-04:00",
                               "filing_year": "2026", "registrant": "x", "client": {"id": "2", "name": 7},
                               "lobbying_activities": "none"}, "f")
    assert row["filing_year"] is None
    assert (row["registrant_id"], row["registrant_name"], row["client_id"], row["client_name"]) == (None,) * 4
    assert measures == []


def test_a_filing_with_no_id_or_posting_time_is_skipped(caplog):
    assert lda.parse({"dt_posted": "2026-10-20T12:00:01-04:00"}, "f") == (None, [])
    assert lda.parse({"filing_uuid": "a"}, "f") == (None, [])
    assert lda.parse("x", "f") == (None, [])
    assert "no ID or posting time" in caplog.text


def test_parse_dir_reads_every_month_and_stages_each_report_once(tmp_path):
    d = tmp_path / "filings"
    d.mkdir()
    (d / "2026-10.json").write_text(json.dumps({"filings": {"a": filing("a"), "b": filing("b")}}))
    (d / "2026-11.json").write_text(json.dumps({"filings": {"a": filing("a"), "c": filing("c", descriptions=[])}}))
    (d / "broken.json").write_text("not json")
    (d / "list.json").write_text(json.dumps({"filings": []}))
    filings, measures = lda.parse_dir(tmp_path)
    assert [f["filing_uuid"] for f in filings] == ["a", "b", "c"]
    assert [(m["filing_uuid"], m["bill_type"]) for m in measures] == [("a", "hr"), ("a", "s"), ("b", "hr"), ("b", "s")]


def test_parse_dir_with_nothing_saved(tmp_path):
    assert lda.parse_dir(tmp_path) == ([], [])


def test_rows_fit_their_schemas():
    row, measures = lda.parse(filing(), "f")
    pa.Table.from_pylist([row], schema=SCHEMAS["lda_filings"])
    pa.Table.from_pylist(measures, schema=SCHEMAS["lda_filing_measures"])
