"""Download House and Senate committee meetings from the Congress.gov API.

    /committee-meeting/{congress}                        every meeting, most recently updated first
    /committee-meeting/{congress}/{chamber}/{event_id}   one meeting: date, type, status, title,
                                                         committees, location

The list holds only IDs and update times, so each meeting new or changed since
the last run is fetched on its own and saved as
data/raw/committee_meetings/{congress}/{chamber}/{event_id}.json. Saved files
are kept after the meeting is past, so the site keeps its history.

Each run reads the list newest first, until it reaches the newest update time
saved in state.json by a complete earlier run (or, with no state, the updates of
the last BACKFILL days). A meeting whose saved file already has that update
time isn't fetched again. At most DETAIL_BUDGET meetings are fetched per run;
a run stopped early by the budget, a failure or a rate limit doesn't move the
mark, so the next run picks up where it left off.

A meeting that fails in MAX_TRIES runs (counting only its own failures: a 4xx
other than a rate limit, or a response that isn't the meeting; not a rate
limit, server error or connection failure, so an outage can't count) is given
up on with a warning, until the API lists it with a new update time, so one bad
meeting can't hold the mark back forever. The tries are kept in state.json
under "failures" and dropped once the mark passes them.

The next Congress's list is read too, as in yan.ingest.floor: meetings of the
new Congress are scheduled before CONGRESS changes. A list the API doesn't
have yet (HTTP 404, or no meetings) is skipped.

Committee meetings are secondary to votes: a failure is logged and the run goes
on. A list that fails (after the client's retries), or MAX_FAILURES_IN_A_ROW
meetings that fail, with no meeting fetched and no rate limit, fail the run, so a
change in the API or a bad key can't go unnoticed.

The API key is read from CONGRESS_API_KEY and sent only in the X-Api-Key
header, never in a URL. Without a key this step is skipped.
"""

import datetime as dt
import json
import logging
import os
import re

import httpx

from yan.config import CONGRESS, RAW_DIR
from yan.http import Client, write_atomic
from yan.ingest.floor import ordinal

log = logging.getLogger(__name__)

API = "https://api.congress.gov/v3"
LIST_URL = API + "/committee-meeting/{congress}?format=json&limit={limit}&offset={offset}"
DETAIL_URL = API + "/committee-meeting/{congress}/{chamber}/{event_id}?format=json"
PAGE_SIZE = 250  # the API maximum
MAX_LIST_PAGES = 20
# Congress.gov requests take about 2.5-4.6 s each in Actions, so 100 meetings is about 5
# minutes; the weekly sponsored refresh already uses most of the job's 75-minute timeout.
# The first backfill fills in over a few hourly runs.
DETAIL_BUDGET = 100
BACKFILL = dt.timedelta(days=30)
MAX_FAILURES_IN_A_ROW = 5
MAX_TRIES = 3
CHAMBERS = {"house", "senate", "nochamber"}
# Event IDs go into file names, so only digits are accepted.
EVENT_ID = re.compile(r"[0-9]{1,12}")
MEETINGS_CONGRESSES = (CONGRESS, CONGRESS + 1)


def raw_dir():
    return RAW_DIR / "committee_meetings"


def state_path():
    return raw_dir() / "state.json"


def meeting_path(congress: int, chamber: str, event_id: str):
    return raw_dir() / str(congress) / chamber / f"{event_id}.json"


def _when(value) -> dt.datetime | None:
    """An API update time such as 2026-12-01T21:18:43Z, or None if it isn't one."""
    if not isinstance(value, str):
        return None
    try:
        when = dt.datetime.fromisoformat(value.replace("Z", "+00:00"))
    except ValueError:
        return None
    return when if when.tzinfo else when.replace(tzinfo=dt.UTC)


