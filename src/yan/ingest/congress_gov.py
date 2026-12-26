"""Download bill details, CRS summaries, actions and text versions, and Senate amendments'
sponsors, from the Congress.gov API.

For every bill or resolution with a recorded vote, found by parsing the
House and Senate roll calls already in data/raw/ (so run this after those
ingesters), fetches:

    /bill/{congress}/{type}/{number}            sponsor, cosponsor count, introduced date
    /bill/{congress}/{type}/{number}/summaries  Congressional Research Service summaries
    /bill/{congress}/{type}/{number}/actions    every recorded action (paged), newest first
    /bill/{congress}/{type}/{number}/text       each official text version, with links to it

All change over time (cosponsors are added; CRS writes summaries days to
weeks after each version of a bill; actions are added as a bill moves; each
chamber's passage adds a text version), so
each file is re-fetched once it's a week old, and for any bill voted on in the
last week. A bill's actions are also re-fetched every run while they show it
presented to the President (within PRESIDENT_WATCH_DAYS) with no signing, veto
or pocket veto yet, so the outcome shows the run after Congress.gov records
it. Bill files of a Congress that ended more than REFRESH_AFTER_END ago are
fetched only when missing. Missing actions and text files of bills not voted
on in the last week are fetched at most BACKFILL_PER_RUN of each kind per run
(so adding a kind doesn't fetch it for every bill at once). A bill the
API doesn't have yet (HTTP 404; a measure can get a floor vote the day it's
filed, before Congress.gov lists it) is logged and skipped, and tried again next
run. So is a bill whose request still times out or loses its connection after
the client's retries (a slow or unreachable API shouldn't hold back the vote
posts); MAX_FAILURES_IN_A_ROW of those in a row, or MAX_UNREACHABLE_BILLS in
all, stop the run's bill fetches and skip its member lists. Any other error
fails the run. Since a skipped bill doesn't fail the run, each run then lists
the voted bills whose details or summaries file is over OVERDUE_DAYS past due (never saved,
or not refreshed on schedule) in one warning on the Actions run page.

For every Senate amendment with a roll call on it (or on a motion about it), found the
same way, fetches /amendment/{congress}/samdt/{number} once, for its sponsor: a sponsor
doesn't change, so a saved file is never fetched again (see ingest_amendments).

For every member who served in a Congress on the site, also fetches
/member/{bioguide_id}/sponsored-legislation (every bill and resolution they
introduced, all Congresses, paged) and saves one file per Congress on the site
they served in, with that Congress's items. A member's list is re-fetched
weekly while they served in the Congress in session or one that ended less
than REFRESH_AFTER_END ago; otherwise only when a Congress's file is missing.
Likewise /member/{bioguide_id}/cosponsored-legislation,
which runs to thousands of items (dozens of pages) for long-serving members
and isn't sorted by Congress, so every page is read. A list whose count
changes between its first and last page (a bill added or removed mid-fetch)
is fetched once more. To keep each hourly run
inside the job's timeout, a run fetches cosponsored lists, stalest first, only
until it has used COSPONSORED_REQUEST_BUDGET requests or
COSPONSORED_TIME_BUDGET (the list in progress is finished, so a run can go
over by one list), and fetches none when the process has already run
SKIP_COSPONSORED_AFTER (the weekly sponsored refresh). A list that fails is
logged and skipped, and retried next run. A rate limit (HTTP 429) or
MAX_FAILURES_IN_A_ROW failures in a row stop the run's cosponsored lists early.
If the lists stop after MAX_FAILURES_IN_A_ROW failures with none fetched (not
on a rate limit or a timeout or network error), the run fails, so a change in
the API can't go unnoticed.
Sponsored lists follow the same skip, stop and fail rules, with no budget.

The API key is read from CONGRESS_API_KEY and sent only in the X-Api-Key
header, never in a URL. Without a key this step is skipped.
"""

import datetime as dt
import json
import logging
import os
import re
import time

import httpx

import yan
from yan.config import CONGRESS, CONGRESSES, RAW_DIR, recently_ended
from yan.http import TRANSIENT_ERRORS, Client, write_atomic
from yan.measures import parse_measure
from yan.stage import house, legislators, senate

log = logging.getLogger(__name__)

