import json

import httpx
import pytest

from yan.http import Client
from yan.ingest import lda as ingest

YEARS = {2025, 2026}


def filing(uuid, posted, filing_type="Q3", year=2026, **extra):
    """A filing shaped like LDA.gov's (names and text invented)."""
    return {
        "filing_uuid": uuid, "filing_type": filing_type, "filing_year": year,
        "filing_period": "third_quarter", "dt_posted": posted,
        "filing_document_url": f"https://lda.gov/filings/public/filing/{uuid}/print/",
        "income": 20000.0, "posted_by_name": "A. Filer",
        "registrant": {"id": 1, "name": "EXAMPLE FIRM LLC", "contact_telephone": "+1 202-555-0100"},
        "client": {"id": 2, "name": "EXAMPLE CLIENT", "general_description": "an association"},
        "lobbying_activities": [{
            "general_issue_code": "TAX", "description": "H.R. 1 and S. 2",
            "lobbyists": [{"lobbyist": {"first_name": "A", "last_name": "B"}}],
        }],
        **extra,
    }


def page(results, more=False):
    return {"count": len(results), "next": "https://lda.gov/api/v1/filings/?page=n" if more else None,
            "results": results}


def client(answer, seen):
    """A Client whose filings requests are answered by answer(params) -> JSON doc or status."""
    def handler(request):
        seen.append(request)
        result = answer(dict(request.url.params))
        return httpx.Response(result) if isinstance(result, int) else httpx.Response(200, json=result)
    return Client(delay=0, transport=httpx.MockTransport(handler))


@pytest.fixture
def raw(tmp_path, monkeypatch):
    monkeypatch.setattr(ingest, "DIR", tmp_path)
    monkeypatch.setattr(ingest, "DELAY_ANONYMOUS", 0)
    monkeypatch.setattr(ingest, "DELAY_WITH_KEY", 0)
    monkeypatch.setattr(ingest, "tracked_years", lambda: YEARS)
    monkeypatch.delenv("LDA_API_KEY", raising=False)
    return tmp_path


def saved(raw):
    out = {}
    for path in sorted((raw / "filings").glob("*.json")):
        out[path.stem] = json.loads(path.read_text())["filings"]
    return out


def cursor(raw):
    return json.loads((raw / "cursor.json").read_text())["posted_after"]


def test_first_run_starts_at_the_first_tracked_year_and_saves_trimmed_reports(raw):
    seen = []
    f = filing("a", "2026-10-20T12:00:01-04:00")
    with client(lambda p: page([f]), seen) as c:
        ingest.ingest(c)
    assert seen[0].url.params["filing_dt_posted_after"] == "2025-01-01T00:00:00-05:00"
    assert seen[0].url.params["ordering"] == "dt_posted"
    assert seen[0].url.params["page_size"] == "25"
    assert saved(raw) == {"2026-10": {"a": {
        "filing_uuid": "a", "filing_type": "Q3", "filing_year": 2026, "filing_period": "third_quarter",
        "dt_posted": "2026-10-20T12:00:01-04:00",
        "filing_document_url": "https://lda.gov/filings/public/filing/a/print/",
        "registrant": {"id": 1, "name": "EXAMPLE FIRM LLC"},
        "client": {"id": 2, "name": "EXAMPLE CLIENT"},
        "lobbying_activities": [{"general_issue_code": "TAX", "description": "H.R. 1 and S. 2"}],
    }}}
    assert cursor(raw) == "2026-10-20T12:00:01-04:00"


def test_resumes_from_the_saved_cursor(raw):
    (raw / "cursor.json").write_text(json.dumps({"posted_after": "2026-11-01T09:00:00-04:00"}))
    seen = []
    with client(lambda p: page([]), seen) as c:
        ingest.ingest(c)
    assert seen[0].url.params["filing_dt_posted_after"] == "2026-11-01T09:00:00-04:00"
    assert len(seen) == 1  # an empty page means caught up


