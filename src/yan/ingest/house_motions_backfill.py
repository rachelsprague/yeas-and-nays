"""Backfill data/out/house_floor_motions.json, once, back to the first day of the 119th
Congress (Jan. 3, 2025).

The hourly run logs the House's motions from the Clerk's floor files as they're posted,
so the log only reaches back to when it started. This walks back from a start day (the
oldest day logged, or the given --start), one file per legislative day, as
house_days_backfill does, and adds the lines of every day not already logged. Logged
days are left as they are. Run it by hand, then commit the log:

    uv run python -m yan.ingest.house_motions_backfill [--start YYYY-MM-DD] [--dry-run]
"""

import argparse
import datetime as dt
import logging

from yan.config import OUT_DIR
from yan.export.json_export import dumps, write_if_changed
from yan.export.movers import load_motions, merge_motions
from yan.http import Client
from yan.ingest.floor import HOUSE_DAY_URL
from yan.ingest.house_days_backfill import FIRST_DAY, previous_day
from yan.stage.floor import parse_house_motions

log = logging.getLogger(__name__)


def _time(value: str | None) -> dt.datetime | None:
    try:
        return dt.datetime.strptime(value, "%Y%m%dT%H:%M:%S") if value else None
    except ValueError:
        return None


def _int(value: str | None) -> int | None:
    # isdecimal, not isdigit: "²" is a digit int() refuses.
    return int(value) if value and value.isdecimal() else None


def vote_id(congress: int | None, day: dt.date | None, roll_number: int | None) -> str | None:
    """The House roll call a result line on legislative day `day` names, as
    stg_floor__house_motions builds it: the session is counted from the day's year, not the
    line's time, which can fall after midnight."""
    if congress is None or day is None or roll_number is None:
        return None
    session = min(day.year - (1787 + 2 * congress) + 1, 2)
    return f"h{congress}-{session}-{roll_number:04d}"


def mart_rows(content: bytes, day: dt.date) -> list[dict]:
    """A floor file's motions and results as house_floor_motions mart rows, the way
    stg_floor__house_motions and the mart build them from staging: a row whose ID or
    time doesn't parse, or a motion line with no member, is dropped."""
    rows = []
    for row in parse_house_motions(content, f"house_days/{day:%Y-%m-%d}.xml"):
        at, congress = _time(row["action_time"]), _int(row["congress"])
        if not row["action_id"] or at is None or (row["line"] == "motion" and not row["mover"]):
            continue
        rows.append({
            "action_id": row["action_id"], "congress": congress, "action_time_et": at, "legislative_day": day,
            "measure_number": row["measure_number"], "line": row["line"], "motion": row["motion"],
            "mover": row["mover"], "vote_id": vote_id(congress, day, _int(row["roll_number"])),
        })
    return rows


def backfill(client: Client, logged: list[dict], start: dt.date, first_day: dt.date = FIRST_DAY) -> list[dict]:
    """`logged` with the lines of every legislative day from first_day up to `start` that
    isn't logged yet, walking back from `start`'s floor file."""
    known = {e["day"] for e in logged}
    rows = []
    day = start
    while day is not None and day >= first_day:
        resp = client.get(HOUSE_DAY_URL.format(day=day))
        # As ingest_house_day: a day with no file answers 200 or 404 without one.
        if resp.status_code in (200, 404) and b"<legislative_activity" not in resp.content:
            raise ValueError(f"House floor proceedings for {day}: not published")
        resp.raise_for_status()
        if day.isoformat() not in known:
            found = mart_rows(resp.content, day)
            rows.extend(found)
            log.info("house floor proceedings for %s: %d lines", day, len(found))
        before = previous_day(resp.content)
        if before is not None and before >= day:
            raise ValueError(f"House floor proceedings for {day}: previous day {before} isn't earlier")
        day = before
    return merge_motions(logged, rows)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--start", type=dt.date.fromisoformat,
                        help="the legislative day to walk back from (default: the oldest day logged)")
    parser.add_argument("--dry-run", action="store_true", help="report what would be added; write nothing")
    args = parser.parse_args()
    logging.basicConfig(level=logging.INFO, format="%(message)s")
    path = OUT_DIR / "house_floor_motions.json"
    logged = load_motions(path)
    start = args.start or (min(dt.date.fromisoformat(e["day"]) for e in logged) if logged else None)
    if start is None:
        parser.error("nothing logged yet: give --start, the latest day the House met")
    merged = backfill(Client(), logged, start)
    added = len(merged) - len(logged)
    if args.dry_run:
        log.info("would add %d lines to %s", added, path)
    elif write_if_changed(path, dumps({"lines": merged})):
        log.info("added %d lines to %s", added, path)


if __name__ == "__main__":
    main()