API = "https://api.congress.gov/v3"
BILL_URL = API + "/bill/{congress}/{bill_type}/{bill_number}?format=json"
SUMMARIES_URL = API + "/bill/{congress}/{bill_type}/{bill_number}/summaries?format=json"
ACTIONS_URL = API + "/bill/{congress}/{bill_type}/{bill_number}/actions?format=json&limit=250&offset={offset}"
# Endpoint URL, raw subdirectory, and the key every valid response must have.
TEXT_URL = API + "/bill/{congress}/{bill_type}/{bill_number}/text?format=json&limit=250"
ENDPOINTS = [(BILL_URL, "bills", "bill"), (SUMMARIES_URL, "summaries", "summaries"),
             (ACTIONS_URL, "actions", "actions"), (TEXT_URL, "text", "textVersions")]
AMENDMENT_URL = API + "/amendment/{congress}/samdt/{number}?format=json"
# Senate amendments fetched per run, most recently voted on first, so the first run
# (about 170 for the 119th) doesn't fetch them all at once.
AMENDMENTS_PER_RUN = 100
# Missing files of each of these kinds fetched per run for bills not voted on recently, so
# filling them in for every bill at once (one request each) doesn't push a run past its timeout.
BACKFILL_PER_RUN = {"actions": 100, "text": 100}
MEMBER_LIST_URL = API + "/member/{bioguide_id}/{endpoint}?format=json&limit={limit}&offset={offset}"
PAGE_SIZE = 250  # the API maximum
REFETCH_AFTER = dt.timedelta(days=7)
RECENT_VOTE_DAYS = 7
# A bill presented to the President has its actions refetched every run until they show it
# became law or was vetoed, so the outcome shows within a run of Congress.gov recording it,
# not up to a week later. The President has 10 days (Sundays excepted) and Congress.gov
# records the outcome days after it; past this many days the bill goes back to weekly.
PRESIDENT_WATCH_DAYS = 30
# Per run, cosponsored lists stop starting once either budget is used. Member-list requests
# take about 2.5-4.6 s each in Actions, so the time budget usually binds first. The first
# fill takes a day or two of hourly runs; then lists refresh weekly.
COSPONSORED_REQUEST_BUDGET = 300
COSPONSORED_TIME_BUDGET = dt.timedelta(minutes=10)
# The weekly sponsored refresh alone takes about 45 minutes; skip cosponsored lists on that
# run so the job stays inside its 75-minute timeout.
SKIP_COSPONSORED_AFTER = dt.timedelta(minutes=30)
# This many member lists failing one after another means the API is down or has
# changed; the rest wait for the next run.
MAX_FAILURES_IN_A_ROW = 3
# Each voted bill that times out can take minutes (retries included), so after this many
# in a run, in a row or not, the rest of the bills wait for the next run.
MAX_UNREACHABLE_BILLS = 6
# A bill details file this many days past due (see overdue_bills) means its fetches have
# been failing for days: an outage, or a measure Congress.gov never lists (a bad parse?).
OVERDUE_DAYS = 3
# Overdue bills named in the run page's warning; the log names them all.
OVERDUE_NAMED = 10


def raw_path(congress: int, bill_type: str, bill_number: str, kind: str = "summaries"):
    return RAW_DIR / "congress_gov" / str(congress) / kind / f"{bill_type}{bill_number}.json"


def voted_bills(*, s_votes: list[dict] | None = None) -> dict[tuple[int, str, str], dt.date]:
    """Every (congress, bill_type, bill_number) with a recorded vote -> its latest vote date.
    Bill numbers restart each Congress, so the Congress comes from the vote itself.
    Pass the parsed Senate votes to skip parsing them again."""
    latest: dict[tuple[int, str, str], dt.date] = {}
    h_votes, _ = house.parse_dir(RAW_DIR / "house")
    if s_votes is None:
        s_votes, _ = senate.parse_dir(RAW_DIR / "senate")
    rows = [(v["congress"], v["legis_num"], dt.datetime.strptime(v["action_date"], "%d-%b-%Y").date())
            for v in h_votes]
    rows += [(v["congress"], senate.measure_voted_on(v),
              dt.datetime.strptime(v["vote_date"], "%B %d, %Y, %I:%M %p").date()) for v in s_votes]
    for congress, measure, date in rows:
        bill = parse_measure(measure)
        if bill and date > latest.get(key := (int(congress), *bill), dt.date.min):
            latest[key] = date
    return latest