def test_each_request_starts_from_the_newest_posting_time_seen(raw):
    seen = []
    pages = {
        "2025-01-01T00:00:00-05:00": page([filing("a", "2026-04-01T10:00:00-04:00")], more=True),
        "2026-04-01T10:00:00-04:00": page([filing("a", "2026-04-01T10:00:00-04:00"),
                                           filing("b", "2026-05-02T10:00:00-04:00")], more=True),
        "2026-05-02T10:00:00-04:00": page([filing("b", "2026-05-02T10:00:00-04:00")]),
    }
    with client(lambda p: pages[p["filing_dt_posted_after"]], seen) as c:
        ingest.ingest(c)
    assert [(r.url.params["filing_dt_posted_after"][:10], r.url.params["page"]) for r in seen] == [
        ("2025-01-01", "1"), ("2026-04-01", "1"), ("2026-05-02", "1")]
    # Read twice (the cursor's own second comes back), saved once, by posting month.
    assert {m: sorted(f) for m, f in saved(raw).items()} == {"2026-04": ["a"], "2026-05": ["b"]}
    assert cursor(raw) == "2026-05-02T10:00:00-04:00"


def test_a_page_that_stays_on_the_cursors_second_takes_the_next_page(raw):
    tie = "2026-10-20T12:00:01-04:00"
    seen = []

    def answer(p):
        if p["filing_dt_posted_after"] != tie:
            return page([filing("a", tie)], more=True)
        return {"1": page([filing("a", tie), filing("b", tie)], more=True),
                "2": page([filing("c", tie), filing("d", "2026-10-20T12:00:02-04:00")], more=True),
                }.get(p["page"], 404)

    def after(p):
        if p["filing_dt_posted_after"] == "2026-10-20T12:00:02-04:00":
            return page([filing("d", "2026-10-20T12:00:02-04:00")])
        return answer(p)

    with client(after, seen) as c:
        ingest.ingest(c)
    assert [(r.url.params["filing_dt_posted_after"][11:19], r.url.params["page"]) for r in seen] == [
        ("00:00:00", "1"), ("12:00:01", "1"), ("12:00:01", "2"), ("12:00:02", "1")]
    assert sorted(saved(raw)["2026-10"]) == ["a", "b", "c", "d"]


def test_keeps_only_quarterly_reports_for_tracked_years(raw):
    results = [
        filing("q", "2026-04-01T10:00:00-04:00", "Q1"),
        filing("amend", "2026-04-01T10:00:01-04:00", "1A"),
        filing("no-activity-amend", "2026-04-01T10:00:02-04:00", "1AY"),
        filing("term", "2026-04-01T10:00:03-04:00", "4T"),
        filing("term-amend", "2026-04-01T10:00:04-04:00", "2@Y"),
        filing("registration", "2026-04-01T10:00:05-04:00", "RR"),
        filing("reg-amend", "2026-04-01T10:00:06-04:00", "RA"),
        filing("old-year", "2026-04-01T10:00:07-04:00", "Q4", year=2024),
        filing("odd-type", "2026-04-01T10:00:08-04:00", "Q5"),
        filing("year-list", "2026-04-01T10:00:09-04:00", "Q1", year=[2026]),  # can't crash the run
        filing("year-text", "2026-04-01T10:00:10-04:00", "Q1", year="2026"),
    ]
    with client(lambda p: page(results), []) as c:
        ingest.ingest(c)
    assert sorted(saved(raw)["2026-04"]) == ["amend", "no-activity-amend", "q", "term", "term-amend"]


def test_merges_into_a_months_saved_file(raw):
    (raw / "filings").mkdir()
    (raw / "filings" / "2026-10.json").write_text(json.dumps({"filings": {"old": {"filing_uuid": "old"}}}))
    with client(lambda p: page([filing("new", "2026-10-20T12:00:01-04:00")]), []) as c:
        ingest.ingest(c)
    assert sorted(saved(raw)["2026-10"]) == ["new", "old"]


