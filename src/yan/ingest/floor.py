"""Download the House and Senate floor schedules (what may come up for a vote).

House: the Majority Leader's weekly floor schedule from docs.house.gov, one XML
file per week, named for that week's Monday. It lists the measures that may be
considered that week, grouped by procedure, without days or times. This week's
and next week's files are fetched on each run; next week's is usually posted
a few days ahead.

House floor days: the Clerk's floor proceedings for a legislative day, one
XML file per day, posted once the House convenes. The newest says when the
House convened and, once it adjourns, when it next convenes. This week's are
kept too: they record the scheduled measures decided without a roll call.

Senate: senate.gov publishes no list of upcoming measures. We fetch the session
days (when the Senate met and when it next convenes) and the daily floor
activity for the most recent session days. Its status lines record when a
cloture motion is filed and when cloture is voted on, so the filed motions not
yet voted on are the Senate votes that are coming up.
"""

import datetime as dt
import logging
from zoneinfo import ZoneInfo

import defusedxml.ElementTree as ET
import httpx

from yan.config import CONGRESS, RAW_DIR
from yan.http import Client, write_atomic

log = logging.getLogger(__name__)

HOUSE_URL = "https://docs.house.gov/floor/Download.aspx?file=/billsthisweek/{week:%Y%m%d}/{week:%Y%m%d}.xml"
HOUSE_DAY_URL = "https://clerk.house.gov/floor/{day:%Y%m%d}.xml"
# How far back to look for the House's last day when none is saved.
HOUSE_LOOKBACK_DAYS = 14
SENATE_DAYS_URL = "https://www.senate.gov/legislative/schedule/floor_schedule.xml"
SENATE_DAY_URL = "https://www.senate.gov/legislative/LIS/floor_activity/{day:%m_%d_%Y}_Senate_Floor.xml"
# Daily floor activity files read for filed cloture motions. A cloture vote
# normally follows its motion within two session days, so ten is ample. Days
# with only brief sessions aren't counted: a recess can have more than ten of them.
SENATE_RECENT_DAYS = 10
# Pro forma sessions are a minute or so. Their length tells them apart, since
# senate.gov leaves its pro forma flag blank on many days.
BRIEF_SESSION = dt.timedelta(minutes=5)
# Re-download this many of the newest daily files, which are updated during the day.
SENATE_REFRESH_DAYS = 2

EASTERN = ZoneInfo("America/New_York")

# The schedules are about what comes next, so the next Congress's files are saved
# too: the sources switch to it when it convenes (Jan. 3 of an odd year), which can
# be before CONGRESS changes. The last Congress's files are saved as well: for days
# after CONGRESS changes, the current House week and the newest Senate days are still
# its files. Each file's rows carry their own Congress.
FLOOR_CONGRESSES = (str(CONGRESS - 1), str(CONGRESS), str(CONGRESS + 1))


def ordinal(n: int) -> str:
    """119 -> "119th", 121 -> "121st"."""
    suffix = "th" if n % 100 in (11, 12, 13) else {1: "st", 2: "nd", 3: "rd"}.get(n % 10, "th")
    return f"{n}{suffix}"


FLOOR_CONGRESSES_TEXT = f"{ordinal(CONGRESS - 1)}, {ordinal(CONGRESS)} or {ordinal(CONGRESS + 1)} Congress"


def house_dir():
    return RAW_DIR / "floor" / "house"


def house_days_dir():
    return RAW_DIR / "floor" / "house_days"


def senate_dir():
    return RAW_DIR / "floor" / "senate"


def today_et() -> dt.date:
    return dt.datetime.now(EASTERN).date()


def week_start(day: dt.date) -> dt.date:
    """The Monday of the week containing `day` (House schedules are named for it)."""
    return day - dt.timedelta(days=day.weekday())


def session_days(content: bytes) -> list[dt.date]:
    """Dates the Senate convened, oldest first, from the session days XML."""
    root = ET.fromstring(content)
    return sorted({
        dt.date.fromisoformat(convene[:10])
        for convene in (s.findtext("ConveneDate") for s in root.iter("SessionDay"))
        if convene
    })