def amendment_path(congress: int, number: str):
    return RAW_DIR / "congress_gov" / str(congress) / "amendments" / f"samdt{number}.json"


# A Senate roll call's amendment number, as the Senate records it ("S.Amdt. 2963").
SENATE_AMENDMENT = re.compile(r"S\.Amdt\. ([0-9]{1,5})")


def voted_senate_amendments(*, s_votes: list[dict] | None = None) -> dict[tuple[int, str], dt.date]:
    """Every (congress, number) of a Senate amendment with a roll call on it, or on a motion
    about it -> its latest vote date. Pass the parsed Senate votes to skip parsing them again."""
    latest: dict[tuple[int, str], dt.date] = {}
    if s_votes is None:
        s_votes, _ = senate.parse_dir(RAW_DIR / "senate")
    for v in s_votes:
        match = SENATE_AMENDMENT.fullmatch((v["amendment_number"] or "").strip())
        if not match:
            continue
        date = dt.datetime.strptime(v["vote_date"], "%B %d, %Y, %I:%M %p").date()
        key = (int(v["congress"]), match.group(1))
        if date > latest.get(key, dt.date.min):
            latest[key] = date
    return latest


def ingest_amendments(client: Client, key: str, amendments: dict[tuple[int, str], dt.date]) -> None:
    """Fetch each voted Senate amendment's details (for its sponsor) once: an amendment's
    sponsor doesn't change, so a saved file is never fetched again. Missing ones are fetched
    most recently voted first, AMENDMENTS_PER_RUN per run. An amendment the API doesn't have
    yet (HTTP 404) or whose request times out is skipped and tried next run;
    MAX_FAILURES_IN_A_ROW timeouts in a row stop the run's amendment fetches. Any other
    error fails the run."""
    missing = sorted((item for item in amendments.items() if not amendment_path(*item[0]).exists()),
                     key=lambda item: (-item[1].toordinal(), item[0]))
    fetched = not_yet = in_a_row = 0
    for (congress, number), _ in missing[:AMENDMENTS_PER_RUN]:
        url = AMENDMENT_URL.format(congress=congress, number=number)
        try:
            resp = client.get(url, headers={"X-Api-Key": key})
            resp.raise_for_status()
        except TRANSIENT_ERRORS as e:
            in_a_row += 1
            log.warning("congress.gov: %d/samdt%s failed (%s); trying again next run",
                        congress, number, type(e).__name__)
            if in_a_row >= MAX_FAILURES_IN_A_ROW:
                log.warning("congress.gov: %d amendments failed in a row; stopping amendment fetches "
                            "for this run", in_a_row)
                break
            continue
        except httpx.HTTPStatusError as e:
            if e.response.status_code != 404:
                raise
            not_yet += 1
            in_a_row = 0
            log.warning("congress.gov: %d/samdt%s not found (HTTP 404); trying again next run", congress, number)
            continue
        in_a_row = 0
        if not isinstance(resp.json().get("amendment"), dict):
            raise ValueError(f"congress.gov samdt{number}: response has no 'amendment'")
        write_atomic(amendment_path(congress, number), resp.content)
        fetched += 1
    log.info("congress.gov: %d Senate amendments with votes, %d missing, %d fetched, %d not on Congress.gov yet",
             len(amendments), len(missing), fetched, not_yet)


def fetch_actions(client: Client, key: str, congress: int, bill_type: str, bill_number: str) -> bytes:
    """Every page of a bill's actions (newest first), saved as one response: the first
    page's request, every action, and the count. A response without actions raises, and so
    does a later page without a count, which could hide a list cut short, or with a count
    that differs from the first page's (actions added mid-fetch shift the pages, so one
    could repeat or be skipped); the next run fetches the list again. A first page without
    a count is the whole list."""
    actions, offset, doc, first_count = [], 0, None, None
    while True:
        url = ACTIONS_URL.format(congress=congress, bill_type=bill_type, bill_number=bill_number, offset=offset)
        resp = client.get(url, headers={"X-Api-Key": key})
        resp.raise_for_status()
        page = resp.json()
        if not isinstance(page.get("actions"), list):
            raise ValueError(f"congress.gov {bill_type}{bill_number}: response has no 'actions'")
        count = (page.get("pagination") or {}).get("count")
        if (not isinstance(count, int) or isinstance(count, bool)) and offset > 0:
            raise ValueError(f"congress.gov {bill_type}{bill_number}: actions page has no pagination count")
        if offset == 0:
            first_count = count
        elif count != first_count:
            raise ValueError(f"congress.gov {bill_type}{bill_number}: actions count changed "
                             f"from {first_count} to {count} between pages")
        doc = doc or page
        actions += page["actions"]
        offset += PAGE_SIZE
        if not page["actions"] or not isinstance(count, int) or offset >= count:
            break
    return json.dumps({**doc, "actions": actions}, sort_keys=True).encode()


