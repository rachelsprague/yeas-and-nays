"""Download members' campaign finance totals from the FEC API, for member pages.

For each member of the Congress in session with an FEC candidate ID (from
congress-legislators), four requests to the FEC's OpenFEC API:

- /candidate/{id}/totals/ with election_full=true: one row per election the
  candidate ran in, totaling the candidate's authorized committees over the
  whole election period (two years for the House, six for the Senate):
  receipts, disbursements, cash on hand, and receipts by FEC source category.
- /schedules/schedule_a/by_state/by_candidate/ for the newest election with
  totals: itemized individual contributions by the contributor's state.
  These come from the FEC's processed records, which lag the filed totals.
- /candidate/{id}/committees/ (designation P) and then /filings/ for that
  principal campaign committee: the Form 3 report whose coverage ends where the
  newest election's totals end, for when it was filed and a link to it
  (STYLE.md: every figure says when it was filed). Filings are listed by
  committee, and election_full totals name no committee (they add up all the
  candidate's authorized committees), hence the committee lookup.

All of it is saved together as data/raw/fec/{candidate ID}.json. Filings arrive
quarterly (monthly for some), so a file is refetched once it is REFETCH_AFTER
old, and at most BATCH files a run, oldest first: the first run of a new
Congress fills in over several hours rather than in one long run.

The API takes an api.data.gov key, read from FEC_API_KEY and sent only in the
X-Api-Key header. Without a key this step is skipped. A failed request is
logged as an error and keeps the saved files, so the hourly votes aren't held
up by a weekly money refresh: a rate limit, server or network error ends the
batch; any other error skips just that candidate.
"""

import datetime as dt
import json
import logging
import os
import re
import time
from pathlib import Path

import httpx

from yan.config import CONGRESS, RAW_DIR
from yan.http import Client, write_atomic
from yan.ingest.congress_gov import members_in_congress
from yan.stage import legislators
from yan.stage.legislators import FEC_ID

log = logging.getLogger(__name__)

API = "https://api.open.fec.gov/v1"
TOTALS_URL = API + "/candidate/{candidate_id}/totals/?election_full=true&per_page=100"
BY_STATE_URL = (API + "/schedules/schedule_a/by_state/by_candidate/"
                "?candidate_id={candidate_id}&cycle={cycle}&election_full=true&per_page=100&page={page}")
COMMITTEES_URL = API + "/candidate/{candidate_id}/committees/?designation=P&per_page=100"
# most_recent=true leaves out reports that a later amendment replaced.
FILINGS_URL = (API + "/filings/?committee_id={committee_id}&form_type=F3&report_year={year}"
               "&most_recent=true&sort=-receipt_date&per_page=100")
COMMITTEE_ID = re.compile(r"C[0-9]{8}")
DIR = RAW_DIR / "fec"
REFETCH_AFTER = dt.timedelta(days=7)
# Four requests a member: 60 members is 240 requests, well inside the api.data.gov
# key's hourly limit (1,000), and about 540 members fill in over nine hourly runs.
BATCH = 60
# Stop starting new members after this long, so a slow API can't stretch the run.
TIME_BUDGET_SECONDS = 300
# States, DC, territories and the FEC's foreign/military codes: under 70 rows.
MAX_PAGES = 3


def ingest(client: Client, now: float | None = None) -> None:
    key = os.environ.get("FEC_API_KEY")
    if not key:
        log.warning("fec: FEC_API_KEY not set; skipping campaign finance")
        return
    now = time.time() if now is None else now
    due = to_fetch(candidates(), now)
    started = time.monotonic()
    fetched = 0
    for candidate_id in due[:BATCH]:
        if time.monotonic() - started > TIME_BUDGET_SECONDS:
            log.info("fec: time budget reached; the rest wait for the next run")
            break
        try:
            doc = fetch(client, key, candidate_id)
        except (httpx.HTTPError, ValueError) as e:
            if api_unavailable(e):
                log.error("fec: %s: %s; keeping saved files, stopping this run's batch", candidate_id, e)
                break
            # A problem with this candidate alone: skip it, so it can't hold up the rest.
            log.error("fec: %s: %s; keeping its saved file, going on", candidate_id, e)
            continue
        write_atomic(path_for(candidate_id), json.dumps(doc, sort_keys=True).encode())
        fetched += 1
    log.info("fec: fetched %d of %d due", fetched, len(due))


def api_unavailable(e: Exception) -> bool:
    """Whether an error means the API is down or limiting us (rate limit, server error,
    timeout or lost connection), so the rest of the batch would fail too. Other errors
    (a 4xx, a malformed response) are about one candidate."""
    if isinstance(e, httpx.HTTPStatusError):
        return e.response.status_code == 429 or e.response.status_code >= 500
    return isinstance(e, httpx.HTTPError)


def path_for(candidate_id: str) -> Path:
    return DIR / f"{candidate_id}.json"


def candidates() -> list[str]:
    """FEC candidate IDs of members of the Congress in session, sorted, one per member.
    An ID that isn't well formed is skipped: it goes into a URL and a file name."""
    in_congress = set(members_in_congress(CONGRESS))
    people, _, _ = legislators.parse_dir(RAW_DIR / "legislators")
    ids = {p["fec_candidate_id"] for p in people
           if p["bioguide_id"] in in_congress and isinstance(p.get("fec_candidate_id"), str)}
    return sorted(i for i in ids if FEC_ID.fullmatch(i))