def brief_days(content: bytes) -> set[dt.date]:
    """Dates on which every Senate session adjourned within BRIEF_SESSION, from the session
    days XML. A session still under way, or with a missing or bad time, isn't brief."""
    brief: dict[dt.date, bool] = {}
    for session in ET.fromstring(content).iter("SessionDay"):
        convene, adjourn = session.findtext("ConveneDate"), session.findtext("AdjournDate")
        if not convene:
            continue
        try:
            length = dt.datetime.fromisoformat(adjourn.strip()) - dt.datetime.fromisoformat(convene.strip())
            is_brief = dt.timedelta(0) <= length <= BRIEF_SESSION
        except (AttributeError, TypeError, ValueError):
            is_brief = False
        day = dt.date.fromisoformat(convene[:10])
        brief[day] = brief.get(day, True) and is_brief
    return {day for day, is_brief in brief.items() if is_brief}


def recent_days(content: bytes, today: dt.date) -> list[dt.date]:
    """Every date the Senate convened, oldest first, since the SENATE_RECENT_DAYS-th most
    recent that wasn't only brief sessions. Brief days in between are included."""
    days = [d for d in session_days(content) if d <= today]
    brief = brief_days(content)
    full = [d for d in days if d not in brief][-SENATE_RECENT_DAYS:]
    return [d for d in days if d >= full[0]] if full else days[-SENATE_RECENT_DAYS:]


def prune(directory, keep: set[str]) -> None:
    """Delete dated files no longer in the window, so what's on disk is the current schedule."""
    for path in directory.glob("????-??-??.xml"):
        if path.name not in keep:
            path.unlink()


def ingest_house(client: Client, today: dt.date) -> None:
    this_week = week_start(today)
    weeks = (this_week, this_week + dt.timedelta(days=7))
    prune(house_dir(), {f"{week:%Y-%m-%d}.xml" for week in weeks})
    for week in weeks:
        # Each week on its own, so an error on this week's file doesn't skip next week's.
        try:
            ingest_house_week(client, week)
        except (httpx.HTTPError, ValueError, ET.ParseError) as e:
            log.warning("house floor schedule for week of %s not updated: %s", week, e)


def ingest_house_week(client: Client, week: dt.date) -> None:
    resp = client.get(HOUSE_URL.format(week=week))
    # An unpublished week answers 200 with an HTML error page, or 404.
    if resp.status_code in (200, 404) and b"<floorschedule" not in resp.content:
        log.info("house floor schedule for week of %s: not published", week)
        return
    resp.raise_for_status()
    root = ET.fromstring(resp.content)
    if root.get("congress-num") not in FLOOR_CONGRESSES:
        raise ValueError(f"House floor schedule for week of {week} is not from the {FLOOR_CONGRESSES_TEXT}")
    if root.get("week-date") != week.isoformat():
        raise ValueError(f"House floor schedule for week of {week} has week-date {root.get('week-date')!r}")
    write_atomic(house_dir() / f"{week:%Y-%m-%d}.xml", resp.content)
    log.info("house floor schedule for week of %s: saved", week)


def ingest_house_days(client: Client, today: dt.date) -> None:
    # Yesterday too: a legislative day can run past midnight, and its file
    # gains the adjournment and next convening time when it ends.
    recent = [today - dt.timedelta(days=1), today]
    # Earlier days this week, if an earlier run missed them or the cache was emptied.
    monday = week_start(today)
    missing = [
        day for day in (monday + dt.timedelta(days=n) for n in range((recent[0] - monday).days))
        if not (house_days_dir() / f"{day:%Y-%m-%d}.xml").exists()
    ]
    for day in missing + recent:
        try:
            ingest_house_day(client, day)
        except (httpx.HTTPError, ValueError, ET.ParseError) as e:
            log.warning("house floor proceedings for %s not updated: %s", day, e)
    # With nothing saved (a first run, or an emptied cache), look back for the
    # last day the House met, so its next convening is known before it meets.
    back = 2 + len(missing)
    while not any(house_days_dir().glob("????-??-??.xml")) and back <= HOUSE_LOOKBACK_DAYS:
        day = today - dt.timedelta(days=back)
        try:
            ingest_house_day(client, day)
        except (httpx.HTTPError, ValueError, ET.ParseError) as e:
            log.warning("house floor proceedings for %s not updated: %s", day, e)
        back += 1
    # The newest is kept however old: through a recess it still holds the day
    # the House is next set to convene.
    for path in sorted(house_days_dir().glob("????-??-??.xml"))[:-1]:
        if path.name < f"{monday:%Y-%m-%d}.xml":
            path.unlink()