def members_by_congress() -> dict[str, list[int]]:
    """Bioguide ID -> the Congresses on the site (CONGRESSES) the member served in, oldest
    first, for everyone who served in at least one."""
    served: dict[str, list[int]] = {}
    for congress in sorted(CONGRESSES):
        for bioguide_id in members_in_congress(congress):
            served.setdefault(bioguide_id, []).append(congress)
    return served


def members_in_congress(congress: int = CONGRESS) -> list[str]:
    """Bioguide IDs of everyone with a House or Senate term overlapping a Congress.
    A term with no end date is treated as ongoing, and one with no start date as having
    started before the Congress. A date that doesn't parse is logged and treated as
    missing, so one bad row can't stop the ingest or drop a sitting member."""
    sessions = CONGRESSES[congress]
    start = dt.date(sessions[1], 1, 3)
    end = dt.date(sessions[2] + 1, 1, 3)
    _, terms, _ = legislators.parse_dir(RAW_DIR / "legislators")
    members = set()
    for t in terms:
        term_start = _term_date(t, "term_start", dt.date.min)
        term_end = _term_date(t, "term_end", dt.date.max)
        if term_start < end and term_end > start:
            members.add(t["bioguide_id"])
    return sorted(members)


def _term_date(term: dict, field: str, missing: dt.date) -> dt.date:
    value = term.get(field)
    if not value:
        return missing
    try:
        return dt.date.fromisoformat(value)
    except (TypeError, ValueError):
        log.warning("congress.gov: %r has a malformed %s %r; treating it as missing",
                    term["bioguide_id"], field, value)
        return missing


def sponsored_path(bioguide_id: str, congress: int = CONGRESS):
    return RAW_DIR / "congress_gov" / str(congress) / "sponsored" / f"{bioguide_id}.json"


def cosponsored_path(bioguide_id: str, congress: int = CONGRESS):
    return RAW_DIR / "congress_gov" / str(congress) / "cosponsored" / f"{bioguide_id}.json"


def list_needs_fetch(path, congress: int, today: dt.date) -> bool:
    """Whether one Congress's member-list file needs fetching: weekly for the Congress in
    session or one that ended less than REFRESH_AFTER_END ago, else only when missing."""
    if congress == CONGRESS or recently_ended(CONGRESSES[congress], today):
        return needs_fetch(path, dt.date.min, today)
    return not path.exists()


def fetch_sponsored(client: Client, key: str, bioguide_id: str) -> tuple[dict, int]:
    return fetch_member_list(client, key, bioguide_id, "sponsored")


def fetch_cosponsored(client: Client, key: str, bioguide_id: str) -> tuple[dict, int]:
    return fetch_member_list(client, key, bioguide_id, "cosponsored")


