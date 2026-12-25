"""Download quarterly lobbying reports (LD-2) from LDA.gov, for bill pages.

Lobbying reports name the bills they cover only in free text (each lobbying
activity's description), so there is no way to ask the API for one bill's
reports: this step downloads every quarterly report for the years of the
Congresses on the site, and staging finds the bill numbers in them.

The LDA.gov API lists filings 25 a page. Reports, late reports and amendments
are all read the same way, in the order they were posted: each request asks
for filings posted at or after the newest posting time seen so far (the
cursor). Several filings can share one second, so when a whole page has the
cursor's time the next request takes the next page of the same query instead.
Filings seen twice (the cursor's own second is read again) are saved once.

Only quarterly reports, their amendments and terminations are kept, trimmed to
what bill pages use: the filing's ID, type, year, quarter, posting time and
document link, its client and registrant, and each activity's issue code and
description. They are saved by the month they were posted, as
data/raw/lda/filings/{YYYY-MM}.json, keyed by filing ID; the cursor is saved in
data/raw/lda/cursor.json after them, every CHECKPOINT requests, so a run cut
off partway keeps what it fetched.

LDA.gov allows 15 requests a minute without a key and 120 with one. An API key
from LDA_API_KEY, if set, goes only in the Authorization header. Each run stops
starting requests after TIME_BUDGET_SECONDS: catching up on a Congress takes
about 7,000 requests, so it fills in over several hourly runs. A failed request
is logged as an error and ends the run, keeping what was saved, so the hourly
votes aren't held up.
"""

import datetime as dt
import json
import logging
import os
import re
import time
from pathlib import Path
from urllib.parse import urlencode

import httpx

from yan.config import CONGRESSES, RAW_DIR
from yan.http import Client, write_atomic

log = logging.getLogger(__name__)

API = "https://lda.gov/api/v1/filings/"
DIR = RAW_DIR / "lda"
# Seconds between requests: 15 a minute without a key, 120 with one, with a margin.
DELAY_ANONYMOUS = 4.2
DELAY_WITH_KEY = 0.55
# Stop starting new requests after this long, so a slow API can't stretch the run.
TIME_BUDGET_SECONDS = 300
# Save the filings fetched so far, and the cursor, every this many requests.
CHECKPOINT = 40
# Quarterly report types: Q1-Q4 reports, 1A-4A amendments, 1T-4T terminations and
# 1@-4@ termination amendments, each with a "Y" form for a filing with no activity.
# A no-activity amendment matters too: it replaces the report it amends.
QUARTERLY = re.compile(r"(?:Q[1-4]|[1-4][AT@])Y?")
# A posting time as LDA.gov writes it, with optional fractional seconds.
POSTED = re.compile(r"\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,6})?(?:Z|[+-]\d{2}:\d{2})", re.ASCII)
# What is kept of a filing's registrant and client.
PARTY_FIELDS = ("id", "name")


def ingest(client: Client) -> None:
    key = os.environ.get("LDA_API_KEY") or None
    headers = {"Authorization": f"Token {key}"} if key else None
    delay = DELAY_WITH_KEY if key else DELAY_ANONYMOUS
    years = tracked_years()
    cursor = load_cursor() or start_cursor(years)
    page, pending, requests, kept = 1, {}, 0, 0
    caught_up = False
    started = last_request = time.monotonic()
    while time.monotonic() - started < TIME_BUDGET_SECONDS:
        wait = delay - (time.monotonic() - last_request)
        if requests and wait > 0:
            time.sleep(wait)
        try:
            doc = fetch_page(client, headers, cursor, page)
        except (httpx.HTTPError, ValueError) as e:
            log.error("lda: %s; keeping saved filings, stopping this run", e)
            break
        finally:
            last_request = time.monotonic()
        requests += 1
        results = doc["results"]
        for filing in results:
            if keep(filing, years):
                pending[filing["filing_uuid"]] = trim(filing)
        if results:
            newest = results[-1]["dt_posted"]
            # A page that didn't get past the cursor's second: take the query's next page.
            page, cursor = (page + 1, cursor) if newest == cursor else (1, newest)
        if not results or not doc.get("next"):
            caught_up = True
            break
        if requests % CHECKPOINT == 0:
            kept += save(pending, cursor)
            pending = {}
    kept += save(pending, cursor)
    log.info("lda: %d requests, %d quarterly reports saved, posted through %s%s",
             requests, kept, cursor, "; caught up" if caught_up else "")