def to_fetch(candidate_ids: list[str], now: float) -> list[str]:
    """The candidates whose file is missing or REFETCH_AFTER old, missing first, then oldest."""
    due = []
    for c in candidate_ids:
        path = path_for(c)
        mtime = path.stat().st_mtime if path.exists() else None
        if mtime is None or now - mtime >= REFETCH_AFTER.total_seconds():
            due.append((mtime is not None, mtime or 0.0, c))
    return [c for _, _, c in sorted(due)]


def fetch(client: Client, key: str, candidate_id: str) -> dict:
    """The saved document for one candidate: every election's totals, and the newest
    election's itemized individual contributions by state and latest report."""
    doc = _get(client, key, TOTALS_URL.format(candidate_id=candidate_id))
    totals = _results(doc, "totals")
    if (doc.get("pagination") or {}).get("pages", 1) not in (0, 1):
        raise ValueError("totals run past one page")
    # Election-period rows name their election in candidate_election_year; `cycle` is null.
    years = [t["candidate_election_year"] for t in totals
             if isinstance(t, dict) and type(t.get("candidate_election_year")) is int]
    by_state = None
    latest_filing = None
    if years:
        newest = max(years)
        latest_filing = _latest_filing(client, key, candidate_id, totals, newest)
        rows = []
        for page in range(1, MAX_PAGES + 1):
            doc = _get(client, key, BY_STATE_URL.format(candidate_id=candidate_id, cycle=newest, page=page))
            rows += _results(doc, "by-state")
            pages = (doc.get("pagination") or {}).get("pages")
            if not isinstance(pages, int) or page >= pages:
                break
        else:
            raise ValueError(f"by-state contributions run past {MAX_PAGES} pages")
        by_state = {"cycle": newest, "results": rows}
    return {"candidate_id": candidate_id, "totals": totals, "by_state": by_state, "latest_filing": latest_filing}


# The fields of a filing kept in the saved document.
FILING_FIELDS = ("committee_id", "form_type", "report_type_full", "coverage_start_date", "coverage_end_date",
                 "receipt_date", "file_number", "amendment_indicator", "pdf_url", "html_url", "fec_url")


def _latest_filing(client: Client, key: str, candidate_id: str, totals: list, year: int) -> dict | None:
    """The report the election's totals run through: the principal campaign committee's
    Form 3 whose coverage ends on the totals' coverage end date, the most recently received
    if more than one (an amendment). None when the totals have no end date, the candidate
    has no principal committee in the cycle the report falls in, or no report matches:
    the page then leaves out the filing date rather than show a wrong one. An amendment
    to an earlier report can be the newest filing, so the newest alone won't do."""
    row = next((t for t in totals if isinstance(t, dict) and t.get("candidate_election_year") == year), None)
    end = _day(row.get("coverage_end_date")) if row else None
    if not end:
        return None
    # The two-year cycle the report falls in: a senator's committee lists the cycles it
    # has filed in (2026), not the election its six-year totals are for (2030).
    cycle = int(end[:4]) + int(end[:4]) % 2
    committee_id = _principal_committee(client, key, candidate_id, cycle)
    if committee_id is None:
        return None
    doc = _get(client, key, FILINGS_URL.format(committee_id=committee_id, year=end[:4]))
    matches = [f for f in _results(doc, "filings")
               if isinstance(f, dict) and _day(f.get("coverage_end_date")) == end
               and isinstance(f.get("receipt_date"), str) and _day(f["receipt_date"])]
    if not matches:
        return None
    newest = max(matches, key=lambda f: _day(f["receipt_date"]))
    return {"election_year": year, **{k: newest.get(k) for k in FILING_FIELDS}}


def _principal_committee(client: Client, key: str, candidate_id: str, cycle: int) -> str | None:
    """The candidate's principal campaign committee (designation P) in a two-year cycle,
    or None. With more than one, the one that filed most recently."""
    doc = _get(client, key, COMMITTEES_URL.format(candidate_id=candidate_id))
    found = [c for c in _results(doc, "committees")
             if isinstance(c, dict) and isinstance(c.get("committee_id"), str)
             and COMMITTEE_ID.fullmatch(c["committee_id"])
             and isinstance(c.get("cycles"), list) and cycle in c["cycles"]]
    if not found:
        return None
    return max(found, key=lambda c: str(c.get("last_file_date") or ""))["committee_id"]


def _day(value) -> str | None:
    """YYYY-MM-DD from an OpenFEC date or date-time string, else None."""
    if not isinstance(value, str):
        return None
    try:
        return dt.date.fromisoformat(value[:10]).isoformat()
    except ValueError:
        return None


def _get(client: Client, key: str, url: str) -> dict:
    resp = client.get(url, headers={"X-Api-Key": key})
    resp.raise_for_status()
    doc = resp.json()
    if not isinstance(doc, dict):
        raise ValueError("FEC response is not a JSON object")
    return doc


def _results(doc: dict, what: str) -> list:
    results = doc.get("results")
    if not isinstance(results, list):
        raise ValueError(f"FEC {what} response has no 'results' list")
    return results