def fetch_member_list(client: Client, key: str, bioguide_id: str, kind: str) -> tuple[dict, int]:
    """Every page of a member's sponsored or cosponsored legislation, keeping the bills and
    resolutions of the Congresses on the site (amendments, which have no bill type, are
    dropped), and the number of requests it took. split_lists() makes one list per Congress.

    Pages are by offset, so a bill added or removed mid-fetch shifts the list: an item can
    repeat across a page boundary (repeats are dropped) or be skipped. So if the count on
    the last page differs from the first page's, the list is fetched once more, and that
    second result is kept even if its count changed too (logged). An item that moves
    without changing the count can't be seen this way. An empty page ends the list only
    if that page's count says the list ends there.

    A response that isn't the expected shape raises ValueError. Any error carries the
    number of requests made, the failed one and an earlier pass's included, as `requests`."""
    requests = 0
    try:
        for attempt in (1, 2):
            items, first_count, last_count, made = _fetch_member_list_pages(client, key, bioguide_id, kind)
            requests += made
            if first_count == last_count:
                break
            if attempt == 1:
                log.info("congress.gov member %s: %s list count changed from %d to %d mid-fetch; "
                         "fetching it again", bioguide_id, kind, first_count, last_count)
            else:
                log.warning("congress.gov member %s: %s list count changed from %d to %d again; "
                            "keeping this fetch", bioguide_id, kind, first_count, last_count)
    except Exception as e:
        e.requests = requests + getattr(e, "requests", 0)
        raise
    return {"bioguideId": bioguide_id, f"{kind}Legislation": items}, requests


def split_lists(doc: dict, kind: str, congresses: list[int]) -> dict[int, dict]:
    """A fetched member list as one list per Congress -> {congress: list}, each saved as
    its own file, with a Congress that has no items getting an empty list."""
    list_key = f"{kind}Legislation"
    return {c: {"bioguideId": doc["bioguideId"], "congress": c,
                list_key: [item for item in doc[list_key] if item.get("congress") == c]}
            for c in congresses}


def _fetch_member_list_pages(client: Client, key: str, bioguide_id: str, kind: str) -> tuple[list, int, int, int]:
    """One pass over a member list's pages: (the site's Congresses' items, the first page's count,
    the last page's count, requests made). Errors carry their pass's requests."""
    list_key = f"{kind}Legislation"
    items, seen, offset, total, first_count, requests = [], set(), 0, None, None, 0
    try:
        while total is None or offset < total:
            url = MEMBER_LIST_URL.format(bioguide_id=bioguide_id, endpoint=f"{kind}-legislation",
                                         limit=PAGE_SIZE, offset=offset)
            requests += 1
            resp = client.get(url, headers={"X-Api-Key": key})
            resp.raise_for_status()
            total, page = _member_list_page(resp.json(), list_key, bioguide_id, first=offset == 0)
            if first_count is None:
                first_count = total
            for item in page:
                bill = (item.get("congress"), item.get("type"), item.get("number"))
                if item.get("congress") in CONGRESSES and item.get("type") and bill not in seen:
                    seen.add(bill)
                    items.append(item)
            if not page:
                # Each page's count is current, so a list that shrank between requests
                # ends here; an empty page short of its own count would cut the list short.
                if total > offset:
                    raise ValueError(f"congress.gov member {bioguide_id}: empty page at offset "
                                     f"{offset} of {total}")
                break
            offset += PAGE_SIZE
    except Exception as e:
        e.requests = requests
        raise
    return items, first_count, total, requests


def _member_list_page(doc, list_key: str, bioguide_id: str, first: bool) -> tuple[int, list[dict]]:
    """A member-list response's total item count and its page of items, or ValueError if
    it isn't shaped like one. An empty first page with no pagination is an empty list;
    on a later page, missing pagination could hide a list cut short, so it raises."""
    where = f"congress.gov member {bioguide_id}"
    if not isinstance(doc, dict) or list_key not in doc:
        raise ValueError(f"{where}: response has no {list_key}")
    pagination, page = doc.get("pagination"), doc[list_key]
    if not isinstance(page, list) or not all(isinstance(item, dict) for item in page):
        raise ValueError(f"{where}: {list_key} isn't a list of objects")
    if first and pagination is None and not page:
        return 0, page
    count = pagination.get("count") if isinstance(pagination, dict) else None
    if not isinstance(count, int) or isinstance(count, bool):
        raise ValueError(f"{where}: response has no pagination count")
    return count, page


def needs_fetch(path, last_vote: dt.date, today: dt.date) -> bool:
    if not path.exists():
        return True
    if (today - last_vote).days <= RECENT_VOTE_DAYS:
        return True
    age = dt.timedelta(seconds=time.time() - path.stat().st_mtime)
    return age >= REFETCH_AFTER


