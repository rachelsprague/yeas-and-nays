import json
import os
import time

import httpx
import pytest

from yan.http import Client
from yan.ingest import fec as ingest

# Shaped like OpenFEC responses (figures invented): election_full totals name the
# election in candidate_election_year and leave cycle null.
TOTALS = {
    "pagination": {"count": 2, "pages": 1, "page": 1, "per_page": 100},
    "results": [
        {"candidate_id": "H0XX00001", "candidate_election_year": 2024, "cycle": None, "receipts": 900000.0},
        {"candidate_id": "H0XX00001", "candidate_election_year": 2026, "cycle": None, "receipts": 1200000.0},
    ],
}
BY_STATE = {
    "pagination": {"count": 2, "pages": 1, "page": 1, "per_page": 100},
    "results": [
        {"candidate_id": "H0XX00001", "cycle": 2026, "state": "XX", "count": 10, "total": 5000.0},
        {"candidate_id": "H0XX00001", "cycle": 2026, "state": "YY", "count": 2, "total": 700.0},
    ],
}


def client(routes, seen=None):
    """A Client whose requests are answered from routes: URL path -> JSON doc or status."""
    def handler(request):
        if seen is not None:
            seen.append(request)
        answer = routes.get(request.url.path)
        if isinstance(answer, int):
            return httpx.Response(answer)
        if answer is None:
            return httpx.Response(404)
        return httpx.Response(200, json=answer)
    return Client(delay=0, transport=httpx.MockTransport(handler))


TOTALS_PATH = "/v1/candidate/H0XX00001/totals/"
BY_STATE_PATH = "/v1/schedules/schedule_a/by_state/by_candidate/"


@pytest.fixture
def raw(tmp_path, monkeypatch):
    monkeypatch.setattr(ingest, "DIR", tmp_path)
    monkeypatch.setenv("FEC_API_KEY", "test-key")
    return tmp_path


def save(candidate_id, age_days):
    path = ingest.path_for(candidate_id)
    path.write_text("{}")
    then = time.time() - age_days * 86400
    os.utime(path, (then, then))


def test_fetch_saves_totals_and_the_newest_elections_states(raw):
    seen = []
    with client({TOTALS_PATH: TOTALS, BY_STATE_PATH: BY_STATE}, seen) as c:
        doc = ingest.fetch(c, "test-key", "H0XX00001")
    assert doc == {"candidate_id": "H0XX00001", "totals": TOTALS["results"],
                   "by_state": {"cycle": 2026, "results": BY_STATE["results"]}, "latest_filing": None}
    assert seen[1].url.params["cycle"] == "2026"
    assert seen[1].url.params["election_full"] == "true"
    # The key goes only in the header, never in a URL.
    assert all(r.headers["X-Api-Key"] == "test-key" and "test-key" not in str(r.url) for r in seen)


def test_fetch_with_no_elections_saves_no_states(raw):
    with client({TOTALS_PATH: {"pagination": {"pages": 0}, "results": []}}) as c:
        assert ingest.fetch(c, "k", "H0XX00001") == {"candidate_id": "H0XX00001", "totals": [], "by_state": None,
                                                     "latest_filing": None}


# The newest election's totals with where coverage ends. As in OpenFEC, election_full
# totals name no committee: they add up all the candidate's authorized committees.
TOTALS_WITH_END = {**TOTALS, "results": [
    TOTALS["results"][0],
    {**TOTALS["results"][1], "committee_id": None, "coverage_end_date": "2026-09-30T00:00:00"},
]}
COMMITTEES_PATH = "/v1/candidate/H0XX00001/committees/"
FILINGS_PATH = "/v1/filings/"


def committee(committee_id="C00000001", cycles=(2024, 2026), last_file_date="2026-10-15"):
    return {"committee_id": committee_id, "designation": "P", "cycles": None if cycles is None else list(cycles),
            "last_file_date": last_file_date}


COMMITTEES = {"pagination": {"pages": 1}, "results": [committee()]}


def filing(end, received, **more):
    return {"committee_id": "C00000001", "form_type": "F3", "coverage_end_date": end, "receipt_date": received,
            "report_type_full": "OCTOBER QUARTERLY", "pdf_url": f"https://docquery.fec.gov/pdf/{received}.pdf",
            **more}