def test_the_key_goes_only_in_the_authorization_header(raw, monkeypatch):
    monkeypatch.setenv("LDA_API_KEY", "test-key")
    seen = []
    with client(lambda p: page([]), seen) as c:
        ingest.ingest(c)
    assert seen[0].headers["Authorization"] == "Token test-key"
    assert "test-key" not in str(seen[0].url)


def test_without_a_key_there_is_no_authorization_header(raw):
    seen = []
    with client(lambda p: page([]), seen) as c:
        ingest.ingest(c)
    assert "Authorization" not in seen[0].headers


@pytest.mark.parametrize("bad", [
    400,
    {"detail": "nope"},
    {"results": "x"},
    {"results": [{"filing_uuid": "a"}]},  # no posting time
    {"results": [{"filing_uuid": "a", "dt_posted": "2026-10-20T12:00:01"}]},  # no UTC offset
    {"results": [{"filing_uuid": "a", "dt_posted": "20261020T120001-0400"}]},  # compact form
    {"results": [{"filing_uuid": "a", "dt_posted": "2026-W43-2T12:00:01-04:00"}]},  # week form
    {"results": [{"dt_posted": "2026-10-20T12:00:01-04:00"}]},  # no ID
])
def test_a_bad_response_ends_the_run_keeping_what_was_fetched(raw, bad, caplog):
    def answer(p):
        if p["filing_dt_posted_after"].startswith("2025"):
            return page([filing("a", "2026-10-20T12:00:01-04:00")], more=True)
        return bad
    with client(answer, []) as c:
        ingest.ingest(c)
    assert sorted(saved(raw)["2026-10"]) == ["a"]
    assert cursor(raw) == "2026-10-20T12:00:01-04:00"
    assert "stopping this run" in caplog.text


def test_saves_progress_every_checkpoint_requests(raw, monkeypatch):
    monkeypatch.setattr(ingest, "CHECKPOINT", 2)
    writes = []
    real_save = ingest.save
    monkeypatch.setattr(ingest, "save", lambda f, c: writes.append(c) or real_save(f, c))
    times = iter([f"2026-10-0{d}T12:00:00-04:00" for d in range(1, 6)])
    with client(lambda p: page([filing(p["filing_dt_posted_after"][:10], next(times))], more=True)
                if p["filing_dt_posted_after"][8:10] != "05" else page([]), []) as c:
        ingest.ingest(c)
    assert writes[0] == "2026-10-02T12:00:00-04:00"
    assert writes[-1] == "2026-10-05T12:00:00-04:00"


def test_stops_starting_requests_after_the_time_budget(raw, monkeypatch):
    monkeypatch.setattr(ingest, "TIME_BUDGET_SECONDS", 0)
    seen = []
    with client(lambda p: page([]), seen) as c:
        ingest.ingest(c)
    assert seen == []
    # The cursor is saved anyway, at the start, so the next run knows where to begin.
    assert cursor(raw) == "2025-01-01T00:00:00-05:00"


@pytest.mark.parametrize("content", ["not json", json.dumps({"posted_after": "yesterday"}), json.dumps([1])])
def test_an_unreadable_cursor_starts_over(raw, content):
    (raw / "cursor.json").write_text(content)
    seen = []
    with client(lambda p: page([]), seen) as c:
        ingest.ingest(c)
    assert seen[0].url.params["filing_dt_posted_after"] == "2025-01-01T00:00:00-05:00"


def test_tracked_years_are_the_congresses_session_years(monkeypatch):
    monkeypatch.setattr(ingest, "CONGRESSES", {119: {1: 2025, 2: 2026}, 120: {1: 2027, 2: 2028}})
    assert ingest.tracked_years() == {2025, 2026, 2027, 2028}