def read_state() -> tuple[dict[str, str], dict[str, dict]]:
    """The marks (Congress -> update time) and the failures (congress/chamber/event ID ->
    {"update": update time, "tries": failed runs}) in state.json; what's malformed is dropped."""
    try:
        state = json.loads(state_path().read_text())
    except (FileNotFoundError, ValueError):
        return {}, {}
    if not isinstance(state, dict):
        return {}, {}
    marks = {k: v for k, v in state.items() if isinstance(v, str)}
    failures = state.get("failures") if isinstance(state.get("failures"), dict) else {}
    failures = {k: v for k, v in failures.items()
                if isinstance(v, dict) and isinstance(v.get("update"), str)
                and isinstance(v.get("tries"), int) and not isinstance(v.get("tries"), bool)}
    return marks, failures


def saved_update(path) -> str | None:
    """The updateDate in a saved meeting file, or None when there's no usable file."""
    try:
        meeting = json.loads(path.read_text()).get("committeeMeeting")
    except (FileNotFoundError, ValueError, AttributeError):
        return None
    return meeting.get("updateDate") if isinstance(meeting, dict) else None


def list_entry(entry) -> tuple[str, str, str, dt.datetime] | None:
    """(chamber, event ID, updateDate as given, updateDate parsed) of a list entry, or None
    (logged) when it's malformed."""
    if not isinstance(entry, dict):
        log.warning("committee meetings: skipping a list entry that isn't an object")
        return None
    chamber = entry.get("chamber")
    chamber = chamber.lower().replace(" ", "") if isinstance(chamber, str) else None
    event_id = str(entry.get("eventId", ""))
    update = entry.get("updateDate")
    when = _when(update)
    if chamber not in CHAMBERS or not EVENT_ID.fullmatch(event_id) or when is None:
        log.warning("committee meetings: skipping malformed list entry (chamber %r, eventId %r, updateDate %r)",
                    entry.get("chamber"), entry.get("eventId"), update)
        return None
    return chamber, event_id, update, when


def changed_meetings(client: Client, key: str, congress: int, since: dt.datetime) -> tuple[list, bool]:
    """List entries updated after `since`, newest first, and whether the list was read to
    `since` (False when it ran past MAX_LIST_PAGES). A list the API doesn't have yet is
    empty. Relies on the list's newest-first order, which each page is checked against.
    The list ends where the response gives no next page (not at a short page, so a lower
    page cap in the API can't end it early)."""
    entries, previous = [], None
    for page in range(MAX_LIST_PAGES):
        url = LIST_URL.format(congress=congress, limit=PAGE_SIZE, offset=page * PAGE_SIZE)
        resp = client.get(url, headers={"X-Api-Key": key})
        if resp.status_code == 404 and page == 0:
            log.info("committee meetings: no list for the %s Congress yet", ordinal(congress))
            return [], True
        resp.raise_for_status()
        doc = resp.json()
        listed = doc.get("committeeMeetings") if isinstance(doc, dict) else None
        if not isinstance(listed, list):
            raise ValueError(f"committee meetings: {congress} list page {page} has no committeeMeetings")
        for raw in listed:
            entry = list_entry(raw)
            if entry is None:
                continue
            when = entry[3]
            if previous is not None and when > previous:
                raise ValueError(f"committee meetings: {congress} list isn't newest first")
            previous = when
            if when <= since:
                return entries, True
            entries.append(entry)
        pagination = doc.get("pagination")
        if not listed or not (isinstance(pagination, dict) and pagination.get("next")):
            return entries, True
    log.warning("committee meetings: %d list read %d pages without reaching %s", congress, MAX_LIST_PAGES,
                since.isoformat())
    return entries, False


def fetch_meeting(client: Client, key: str, congress: int, chamber: str, event_id: str) -> bytes:
    resp = client.get(DETAIL_URL.format(congress=congress, chamber=chamber, event_id=event_id),
                      headers={"X-Api-Key": key})
    resp.raise_for_status()
    meeting = resp.json().get("committeeMeeting")
    if not isinstance(meeting, dict) or str(meeting.get("eventId")) != event_id:
        raise ValueError(f"committee meetings: {chamber} {event_id} response has no matching committeeMeeting")
    return resp.content