def fetch_with_filings(filings, committees=COMMITTEES):
    seen = []
    routes = {TOTALS_PATH: TOTALS_WITH_END, BY_STATE_PATH: BY_STATE, COMMITTEES_PATH: committees,
              # A list is the results; a status code or a whole (malformed) response is used as is.
              FILINGS_PATH: {"pagination": {"pages": 1}, "results": filings} if isinstance(filings, list) else filings}
    with client(routes, seen) as c:
        return ingest.fetch(c, "test-key", "H0XX00001"), seen


def test_fetch_finds_the_report_the_newest_totals_run_through(raw):
    doc, seen = fetch_with_filings([
        # An amendment to an earlier report: received last, but it covers an earlier period.
        filing("2026-06-30", "2026-11-01T00:00:00", amendment_indicator="A"),
        filing("2026-09-30", "2026-10-15T00:00:00", amendment_indicator="N"),
    ])
    assert doc["latest_filing"]["election_year"] == 2026
    assert doc["latest_filing"]["receipt_date"] == "2026-10-15T00:00:00"
    assert doc["latest_filing"]["pdf_url"] == "https://docquery.fec.gov/pdf/2026-10-15T00:00:00.pdf"
    [lookup] = [r for r in seen if r.url.path == COMMITTEES_PATH]
    assert lookup.url.params["designation"] == "P"
    [request] = [r for r in seen if r.url.path == FILINGS_PATH]
    assert request.url.params["committee_id"] == "C00000001"
    assert request.url.params["form_type"] == "F3"
    assert request.url.params["report_year"] == "2026"
    assert request.url.params["most_recent"] == "true"
    assert all(r.headers["X-Api-Key"] == "test-key" and "test-key" not in str(r.url) for r in seen)


def test_fetch_takes_the_principal_committee_for_that_election(raw):
    committees = {"results": [
        committee("C00000009", cycles=(2020, 2022)),  # an earlier campaign's committee
        committee("C00000002", cycles=(2026,), last_file_date="2026-01-31"),
        committee("C00000003", cycles=(2026,), last_file_date="2026-10-15"),  # filed most recently
    ]}
    _, seen = fetch_with_filings([filing("2026-09-30", "2026-10-15")], committees)
    [request] = [r for r in seen if r.url.path == FILINGS_PATH]
    assert request.url.params["committee_id"] == "C00000003"


def test_a_senators_committee_is_matched_by_the_reports_cycle_not_the_election(raw):
    # Six-year totals for the 2030 election, with reports through Sept. 30, 2026 (cycle
    # 2026) and, in the second case, through Dec. 31, 2025 (an odd year: cycle 2026 too).
    for end in ("2026-09-30T00:00:00", "2025-12-31T00:00:00"):
        totals = {**TOTALS, "results": [{"candidate_election_year": 2030, "coverage_end_date": end}]}
        routes = {TOTALS_PATH: totals, BY_STATE_PATH: BY_STATE,
                  COMMITTEES_PATH: {"results": [committee(cycles=(2020, 2022, 2024, 2026))]},
                  FILINGS_PATH: {"results": [filing(end[:10], "2026-10-15")]}}
        with client(routes) as c:
            found = ingest.fetch(c, "k", "H0XX00001")["latest_filing"]
        assert found["election_year"] == 2030 and found["committee_id"] == "C00000001", end


def test_fetch_takes_the_latest_amendment_of_the_matching_report(raw):
    doc, _ = fetch_with_filings([
        filing("2026-09-30", "2026-10-15", amendment_indicator="N"),
        filing("2026-09-30", "2026-11-20", amendment_indicator="A"),
    ])
    assert doc["latest_filing"]["receipt_date"] == "2026-11-20"
    assert doc["latest_filing"]["amendment_indicator"] == "A"


def test_fetch_saves_no_filing_when_none_matches(raw):
    doc, _ = fetch_with_filings([filing("2026-06-30", "2026-07-15")])
    assert doc["latest_filing"] is None
    # A matching report with no receipt date can't date the figures.
    doc, _ = fetch_with_filings([filing("2026-09-30", None)])
    assert doc["latest_filing"] is None