def ingest_house_day(client: Client, day: dt.date) -> None:
    resp = client.get(HOUSE_DAY_URL.format(day=day))
    # No file until the House convenes that day.
    if resp.status_code in (200, 404) and b"<legislative_activity" not in resp.content:
        log.info("house floor proceedings for %s: not published", day)
        return
    resp.raise_for_status()
    root = ET.fromstring(resp.content)
    congress = root.find("legislative_congress")
    # On the day a Congress ends and the next convenes, the file names both ("120:119").
    if congress is None or not set((congress.get("congress") or "").split(":")) & set(FLOOR_CONGRESSES):
        raise ValueError(f"House floor proceedings for {day} are not from the {FLOOR_CONGRESSES_TEXT}")
    write_atomic(house_days_dir() / f"{day:%Y-%m-%d}.xml", resp.content)
    log.info("house floor proceedings for %s: saved", day)


def ingest_senate(client: Client, today: dt.date) -> None:
    resp = client.get(SENATE_DAYS_URL)
    resp.raise_for_status()
    if b"<CongressSessionDayConvenings" not in resp.content:
        raise ValueError("Senate session days: response is not a session day list")
    # Parsed before saving, so a malformed file never reaches the stage step.
    if ET.fromstring(resp.content).get("Congress") not in FLOOR_CONGRESSES:
        raise ValueError(f"Senate session days are not from the {FLOOR_CONGRESSES_TEXT}")
    days = recent_days(resp.content, today)
    write_atomic(senate_dir() / "session_days.xml", resp.content)
    refresh = set(days[-SENATE_REFRESH_DAYS:])
    prune(senate_dir(), {f"{day:%Y-%m-%d}.xml" for day in days})
    saved = 0
    for day in days:
        path = senate_dir() / f"{day:%Y-%m-%d}.xml"
        if path.exists() and day not in refresh:
            continue
        # Each day on its own, so one bad file doesn't skip the newer days after it.
        try:
            saved += ingest_senate_day(client, day, path)
        except (httpx.HTTPError, ValueError, ET.ParseError) as e:
            log.warning("senate floor activity for %s not updated: %s", day, e)
    log.info("senate floor activity: %d recent session days, %d fetched", len(days), saved)


def ingest_senate_day(client: Client, day: dt.date, path) -> bool:
    """Save one day's floor activity; False when it isn't posted yet."""
    resp = client.get(SENATE_DAY_URL.format(day=day))
    # A day not yet posted answers 200 with senate.gov's HTML 404 page.
    if resp.status_code in (200, 404) and b"<daily_senate_floor_activity" not in resp.content:
        log.info("senate floor activity for %s: not published", day)
        return False
    resp.raise_for_status()
    # Parsing raises on a malformed file before it's saved.
    if ET.fromstring(resp.content).findtext("congress") not in FLOOR_CONGRESSES:
        raise ValueError(f"Senate floor activity for {day} is not from the {FLOOR_CONGRESSES_TEXT}")
    write_atomic(path, resp.content)
    return True


def ingest(client: Client, today: dt.date | None = None) -> None:
    """Fetch both schedules. A failure is logged, not raised: the schedule is
    secondary, and the hourly run must still publish new votes. The files from
    the last good fetch stay on disk while their week or day is still in the
    window; one that has left it is deleted even if its replacement failed, so
    a past week's House schedule isn't shown as current."""
    today = today or today_et()
    for chamber, step in (("house", ingest_house), ("house days", ingest_house_days), ("senate", ingest_senate)):
        try:
            step(client, today)
        except (httpx.HTTPError, ValueError, ET.ParseError) as e:
            log.warning("%s floor schedule not updated: %s", chamber, e)