def awaiting_president(path, today: dt.date) -> bool:
    """Whether a saved actions file shows the bill presented to the President within the last
    PRESIDENT_WATCH_DAYS, with no action yet saying it became law, was vetoed or was pocket
    vetoed. Reads the Library of Congress's milestone actions as bill_milestones.sql does."""
    if not path.exists():
        return False
    presented, decided = [], False
    for a in json.loads(path.read_bytes()).get("actions") or []:
        if str((a.get("sourceSystem") or {}).get("code", "")) != "9":
            continue
        code, text = a.get("actionCode"), a.get("text") or ""
        if code == "28000" and a.get("actionDate"):
            try:
                presented.append(dt.date.fromisoformat(a["actionDate"]))
            except (TypeError, ValueError):
                # Skipped rather than raised, so the file is still refetched on schedule.
                log.warning("congress.gov: %s has a malformed presented date %r; skipping it",
                            path.name, a["actionDate"])
        if (code in ("31000", "36000") or text.lower().startswith("pocket vetoed")
                or re.match(r"Became (Public|Private) Law", text, re.IGNORECASE)):
            decided = True
    return bool(presented) and not decided and (today - max(presented)).days <= PRESIDENT_WATCH_DAYS


def ingest(client: Client, today: dt.date | None = None) -> None:
    key = os.environ.get("CONGRESS_API_KEY")
    if not key:
        log.warning("congress.gov: CONGRESS_API_KEY not set; skipping bill details and summaries")
        return

    today = today or dt.date.today()
    s_votes, _ = senate.parse_dir(RAW_DIR / "senate")  # parsed once, shared below
    bills = voted_bills(s_votes=s_votes)
    counts = {"fetched": 0, "backfilled": {}}
    not_yet = unreachable = in_a_row = 0
    stopped = False
    for (congress, bill_type, bill_number), last_vote in sorted(bills.items()):
        try:
            _fetch_bill(client, key, congress, bill_type, bill_number, last_vote, today, counts)
            in_a_row = 0
        except TRANSIENT_ERRORS as e:
            unreachable += 1
            in_a_row += 1
            log.warning("congress.gov: %d/%s%s failed (%s); trying again next run",
                        congress, bill_type, bill_number, type(e).__name__)
            stopped = in_a_row >= MAX_FAILURES_IN_A_ROW or unreachable >= MAX_UNREACHABLE_BILLS
            if stopped:
                log.warning("congress.gov: %d bills failed (%d in a row); stopping bill fetches and "
                            "skipping member lists for this run", unreachable, in_a_row)
                break
        except httpx.HTTPStatusError as e:
            # A measure voted on the day it's filed (a rule, say) can reach the floor
            # before Congress.gov lists it. Skip it; with no file saved, the next run
            # tries again. Any other error still fails the run.
            if e.response.status_code != 404:
                raise
            not_yet += 1
            in_a_row = 0
            log.warning("congress.gov: %d/%s%s not found (HTTP 404); trying again next run",
                        congress, bill_type, bill_number)
    log.info("congress.gov: %d bills with votes, %d files fetched, %d not on Congress.gov yet, "
             "%d timed out or unreachable", len(bills), counts["fetched"], not_yet, unreachable)
    report_overdue(overdue_bills(bills, today))
    if stopped:
        return  # the API looks unreachable; the amendments and member lists would only time out too

    ingest_amendments(client, key, voted_senate_amendments(s_votes=s_votes))
    served = members_by_congress()
    members = sorted(served)
    stale = [m for m in members
             if any(list_needs_fetch(sponsored_path(m, c), c, today) for c in served[m])]
    ingest_sponsored(client, key, members, stale, served)
    ingest_cosponsored(client, key, members, today, yan.STARTED, served)