def ingest(client: Client, now: dt.datetime | None = None) -> None:
    key = os.environ.get("CONGRESS_API_KEY")
    if not key:
        log.warning("committee meetings: CONGRESS_API_KEY not set; skipping")
        return
    now = now or dt.datetime.now(dt.UTC)
    state, failures = read_state()
    budget = DETAIL_BUDGET
    fetched = failed = in_a_row = lists_failed = 0
    rate_limited = False
    for congress in MEETINGS_CONGRESSES:
        mark = _when(state.get(str(congress)))
        since = mark or now - BACKFILL
        try:
            entries, complete = changed_meetings(client, key, congress, since)
        except (httpx.HTTPError, ValueError) as e:
            status = getattr(getattr(e, "response", None), "status_code", None)
            log.warning("committee meetings: %d list failed (%s, HTTP %s); skipping", congress,
                        type(e).__name__, status)
            rate_limited = rate_limited or status == 429
            lists_failed += status != 429
            continue
        for chamber, event_id, update, when in entries:
            path = meeting_path(congress, chamber, event_id)
            # Compared as times, so a difference in how the list and the meeting write the
            # same time can't make every meeting look changed.
            saved = _when(saved_update(path))
            if saved is not None and saved >= when:
                continue
            failure_key = f"{congress}/{chamber}/{event_id}"
            if failures.get(failure_key, {}).get("update") != update:
                failures.pop(failure_key, None)
            if failures.get(failure_key, {}).get("tries", 0) >= MAX_TRIES:
                continue  # given up on (logged when it happened) until it's updated again
            if budget <= 0 or rate_limited or in_a_row >= MAX_FAILURES_IN_A_ROW:
                complete = False
                break
            budget -= 1
            try:
                content = fetch_meeting(client, key, congress, chamber, event_id)
            except (httpx.HTTPError, ValueError) as e:
                status = getattr(getattr(e, "response", None), "status_code", None)
                log.warning("committee meetings: %s %s failed (%s, HTTP %s)", chamber, event_id,
                            type(e).__name__, status)
                failed += 1
                in_a_row += 1
                rate_limited = rate_limited or status == 429
                # Only a failure of the meeting itself counts as a try: a client error
                # (4xx) or a response that isn't the meeting. A rate limit, server error
                # or connection failure is the API's, so an outage can't use up the tries.
                if not (isinstance(e, ValueError) or (status is not None and 400 <= status < 500 and status != 429)):
                    complete = False
                    continue
                tries = failures.get(failure_key, {}).get("tries", 0) + 1
                failures[failure_key] = {"update": update, "tries": tries}
                if tries < MAX_TRIES:
                    complete = False
                else:
                    log.warning("committee meetings: giving up on %s %s after %d runs, until it's updated",
                                chamber, event_id, tries)
                continue
            failures.pop(failure_key, None)
            write_atomic(path, content)
            fetched += 1
            in_a_row = 0
        # Move the mark only past a list read in full with every changed meeting saved.
        if complete and entries:
            state[str(congress)] = entries[0][2]
        elif complete and mark is None:
            state[str(congress)] = since.strftime("%Y-%m-%dT%H:%M:%SZ")
        log.info("committee meetings: %d: %d changed since %s%s", congress, len(entries),
                 since.strftime("%Y-%m-%dT%H:%M:%SZ"), "" if complete else " (more next run)")
    # A failure the mark has passed is never listed again.
    for failure_key, failure in list(failures.items()):
        mark = _when(state.get(failure_key.split("/")[0]))
        when = _when(failure["update"])
        if mark is not None and (when is None or when <= mark):
            del failures[failure_key]
    write_atomic(state_path(), json.dumps({**state, "failures": failures} if failures else state,
                                          sort_keys=True).encode())
    log.info("committee meetings: %d fetched, %d failed, %d lists failed", fetched, failed, lists_failed)
    if rate_limited or fetched:
        return
    # A list that fails (a bad key, a list out of order, a changed response) would
    # otherwise leave the data stale with only a warning.
    if lists_failed:
        raise RuntimeError(f"committee meetings: {lists_failed} lists failed and no meetings were fetched")
    if failed >= MAX_FAILURES_IN_A_ROW:
        raise RuntimeError(f"committee meetings: {failed} meetings failed and none were fetched")