def test_fetch_saves_no_filing_without_a_principal_committee_for_the_election(raw):
    for committees in ([], [committee(cycles=(2022, 2024))], [committee("C123")], [committee("C00000001&x=1")],
                       [committee(cycles=None)]):
        doc, seen = fetch_with_filings([filing("2026-09-30", "2026-10-15")], {"results": committees})
        assert doc["latest_filing"] is None, committees
        assert FILINGS_PATH not in {r.url.path for r in seen}


def test_fetch_looks_up_no_committee_when_the_totals_have_no_end_date(raw):
    seen = []
    with client({TOTALS_PATH: TOTALS, BY_STATE_PATH: BY_STATE}, seen) as c:
        assert ingest.fetch(c, "k", "H0XX00001")["latest_filing"] is None
    assert {r.url.path for r in seen} == {TOTALS_PATH, BY_STATE_PATH}


def test_a_failed_committee_or_filings_request_fails_the_candidate_like_the_others(raw):
    with pytest.raises(httpx.HTTPStatusError):
        fetch_with_filings(404)
    with pytest.raises(httpx.HTTPStatusError):
        fetch_with_filings([], committees=404)
    with pytest.raises(ValueError, match="filings"):
        fetch_with_filings({"x": 1})
    with pytest.raises(ValueError, match="committees"):
        fetch_with_filings([], committees={"x": 1})


def test_ingest_stops_the_batch_when_the_filings_request_hits_an_outage(raw, monkeypatch):
    monkeypatch.setattr(ingest, "candidates", lambda: ["H0XX00001", "H0XX00002"])
    monkeypatch.setattr("yan.http.RETRY_BACKOFF_SECONDS", [])
    seen = []
    routes = {TOTALS_PATH: TOTALS_WITH_END, "/v1/candidate/H0XX00002/totals/": TOTALS,
              COMMITTEES_PATH: COMMITTEES, BY_STATE_PATH: BY_STATE, FILINGS_PATH: 503}
    with client(routes, seen) as c:
        ingest.ingest(c)
    assert not ingest.path_for("H0XX00001").exists()
    assert "/v1/candidate/H0XX00002/totals/" not in {r.url.path for r in seen}


def test_fetch_follows_by_state_pages(raw):
    pages = []

    def handler(request):
        if request.url.path == TOTALS_PATH:
            return httpx.Response(200, json=TOTALS)
        page = int(request.url.params["page"])
        pages.append(page)
        return httpx.Response(200, json={"pagination": {"pages": 2}, "results": [{"state": f"S{page}"}]})

    with Client(delay=0, transport=httpx.MockTransport(handler)) as c:
        doc = ingest.fetch(c, "k", "H0XX00001")
    assert pages == [1, 2]
    assert [r["state"] for r in doc["by_state"]["results"]] == ["S1", "S2"]


def test_fetch_rejects_malformed_responses(raw):
    with client({TOTALS_PATH: {"results": "nope"}}) as c, pytest.raises(ValueError, match="results"):
        ingest.fetch(c, "k", "H0XX00001")
    with client({TOTALS_PATH: {**TOTALS, "pagination": {"pages": 2}}}) as c, pytest.raises(ValueError, match="page"):
        ingest.fetch(c, "k", "H0XX00001")
    with client({TOTALS_PATH: [1, 2]}) as c, pytest.raises(ValueError, match="JSON object"):
        ingest.fetch(c, "k", "H0XX00001")


def test_to_fetch_takes_missing_files_first_then_the_oldest_due(raw):
    save("H0XX00002", age_days=10)
    save("H0XX00003", age_days=20)
    save("H0XX00004", age_days=1)
    now = time.time()
    ids = ["H0XX00001", "H0XX00002", "H0XX00003", "H0XX00004"]
    assert ingest.to_fetch(ids, now) == ["H0XX00001", "H0XX00003", "H0XX00002"]