def tracked_years() -> set[int]:
    """The calendar years of the Congresses on the site: a report's filing_year."""
    return {year for sessions in CONGRESSES.values() for year in sessions.values()}


def start_cursor(years: set[int]) -> str:
    """Where a first run starts: midnight Eastern on Jan. 1 of the first tracked year.
    The fourth-quarter reports of the year before arrive in January too, and are skipped
    by filing year."""
    return f"{min(years)}-01-01T00:00:00-05:00"


def cursor_path() -> Path:
    return DIR / "cursor.json"


def load_cursor() -> str | None:
    """The saved posting time to resume from, or None when there's none (or it's unreadable)."""
    path = cursor_path()
    if not path.exists():
        return None
    try:
        value = json.loads(path.read_bytes()).get("posted_after")
        return value if _is_time(value) else None
    except (ValueError, AttributeError):
        log.warning("lda: %s isn't a cursor; starting over", path.name)
        return None


def fetch_page(client: Client, headers: dict | None, cursor: str, page: int) -> dict:
    """One page of filings posted at or after cursor, oldest first. Raises ValueError for a
    response that isn't a page of filings, so it can't move the cursor somewhere wrong."""
    query = urlencode({"filing_dt_posted_after": cursor, "ordering": "dt_posted", "page_size": 25, "page": page})
    resp = client.get(f"{API}?{query}", headers=headers)
    resp.raise_for_status()
    doc = resp.json()
    if not isinstance(doc, dict) or not isinstance(doc.get("results"), list):
        raise ValueError("LDA.gov response has no 'results' list")
    for filing in doc["results"]:
        if not (isinstance(filing, dict) and isinstance(filing.get("filing_uuid"), str)
                and _is_time(filing.get("dt_posted"))):
            raise ValueError("LDA.gov filing has no filing_uuid or dt_posted")
    return doc


def keep(filing: dict, years: set[int]) -> bool:
    """Whether a filing is a quarterly report for a tracked year."""
    return (isinstance(filing.get("filing_type"), str) and QUARTERLY.fullmatch(filing["filing_type"]) is not None
            and type(filing.get("filing_year")) is int and filing["filing_year"] in years)


def trim(filing: dict) -> dict:
    """The parts of a filing bill pages use."""
    def party(value):
        return {k: value.get(k) for k in PARTY_FIELDS} if isinstance(value, dict) else None

    activities = filing.get("lobbying_activities")
    return {
        "filing_uuid": filing["filing_uuid"],
        "filing_type": filing.get("filing_type"),
        "filing_year": filing.get("filing_year"),
        "filing_period": filing.get("filing_period"),
        "dt_posted": filing["dt_posted"],
        "filing_document_url": filing.get("filing_document_url"),
        "registrant": party(filing.get("registrant")),
        "client": party(filing.get("client")),
        "lobbying_activities": [
            {"general_issue_code": a.get("general_issue_code"), "description": a.get("description")}
            for a in activities if isinstance(a, dict)
        ] if isinstance(activities, list) else [],
    }


def month_path(month: str) -> Path:
    return DIR / "filings" / f"{month}.json"


def save(filings: dict[str, dict], cursor: str) -> int:
    """Merge filings into their posting month's file, then save the cursor (after, so a
    run cut off between the two only reads some filings again). Returns how many."""
    by_month: dict[str, dict] = {}
    for uuid, filing in filings.items():
        by_month.setdefault(filing["dt_posted"][:7], {})[uuid] = filing
    for month, new in sorted(by_month.items()):
        path = month_path(month)
        saved = {}
        if path.exists():
            try:
                saved = json.loads(path.read_bytes())["filings"]
            except (ValueError, KeyError, TypeError):
                log.warning("lda: %s is unreadable; replacing it", path.name)
        saved.update(new)
        write_atomic(path, json.dumps({"filings": saved}, sort_keys=True).encode())
    write_atomic(cursor_path(), json.dumps({"posted_after": cursor}).encode())
    return len(filings)


def _is_time(value) -> bool:
    """A posting time with its UTC offset, as LDA.gov gives them ("2026-10-20T12:00:01-04:00").
    Only that form: its first seven characters name the month's file, and fromisoformat alone
    would also take compact or week forms ("20261020T120001-0400")."""
    if not isinstance(value, str) or not POSTED.fullmatch(value):
        return False
    try:
        return dt.datetime.fromisoformat(value).tzinfo is not None
    except ValueError:
        return False
