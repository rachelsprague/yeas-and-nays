"""lobbying/{bill_id}.json: lobbying reports that name a measure with a vote (yan.export.lobbying)."""

import datetime as dt
import json

import duckdb

from export_helpers import _warehouse
from yan.export.lobbying import lobbying_documents

MEASURE = {
    "bill_id": "119-hr-1", "congress": 119, "bill_type": "hr", "bill_number": "1",
    "organization_count": 2, "filing_count": 3, "first_year": 2026, "first_quarter": 2,
    "last_year": 2026, "last_quarter": 3, "congress_measure_count": 4, "congress_median_organizations": 2.0,
}


def report(uuid, quarter, client, registrant, client_id=None):
    return {"bill_id": "119-hr-1", "filing_uuid": uuid, "filing_type": f"Q{quarter}", "filing_year": 2026,
            "quarter": quarter, "posted_date": dt.date(2026, 10, 20), "client_id": client_id,
            "client_name": client, "registrant_name": registrant,
            "filing_url": f"https://lda.gov/filings/public/filing/{uuid}/print/"}


def test_reports_by_quarter_newest_first_clients_alphabetically():
    filings = [
        report("u1", 3, "zeta group", "FIRM B", client_id=2),
        report("u2", 3, "Alpha Assn", "FIRM A", client_id=1),
        report("u3", 3, "ALPHA ASSN", "Another Firm", client_id=1),  # same client, another registrant
        report("u4", 2, "Alpha Assn", "FIRM A", client_id=1),
        {**report("u5", 3, "x", "y"), "bill_id": "119-s-9"},  # a measure not in the mart
    ]
    docs = lobbying_documents([MEASURE], filings)
    assert list(docs) == ["119-hr-1"]
    doc = docs["119-hr-1"]
    assert {k: v for k, v in doc.items() if k != "quarters"} == {
        "bill_id": "119-hr-1", "congress": 119, "organization_count": 2, "filing_count": 3,
        "first_quarter": {"year": 2026, "quarter": 2}, "last_quarter": {"year": 2026, "quarter": 3},
        "congress_measure_count": 4, "congress_median_organizations": 2,
    }
    assert [(q["year"], q["quarter"], q["organization_count"], q["filing_count"]) for q in doc["quarters"]] == [
        (2026, 3, 2, 3), (2026, 2, 1, 1)]
    assert [(f["client_name"], f["registrant_name"]) for f in doc["quarters"][0]["filings"]] == [
        ("ALPHA ASSN", "Another Firm"), ("Alpha Assn", "FIRM A"), ("zeta group", "FIRM B")]
    assert doc["quarters"][1]["filings"] == [{
        "client_name": "Alpha Assn", "registrant_name": "FIRM A", "filing_type": "Q2",
        "posted_date": dt.date(2026, 10, 20), "filing_url": "https://lda.gov/filings/public/filing/u4/print/",
    }]


def test_a_client_with_no_id_counts_by_name():
    filings = [report("u1", 3, "Same Name", "A"), report("u2", 3, "Same Name", "B"), report("u3", 3, None, "C"),
               report("u4", 3, None, "D")]
    doc = lobbying_documents([MEASURE], filings)["119-hr-1"]
    assert doc["quarters"][0]["organization_count"] == 3  # one by name, two with no name stand alone


def test_a_half_median_stays_a_fraction():
    doc = lobbying_documents([{**MEASURE, "congress_median_organizations": 2.5}], [])["119-hr-1"]
    assert doc["congress_median_organizations"] == 2.5
    assert doc["quarters"] == []


def test_run_writes_a_file_per_named_measure_and_removes_others(tmp_path):
    from yan.export.json_export import run

    warehouse = tmp_path / "w.duckdb"
    _warehouse(warehouse, [])
    con = duckdb.connect(str(warehouse))
    con.execute("insert into bill_lobbying values ('119-hr-1', 119, 'hr', '1', 1, 1, 2026, 3, 2026, 3, 1, 1.0)")
    con.execute("insert into bill_lobbying_filings values ('119-hr-1', 119, 'hr', '1', 'u1', 'Q3', 2026, 3, "
                "date '2026-10-20', 'https://lda.gov/filings/public/filing/u1/print/', 1, 'CLIENT', 7, 'FIRM')")
    con.close()
    out = tmp_path / "out"
    (out / "lobbying").mkdir(parents=True)
    (out / "lobbying" / "119-s-5.json").write_text("{}")
    run(warehouse, out, today=dt.date(2026, 12, 24))
    assert sorted(p.name for p in (out / "lobbying").glob("*.json")) == ["119-hr-1.json"]
    doc = json.loads((out / "lobbying" / "119-hr-1.json").read_text())
    assert doc["quarters"][0]["filings"][0]["posted_date"] == "2026-10-20"
    assert doc["quarters"][0]["filings"][0]["client_name"] == "CLIENT"