def overdue_bills(bills: dict[tuple[int, str, str], dt.date], today: dt.date) -> list[str]:
    """Voted bills whose details or summaries file is over OVERDUE_DAYS past due, as "119/hr1 (why)".

    Missing: the bill's latest vote is over OVERDUE_DAYS old and its file was never saved;
    every run since that vote tried it (a long 404, or an outage). Late, in a Congress still
    refreshed: a bill voted on in the last RECENT_VOTE_DAYS is due every run, so its file is
    late when both it and the vote are over OVERDUE_DAYS old; any other bill is due weekly,
    so its file is late past REFETCH_AFTER plus OVERDUE_DAYS. The summaries file is checked
    the same way (the older of the two counts), since its request can fail after the
    details are saved. Actions and text files aren't: missing ones of older bills are
    backfilled only BACKFILL_PER_RUN per run. Most recently voted bills come first, so a new
    failure isn't hidden behind bills that have been missing for months."""
    found = []
    grace = dt.timedelta(days=OVERDUE_DAYS)
    for (congress, bill_type, bill_number), last_vote in sorted(
            bills.items(), key=lambda item: (-item[1].toordinal(), item[0])):
        paths = {kind: raw_path(congress, bill_type, bill_number, kind) for kind in ("bills", "summaries")}
        since_vote = today - last_vote
        name = f"{congress}/{bill_type}{bill_number}"
        missing = [kind for kind, path in paths.items() if not path.exists()]
        if missing:
            if since_vote > grace:
                what = "summaries missing" if missing == ["summaries"] else "missing"
                found.append(f"{name} ({what}; last voted on {last_vote:%Y-%m-%d})")
            continue
        current = congress == CONGRESS or (congress in CONGRESSES and recently_ended(CONGRESSES[congress], today))
        if not current:
            continue
        oldest = min(path.stat().st_mtime for path in paths.values())
        age = dt.timedelta(seconds=time.time() - oldest)
        late = (min(age, since_vote) > grace if since_vote.days <= RECENT_VOTE_DAYS
                else age > REFETCH_AFTER + grace)
        if late:
            found.append(f"{name} (last fetched {age.days} days ago)")
    return found


def report_overdue(overdue: list[str]) -> None:
    """Log every overdue bill and put one warning on the Actions run page, without failing
    the run (a failed run would hold back the site's deploy too)."""
    if not overdue:
        return
    for bill in overdue:
        log.warning("congress.gov: %s is over %d days overdue", bill, OVERDUE_DAYS)
    named = "; ".join(overdue[:OVERDUE_NAMED])
    more = f"; and {len(overdue) - OVERDUE_NAMED} more" if len(overdue) > OVERDUE_NAMED else ""
    # A workflow command, so the run page shows it (as report_dbt_warnings does).
    count = "1 voted bill's Congress.gov files are" if len(overdue) == 1 else \
        f"{len(overdue)} voted bills' Congress.gov files are"
    print(f"::warning title=Congress.gov files overdue::{count} over {OVERDUE_DAYS} days overdue "
          f"(an outage, or a bill Congress.gov doesn't list): {named}{more}".replace("%", "%25"))


def _fetch_bill(client: Client, key: str, congress: int, bill_type: str, bill_number: str,
                last_vote: dt.date, today: dt.date, counts: dict) -> None:
    """Fetch a voted bill's stale files (details, summaries, actions, text), adding to the
    run's `counts` of files fetched and of each kind backfilled as it goes, so they stay
    right if a later fetch raises. A file is saved only once its fetch succeeds."""
    for url_template, kind, required_key in ENDPOINTS:
        path = raw_path(congress, bill_type, bill_number, kind)
        # A Congress not listed (a stray raw file) is treated as long past.
        current = congress == CONGRESS or (congress in CONGRESSES and recently_ended(CONGRESSES[congress], today))
        stale = needs_fetch(path, last_vote, today) if current else not path.exists()
        if kind == "actions" and current and not stale:
            stale = awaiting_president(path, today)
        if not stale:
            continue
        if kind in BACKFILL_PER_RUN and not path.exists() and (today - last_vote).days > RECENT_VOTE_DAYS:
            backfilled = counts["backfilled"]
            if backfilled.get(kind, 0) >= BACKFILL_PER_RUN[kind]:
                continue
            backfilled[kind] = backfilled.get(kind, 0) + 1
        if kind == "actions":
            content = fetch_actions(client, key, congress, bill_type, bill_number)
        else:
            url = url_template.format(congress=congress, bill_type=bill_type, bill_number=bill_number)
            resp = client.get(url, headers={"X-Api-Key": key})
            resp.raise_for_status()
            if required_key not in resp.json():
                raise ValueError(f"congress.gov {bill_type}{bill_number}: response has no {required_key!r}")
            content = resp.content
        write_atomic(path, content)
        counts["fetched"] += 1