def test_ingest_without_a_key_does_nothing(raw, monkeypatch):
    monkeypatch.delenv("FEC_API_KEY")
    monkeypatch.setattr(ingest, "candidates", lambda: pytest.fail("read members without a key"))
    ingest.ingest(client({}))


def test_ingest_skips_a_candidate_that_fails_and_saves_the_rest_of_the_batch(raw, monkeypatch):
    monkeypatch.setattr(ingest, "candidates", lambda: ["H0XX00001", "H0XX00002", "H0XX00003", "H0XX00004"])
    monkeypatch.setattr(ingest, "BATCH", 3)
    routes = {TOTALS_PATH: TOTALS, "/v1/candidate/H0XX00003/totals/": TOTALS, BY_STATE_PATH: BY_STATE}
    with client(routes) as c:
        ingest.ingest(c)
    assert json.loads(ingest.path_for("H0XX00001").read_text())["by_state"]["cycle"] == 2026
    # H0XX00002's totals 404: logged and skipped, so it can't hold up H0XX00003.
    assert not ingest.path_for("H0XX00002").exists()
    assert ingest.path_for("H0XX00003").exists()
    # Past the batch.
    assert not ingest.path_for("H0XX00004").exists()


def test_ingest_stops_the_batch_when_the_api_is_down(raw, monkeypatch):
    monkeypatch.setattr(ingest, "candidates", lambda: ["H0XX00001", "H0XX00002"])
    seen = []
    with client({"/v1/candidate/H0XX00002/totals/": TOTALS, TOTALS_PATH: 503}, seen) as c:
        monkeypatch.setattr("yan.http.RETRY_BACKOFF_SECONDS", [])
        ingest.ingest(c)
    assert not ingest.path_for("H0XX00002").exists()
    assert {r.url.path for r in seen} == {TOTALS_PATH}


def test_ingest_stops_starting_candidates_after_the_time_budget(raw, monkeypatch):
    monkeypatch.setattr(ingest, "candidates", lambda: ["H0XX00001", "H0XX00002", "H0XX00003"])
    # Three monotonic() readings: the start, the check before the first candidate
    # (within budget), and the check before the second (over budget).
    readings = iter([0, 0, ingest.TIME_BUDGET_SECONDS + 1])

    class Clock:
        time = staticmethod(time.time)
        monotonic = staticmethod(lambda: next(readings))

    monkeypatch.setattr(ingest, "time", Clock)
    routes = {TOTALS_PATH: TOTALS, BY_STATE_PATH: BY_STATE}
    seen = []
    with client(routes, seen) as c:
        ingest.ingest(c)
    assert ingest.path_for("H0XX00001").exists()
    assert not ingest.path_for("H0XX00002").exists()
    assert not ingest.path_for("H0XX00003").exists()
    # Only the first candidate was requested.
    assert {r.url.path for r in seen} == {TOTALS_PATH, BY_STATE_PATH}


def test_api_unavailable_tells_an_outage_from_one_bad_candidate():
    request = httpx.Request("GET", "https://api.open.fec.gov/v1/x")

    def status(code):
        return httpx.HTTPStatusError("x", request=request, response=httpx.Response(code, request=request))

    assert ingest.api_unavailable(status(429))
    assert ingest.api_unavailable(status(503))
    assert ingest.api_unavailable(httpx.ConnectTimeout("x", request=request))
    assert not ingest.api_unavailable(status(404))
    assert not ingest.api_unavailable(ValueError("bad response"))


def test_candidates_are_members_of_the_congress_with_well_formed_ids(monkeypatch):
    monkeypatch.setattr(ingest, "members_in_congress", lambda congress: ["A000001", "B000002", "C000003"])
    people = [
        {"bioguide_id": "A000001", "fec_candidate_id": "H0XX00001"},
        {"bioguide_id": "B000002", "fec_candidate_id": None},
        {"bioguide_id": "C000003", "fec_candidate_id": "S0XX00003"},
        {"bioguide_id": "Z000009", "fec_candidate_id": "H0XX00009"},  # not in this Congress
    ]
    monkeypatch.setattr(ingest.legislators, "parse_dir", lambda root: (people, [], []))
    assert ingest.candidates() == ["H0XX00001", "S0XX00003"]
