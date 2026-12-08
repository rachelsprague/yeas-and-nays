"""Download the Supreme Court's argument calendars, the dockets of the cases on them,
and its lists of argument transcripts and audio, from supremecourt.gov.

    /oral_arguments/calendarsandlists.aspx               links to each sitting's calendar
    /oral_arguments/argument_calendars/MonthlyArgumentCal{Month}{Year}.pdf
    /RSS/Cases/JSON/{docket}.json                        one case's docket
    /oral_arguments/argument_transcript/{term}           the term's transcripts, by date argued
    /oral_arguments/argument_audio/{term}                the term's audio, by date argued

Saved under data/raw/supreme_court/ as calendars/{Month}{Year}.pdf,
dockets/{docket}.json, transcripts/{term}.html and audio/{term}.html (parsed
by yan.stage.supreme_court). Saved files are kept, so past arguments stay on
the site.

Each run reads the calendars page and fetches the calendars of this term
(October through the next September) and later: one not yet saved, and
again each run from last month's on, since the Court revises them. A docket
on a saved calendar of those terms is fetched when it isn't saved, and again
each run until it records the argument, or, for a case argued before and
listed on a later month's calendar (set for reargument), until it records
that one too. This term's transcript and audio
lists are fetched each run, last term's only when not saved. That is about
15 requests an hour during a sitting.

The arguments are secondary to votes, so nothing here fails the run: a
request that fails is logged and the run goes on. A file that comes back but
isn't what it should be (a calendars page with no calendars, a calendar with
no cases or over MAX_CALENDAR_BYTES, a docket for another case, a list
without its header) isn't saved, and also puts a warning on
the Actions run page, since it means the Court's site has changed and the
page would otherwise go stale unnoticed.
"""

import datetime as dt
import json
import logging
import re
from zoneinfo import ZoneInfo

import httpx

from yan.config import RAW_DIR
from yan.http import Client, write_atomic
from yan.stage.supreme_court import BASE, DOCKET, calendar_dockets, case_number

log = logging.getLogger(__name__)

CALENDARS_URL = BASE + "/oral_arguments/calendarsandlists.aspx"
CALENDAR_URL = BASE + "/oral_arguments/argument_calendars/MonthlyArgumentCal{name}.pdf"
CALENDAR_LINK = re.compile(r"argument_calendars/MonthlyArgumentCal([A-Z][a-z]+)(\d{4})\.pdf", re.ASCII)
DOCKET_URL = BASE + "/RSS/Cases/JSON/{docket}.json"
LIST_URLS = {"transcripts": BASE + "/oral_arguments/argument_transcript/{term}",
             "audio": BASE + "/oral_arguments/argument_audio/{term}"}
MONTHS = {name: i for i, name in enumerate(
    ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October",
     "November", "December"], start=1)}
# A sitting has at most about a dozen cases; this caps a run's docket requests.
MAX_DOCKETS = 40
# Calendars are about 75 KB: a file far past that isn't one, and isn't read.
MAX_CALENDAR_BYTES = 5 * 1024 * 1024
SITTING_LEAD = dt.timedelta(days=14)
EASTERN = ZoneInfo("America/New_York")


def raw_dir():
    return RAW_DIR / "supreme_court"


def term_of(day: dt.date) -> int:
    """The October Term a date falls in: OT2026 runs from October 2026 to September 2027."""
    return day.year if day.month >= 10 else day.year - 1


def calendar_links(page: str) -> list[tuple[str, dt.date]]:
    """Each calendar the calendars page links to: its name (December2026) and its month."""
    found = []
    for month, year in CALENDAR_LINK.findall(page):
        if month in MONTHS and (month + year) not in [name for name, _ in found]:
            found.append((month + year, dt.date(int(year), MONTHS[month], 1)))
    return found


def last_argued(path) -> dt.date | None:
    """The date of a saved docket's latest "Argued." entry ("Dec 07 2026"), or None when
    there's no saved docket or it records no argument."""
    try:
        doc = json.loads(path.read_text())
    except (FileNotFoundError, UnicodeDecodeError, ValueError):
        return None
    proceedings = doc.get("ProceedingsandOrder") if isinstance(doc, dict) else None
    dates = []
    for p in proceedings if isinstance(proceedings, list) else []:
        if isinstance(p, dict) and isinstance(p.get("Text"), str) and p["Text"].lstrip().startswith("Argued."):
            try:
                dates.append(dt.datetime.strptime(str(p.get("Date")), "%b %d %Y").date())
            except ValueError:
                # Argued, on a date we can't read: taken as the latest, so the docket isn't
                # fetched every run (a reargument then goes unseen until it's read).
                dates.append(dt.date.max)
    return max(dates, default=None)