def ingest_sponsored(client: Client, key: str, members: list[str], stale: list[str],
                     served: dict[str, list[int]] | None = None) -> None:
    """Fetch stale sponsored lists, with no budget. `served` maps each member to the
    Congresses to save a list for (default: the one in session)."""
    log.info("congress.gov: %d members, %d stale sponsored-legislation lists", len(members), len(stale))
    _fetch_lists(client, key, "sponsored", stale, fetch_sponsored, sponsored_path, served or {})


def ingest_cosponsored(client: Client, key: str, members: list[str], today: dt.date, started: float,
                       served: dict[str, list[int]] | None = None) -> None:
    """Fetch stale cosponsored lists, stalest first (never fetched, then oldest file), so
    lists rotate through the per-run budgets. `started` is when the process began
    (time.monotonic()); the time budget counts from when the cosponsored lists start.
    `served` is as for ingest_sponsored."""
    served = served or {}

    def files(m):
        return [(cosponsored_path(m, c), c) for c in served.get(m, [CONGRESS])]

    stale = sorted(
        (m for m in members if any(list_needs_fetch(path, c, today) for path, c in files(m))),
        key=lambda m: min(path.stat().st_mtime if path.exists() else 0 for path, _ in files(m)),
    )
    if time.monotonic() - started >= SKIP_COSPONSORED_AFTER.total_seconds():
        log.info("congress.gov: skipping %d stale cosponsored-legislation lists this run (process "
                 "already ran %d min)", len(stale), (time.monotonic() - started) // 60)
        return
    deadline = time.monotonic() + COSPONSORED_TIME_BUDGET.total_seconds()
    _fetch_lists(client, key, "cosponsored", stale, fetch_cosponsored, cosponsored_path, served,
                 within_budget=lambda used: used < COSPONSORED_REQUEST_BUDGET and time.monotonic() < deadline)


def _fetch_lists(client: Client, key: str, kind: str, stale: list[str], fetch, path,
                 served: dict[str, list[int]], within_budget=lambda used: True) -> None:
    """Fetch each stale member list in order and save it as one file per Congress in
    `served` (default: the one in session). `within_budget(requests used so far)`
    is checked before each list starts. A list that fails is logged and skipped (its old
    file kept, retried next run); a rate limit (HTTP 429) or MAX_FAILURES_IN_A_ROW failures
    in a row stop the rest, and stopping that way with none fetched raises RuntimeError,
    unless it was a rate limit or every failure was a timeout or network error."""
    used = fetched = failed = in_a_row = answered = 0
    rate_limited = False
    for bioguide_id in stale:
        if not within_budget(used):
            break
        try:
            result = fetch(client, key, bioguide_id)
        except (httpx.HTTPError, ValueError) as e:
            # Log the error type and status only.
            status = getattr(getattr(e, "response", None), "status_code", None)
            log.warning("congress.gov: %s list for %s failed (%s, HTTP %s); skipping",
                        kind, bioguide_id, type(e).__name__, status)
            used += getattr(e, "requests", 1)
            failed += 1
            answered += not isinstance(e, TRANSIENT_ERRORS)
            in_a_row += 1
            rate_limited = status == 429
            if rate_limited or in_a_row >= MAX_FAILURES_IN_A_ROW:
                log.warning("congress.gov: %s; stopping %s lists for this run", "rate limited"
                            if rate_limited else f"{in_a_row} lists failed in a row", kind)
                break
            continue
        # Unpacked outside the try, so a bug here raises instead of reading as an API error.
        doc, requests = result
        for congress, part in split_lists(doc, kind, served.get(bioguide_id, [CONGRESS])).items():
            write_atomic(path(bioguide_id, congress), json.dumps(part, sort_keys=True).encode())
        used += requests
        fetched += 1
        in_a_row = 0
    log.info("congress.gov: %d of %d stale %s-legislation lists fetched, %d failed (%d requests)",
             fetched, len(stale), kind, failed, used)
    # A failure or two, a rate limit, or an API that times out or can't be reached can be a
    # passing outage, and failing the run would hold back the vote posts too;
    # MAX_FAILURES_IN_A_ROW with nothing fetched, where the API answered with errors, looks
    # like the API changed.
    if failed >= MAX_FAILURES_IN_A_ROW and not fetched and not rate_limited and answered:
        raise RuntimeError(f"congress.gov: {failed} {kind}-legislation lists failed and none "
                           "were fetched")
