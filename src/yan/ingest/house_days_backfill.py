"""Backfill the House's sittings in data/out/session_days.json, once, back to the
first day of the 119th Congress (Jan. 3, 2025).

The hourly run logs each House sitting from the Clerk's floor files as they're
posted, so the log only reaches back to when it started. Each floor file names
the legislative day before it (previous-legislative-day-convened), so this walks
back from the oldest House date logged, one file per legislative day (about 250),
and adds the sittings of every date not already logged. Logged dates are left as
they are. Run it by hand, then commit the log:

    uv run python -m yan.ingest.house_days_backfill [--dry-run]
"""

import argparse
import datetime as dt
import logging

import defusedxml.ElementTree as ET

from yan.config import OUT_DIR
from yan.export.floor import load_session_days, merge_session_days, session_days_document
from yan.export.json_export import dumps, write_if_changed
from yan.http import Client
from yan.ingest.floor import HOUSE_DAY_URL
from yan.stage.floor import parse_house_day

log = logging.getLogger(__name__)

# The first day of the earliest Congress the pipeline ingests, the 119th
# (scripts/check_data_artifact.py FIRST_SESSION_DAY): no logged sitting can be older.
FIRST_DAY = dt.date(2025, 1, 3)


def _time(value: str | None) -> dt.datetime | None:
    """A Clerk time ("20250103T11:00:00"), or None if it doesn't parse, as staging does."""
    try:
        return dt.datetime.strptime(value, "%Y%m%dT%H:%M:%S") if value else None
    except ValueError:
        return None


def _congress(value: str | None) -> int | None:
    # isdecimal, not isdigit: "²" is a digit int() refuses.
    return int(value) if value and value.isdecimal() else None


def sittings(content: bytes, source_file: str) -> list[dict]:
    """A floor file's legislative days as session_days mart rows (House), the way the
    session_days model builds them from staging: a day whose convening didn't parse is
    dropped, and its date is the date it convened."""
    rows = []
    for day in parse_house_day(content, source_file):
        convened = _time(day["convene_time"])
        if convened is None:
            continue
        rows.append({
            "chamber": "house", "congress": _congress(day["congress"]), "session_date": convened.date(),
            "convene_time_et": convened, "adjourn_time_et": _time(day["adjourn_time"]), "pro_forma": None,
        })
    return rows


def previous_day(content: bytes) -> dt.date | None:
    """The legislative day before the file's, from its previous-legislative-day-convened."""
    day = ET.fromstring(content).find("legislative_day")
    previous = _time(day.get("previous-legislative-day-convened")) if day is not None else None
    return previous.date() if previous else None


def backfill(client: Client, logged: dict[str, list[dict]], first_day: dt.date = FIRST_DAY) -> dict[str, list[dict]]:
    """`logged` with the House sittings of every legislative day from first_day up to its
    oldest House date added, walking back from that date's floor file. A date already
    logged is skipped whole, even if only one of its two legislative days was logged."""
    house_dates = sorted(s["date"] for s in logged["house"])
    if not house_dates:
        raise ValueError("no House sitting logged to walk back from")
    day = dt.date.fromisoformat(house_dates[0])
    known = set(house_dates)
    rows = []
    while day is not None and day >= first_day:
        resp = client.get(HOUSE_DAY_URL.format(day=day))
        # As ingest_house_day: a day with no file answers 200 or 404 without one.
        if resp.status_code in (200, 404) and b"<legislative_activity" not in resp.content:
            raise ValueError(f"House floor proceedings for {day}: not published")
        resp.raise_for_status()
        found = sittings(resp.content, f"house_days/{day:%Y-%m-%d}.xml")
        new = [r for r in found if r["session_date"].isoformat() not in known]
        rows.extend(new)
        log.info("house floor proceedings for %s: %d sittings, %d new", day, len(found), len(new))
        before = previous_day(resp.content)
        if before is not None and before >= day:
            raise ValueError(f"House floor proceedings for {day}: previous day {before} isn't earlier")
        day = before
    added = session_days_document(rows)
    return merge_session_days(logged, {"house": added["house"], "senate": []})


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--dry-run", action="store_true", help="report what would be added; write nothing")
    args = parser.parse_args()
    logging.basicConfig(level=logging.INFO, format="%(message)s")
    path = OUT_DIR / "session_days.json"
    logged = load_session_days(path)
    merged = backfill(Client(), logged)
    added = len(merged["house"]) - len(logged["house"])
    if args.dry_run:
        log.info("would add %d House sittings to %s", added, path)
    elif write_if_changed(path, dumps(merged)):
        log.info("added %d House sittings to %s", added, path)


if __name__ == "__main__":
    main()