def calendar_month(name: str) -> dt.date | None:
    """The month of a saved calendar's name (December2026), or None."""
    month = MONTHS.get(name[:-4])
    return dt.date(int(name[-4:]), month, 1) if month and name[-4:].isdigit() else None


class Run:
    """One ingest run: counts what was fetched and what failed, and the problems that
    mean the Court's site has changed."""

    def __init__(self, client: Client):
        self.client, self.fetched, self.failed, self.changed = client, 0, 0, []

    def get(self, url: str) -> httpx.Response | None:
        """The response, or None (logged) when the request fails or answers an error."""
        try:
            resp = self.client.get(url)
            resp.raise_for_status()
        except httpx.HTTPError as e:
            status = getattr(getattr(e, "response", None), "status_code", None)
            log.warning("supreme court: %s failed (%s, HTTP %s)", url, type(e).__name__, status)
            self.failed += 1
            return None
        return resp

    def save(self, path, content: bytes) -> None:
        write_atomic(path, content)
        self.fetched += 1


def ingest(client: Client, today: dt.date | None = None) -> None:
    today = today or dt.datetime.now(EASTERN).date()
    term = term_of(today)
    last_month = (today.replace(day=1) - dt.timedelta(days=1)).replace(day=1)
    run = Run(client)
    raw = raw_dir()

    # Calendars of this term and later; each saved one's cases.
    if resp := run.get(CALENDARS_URL):
        links = calendar_links(resp.text)
        if not links:
            run.changed.append("the calendars page links to no argument calendars")
        for name, month in links:
            path = raw / "calendars" / f"{name}.pdf"
            if term_of(month) < term or (path.exists() and month < last_month):
                continue
            if (pdf := run.get(CALENDAR_URL.format(name=name))) is None:
                continue
            if len(pdf.content) > MAX_CALENDAR_BYTES:
                run.changed.append(f"calendar {name} is {len(pdf.content)} bytes")
                continue
            if not pdf.content.startswith(b"%PDF") or not calendar_dockets(pdf.content):
                run.changed.append(f"calendar {name} isn't a PDF linking to cases")
                continue
            run.save(path, pdf.content)

    # Each case on a saved calendar of this term or later, with the latest such calendar's month.
    dockets: dict[str, dt.date] = {}
    for path in sorted((raw / "calendars").glob("*.pdf")):
        month = calendar_month(path.stem)
        if month is None or term_of(month) < term:
            continue
        for d in calendar_dockets(path.read_bytes()):
            dockets[d] = max(dockets.get(d, month), month)

    # Dockets not yet saved or not yet argued, or argued before the month of a calendar
    # that lists them again (set for reargument).
    to_fetch = []
    for d, month in sorted(dockets.items()):
        argued_on = last_argued(raw / "dockets" / f"{d}.json")
        # A sitting can start days before its calendar's month (December2026 is the
        # sitting beginning Nov. 30), so an argument within SITTING_LEAD of it is that one.
        if DOCKET.fullmatch(d) and (argued_on is None or argued_on < month - SITTING_LEAD):
            to_fetch.append(d)
    if len(to_fetch) > MAX_DOCKETS:
        log.warning("supreme court: %d dockets to fetch; %d this run", len(to_fetch), MAX_DOCKETS)
    for docket in to_fetch[:MAX_DOCKETS]:
        if (resp := run.get(DOCKET_URL.format(docket=docket))) is None:
            continue
        try:
            doc = resp.json()
        except ValueError:
            doc = None
        if case_number(doc) != docket:
            run.changed.append(f"docket {docket} isn't that case's docket")
            continue
        run.save(raw / "dockets" / f"{docket}.json", resp.content)

    # This term's transcript and audio lists, and last term's when missing.
    for folder, url in LIST_URLS.items():
        for list_term in (term, term - 1):
            path = raw / folder / f"{list_term}.html"
            if list_term < term and path.exists():
                continue
            if resp := run.get(url.format(term=list_term)):
                # The list's header: a page without it isn't the list (it can have no rows
                # yet, early in a term).
                if "Date Argued" not in resp.text:
                    run.changed.append(f"the {list_term} {folder} list has no Date Argued column")
                    continue
                run.save(path, resp.content)

    log.info("supreme court: %d files fetched, %d requests failed, %d dockets on this term's calendars",
             run.fetched, run.failed, len(dockets))
    report_changed(run.changed)


def report_changed(changed: list[str]) -> None:
    """Log each sign that the Court's site changed and put one warning on the Actions run
    page, without failing the run (a failed run would hold back votes and the site's
    deploy too), as yan.ingest.congress_gov.report_overdue does."""
    if not changed:
        return
    for problem in changed:
        log.warning("supreme court: %s", problem)
    print(("::warning title=Supreme Court files changed::supremecourt.gov may have changed; "
           "the arguments page can go stale: " + "; ".join(changed)).replace("%", "%25"))
