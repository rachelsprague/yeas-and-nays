import json

import pyarrow as pa

from yan.stage import fec
from yan.stage.run import SCHEMAS

DOC = {
    "candidate_id": "S0XX00001",
    "totals": [
        {"candidate_election_year": 2026, "cycle": None, "receipts": 1000.004, "disbursements": 400,
         "last_cash_on_hand_end_period": 600.5, "individual_itemized_contributions": 700.0,
         "individual_unitemized_contributions": 200.0, "other_political_committee_contributions": 100.0,
         "political_party_committee_contributions": 0.0, "candidate_contribution": None,
         "coverage_start_date": "2021-01-01T00:00:00", "coverage_end_date": "2026-09-30T00:00:00",
         "transaction_coverage_date": "2026-06-30T00:00:00", "last_report_type_full": "OCTOBER QUARTERLY"},
        {"candidate_election_year": None, "receipts": 5.0},
        {"candidate_election_year": 2020, "receipts": "lots", "coverage_end_date": "not a date"},
    ],
    "by_state": {"cycle": 2026, "results": [
        {"state": "XX", "total": 500.0, "count": 3},
        {"state": None, "total": 1.0},
        {"state": "YY", "total": float("inf"), "count": "2"},
    ]},
    "latest_filing": {"election_year": 2026, "receipt_date": "2026-10-15T00:00:00",
                      "pdf_url": "https://docquery.fec.gov/pdf/1/1.pdf", "html_url": None},
}


def test_the_latest_filing_dates_and_links_only_its_election():
    totals, _ = fec.parse(DOC, "S0XX00001.json")
    assert (totals[0]["filed_date"], totals[0]["filing_url"]) == ("2026-10-15", "https://docquery.fec.gov/pdf/1/1.pdf")
    assert (totals[1]["filed_date"], totals[1]["filing_url"]) == (None, None)


def test_a_filing_link_is_kept_only_on_the_fecs_https_site():
    def url(**links):
        doc = {**DOC, "latest_filing": {"election_year": 2026, "receipt_date": "2026-10-15", **links}}
        return fec.parse(doc, "x.json")[0][0]["filing_url"]

    # No PDF: the HTML page, then the .fec file.
    assert url(html_url="https://docquery.fec.gov/cgi-bin/forms/C1/1/") == "https://docquery.fec.gov/cgi-bin/forms/C1/1/"
    assert url(pdf_url=None, fec_url="https://docquery.fec.gov/dcdev/posted/1.fec") == \
        "https://docquery.fec.gov/dcdev/posted/1.fec"
    for bad in ("http://docquery.fec.gov/1.pdf", "https://fec.gov.example.com/1.pdf", "https://example.com/1.pdf",
                'https://docquery.fec.gov/1.pdf"><b>', "javascript:alert(1)", 5):
        assert url(pdf_url=bad) is None, bad


def test_no_filing_saved_leaves_the_date_and_link_null():
    for filing in (None, "nope", {"election_year": 2024, "receipt_date": "2024-10-15"}):
        totals, _ = fec.parse({**DOC, "latest_filing": filing}, "x.json")
        assert (totals[0]["filed_date"], totals[0]["filing_url"], totals[0]["filing_amended"]) == (None, None, None)


def test_an_amended_filing_is_flagged():
    def amended(filing):
        doc = {**DOC, "latest_filing": {"election_year": 2026, "receipt_date": "2026-11-19", **filing}}
        return fec.parse(doc, "x.json")[0]

    assert amended({"amendment_indicator": "A"})[0]["filing_amended"] is True
    # Only the newest election's row carries it.
    assert amended({"amendment_indicator": "A"})[1]["filing_amended"] is None
    for indicator in ("N", None, "a", 1):
        assert amended({"amendment_indicator": indicator})[0]["filing_amended"] is False, indicator
    # With no date there's nothing for the flag to qualify.
    assert amended({"receipt_date": "nope", "amendment_indicator": "A"})[0]["filing_amended"] is None


def test_parse_stages_each_election_and_state():
    totals, by_state = fec.parse(DOC, "S0XX00001.json")
    assert [t["election_year"] for t in totals] == [2026, 2020]
    first = totals[0]
    assert first["receipts"] == 1000.0
    assert first["disbursements"] == 400.0
    assert first["cash_on_hand"] == 600.5
    assert first["candidate_contribution"] is None
    assert first["coverage_start_date"] == "2021-01-01"
    assert first["coverage_end_date"] == "2026-09-30"
    assert first["last_report_type"] == "OCTOBER QUARTERLY"
    # A figure that isn't a number, or a date that doesn't parse, is staged null.
    assert totals[1]["receipts"] is None and totals[1]["coverage_end_date"] is None
    assert by_state == [
        {"source_file": "S0XX00001.json", "candidate_id": "S0XX00001", "election_year": 2026,
         "state": "XX", "total": 500.0, "contribution_count": 3},
        {"source_file": "S0XX00001.json", "candidate_id": "S0XX00001", "election_year": 2026,
         "state": "YY", "total": None, "contribution_count": None},
    ]


def test_parse_skips_a_file_without_a_candidate():
    assert fec.parse({"totals": DOC["totals"]}, "x.json") == ([], [])
    assert fec.parse([1], "x.json") == ([], [])


def test_parse_dir_reads_every_file_and_skips_bad_json(tmp_path):
    (tmp_path / "S0XX00001.json").write_text(json.dumps(DOC))
    (tmp_path / "H0XX00002.json").write_text("{not json")
    totals, by_state = fec.parse_dir(tmp_path)
    assert len(totals) == 2 and len(by_state) == 2
    assert fec.parse_dir(tmp_path / "missing") == ([], [])


def test_rows_fit_the_staged_schemas():
    totals, by_state = fec.parse(DOC, "S0XX00001.json")
    pa.Table.from_pylist(totals, schema=SCHEMAS["fec_totals"])
    pa.Table.from_pylist(by_state, schema=SCHEMAS["fec_contributions_by_state"])
    assert set(totals[0]) == set(SCHEMAS["fec_totals"].names)
    assert set(by_state[0]) == set(SCHEMAS["fec_contributions_by_state"].names)
