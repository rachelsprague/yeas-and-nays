"""Download members' campaign finance totals from the FEC API, for member pages.

For each member of the Congress in session with an FEC candidate ID (from
congress-legislators), two requests to the FEC's OpenFEC API:

- /candidate/{id}/totals/ with election_full=true: one row per election the
  candidate ran in, totaling the candidate's authorized committees over the
  whole election period (two years for the House, six for the Senate):
  receipts, disbursements, cash on hand, and receipts by FEC source category.
- /schedules/schedule_a/by_state/by_candidate/ for the newest election with
  totals: itemized individual contributions by the contributor's state.
  These come from the FEC's processed records, which lag the filed totals.

Both are saved together as data/raw/fec/{candidate ID}.json. Filings arrive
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
DIR = RAW_DIR / "fec"
REFETCH_AFTER = dt.timedelta(days=7)
# Two requests a member: 60 members is 120 requests, well inside the api.data.gov
# key's hourly limit, and about 540 members fill in over nine hourly runs.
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
    election's itemized individual contributions by state."""
    doc = _get(client, key, TOTALS_URL.format(candidate_id=candidate_id))
    totals = _results(doc, "totals")
    if (doc.get("pagination") or {}).get("pages", 1) not in (0, 1):
        raise ValueError("totals run past one page")
    # Election-period rows name their election in candidate_election_year; `cycle` is null.
    years = [t["candidate_election_year"] for t in totals
             if isinstance(t, dict) and type(t.get("candidate_election_year")) is int]
    by_state = None
    if years:
        newest = max(years)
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
    return {"candidate_id": candidate_id, "totals": totals, "by_state": by_state}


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
