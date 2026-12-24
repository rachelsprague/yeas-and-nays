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
                   "by_state": {"cycle": 2026, "results": BY_STATE["results"]}}
    assert seen[1].url.params["cycle"] == "2026"
    assert seen[1].url.params["election_full"] == "true"
    # The key goes only in the header, never in a URL.
    assert all(r.headers["X-Api-Key"] == "test-key" and "test-key" not in str(r.url) for r in seen)


def test_fetch_with_no_elections_saves_no_states(raw):
    with client({TOTALS_PATH: {"pagination": {"pages": 0}, "results": []}}) as c:
        assert ingest.fetch(c, "k", "H0XX00001") == {"candidate_id": "H0XX00001", "totals": [], "by_state": None}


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
