"""Backfill data/out/senate_voice_confirmations.json, once, from the Senate's daily
floor activity logs for every day it has convened this session.

The hourly run counts the nominations confirmed by voice vote from the floor logs
ingest keeps (its last few session days), so the log only reaches back to when it
started. senate.gov keeps the current session's floor logs (not the last
session's: its 2025 files are gone), so this reads the session days file, fetches
the floor log of each day the Senate convened, and adds the counts of every day
not already logged. Logged days are left as they are. Run it by hand, then commit
the log:

    uv run python -m yan.ingest.senate_confirmations_backfill [--dry-run]
"""

import argparse
import datetime as dt
import logging
import re

import defusedxml.ElementTree as ET
import httpx

from yan.config import OUT_DIR
from yan.export.json_export import dumps, write_if_changed
from yan.export.senate_log import load_voice_confirmations, merge_voice_confirmations
from yan.http import Client
from yan.ingest.floor import FLOOR_CONGRESSES, SENATE_DAY_URL, SENATE_DAYS_URL, session_days, today_et
from yan.stage.floor import parse_senate_day

log = logging.getLogger(__name__)

# As the senate_voice_confirmations model (transform/models/marts/floor): a change
# there needs the same change here.
CONFIRMED = re.compile(r"Confirmed by the Senate by Voice Vote\b", re.I)
NOMINEES = re.compile(r"([0-9][0-9,]*) nominations? in the ", re.I)
MILITARY = re.compile(r"\bin the (Army|Navy|Air Force|Marine Corps|Space Force|Coast Guard)\b", re.I)


def _id_part(value: str | None) -> str | None:
    """The id_part dbt macro: lowercase, each run of other characters a hyphen, trimmed."""
    part = re.sub(r"[^a-z0-9]+", "-", (value or "").lower()).strip("-")
    return part or None


def _congress(value: str | None) -> int | None:
    # isdecimal, not isdigit: "²" is a digit int() refuses.
    return int(value) if value and value.isdecimal() else None


def _date(value: str | None) -> dt.date | None:
    try:
        return dt.date.fromisoformat(value) if value else None
    except ValueError:
        return None


def confirmations(rows: list[dict]) -> list[dict]:
    """Staged floor-log rows (parse_senate_day) as senate_voice_confirmations mart rows,
    the way the model builds them: one per nomination confirmed by voice vote and day."""
    found = {}
    # The model's tie-break: the first by status order, then docnum and title as written.
    for row in sorted(rows, key=lambda r: (int(r["status_order"]), r["docnum"] or "", r["document_title"] or "")):
        congress, day, key = _congress(row["congress"]), _date(row["activity_date"]), _id_part(row["docnum"])
        if (row["document_prefix"] != "PN" or not CONFIRMED.match(row["status_text"] or "")
                or congress is None or day is None or key is None or (key, day) in found):
            continue
        title = row["document_title"] or ""
        count = NOMINEES.match(title)
        found[key, day] = {
            "congress": congress,
            "action_date": day,
            "docnum": row["docnum"],
            "nominees": int(count.group(1).replace(",", "")) if count else 1,
            "is_military": bool(MILITARY.search(title)),
        }
    return list(found.values())


def backfill(client: Client, logged: list[dict], today: dt.date) -> tuple[list[dict], list[dt.date]]:
    """`logged` with the counts of every day the Senate convened this session up to
    `today` that it doesn't have, and the days whose floor log couldn't be read."""
    resp = client.get(SENATE_DAYS_URL)
    resp.raise_for_status()
    if b"<CongressSessionDayConvenings" not in resp.content:
        raise ValueError("Senate session days: response is not a session day list")
    known = {d["date"] for d in logged}
    days = [d for d in session_days(resp.content) if d <= today and d.isoformat() not in known]
    rows, failed = [], []
    for day in days:
        try:
            resp = client.get(SENATE_DAY_URL.format(day=day))
            # As ingest_senate_day: a day not posted answers 200 or 404 with an HTML page.
            if resp.status_code in (200, 404) and b"<daily_senate_floor_activity" not in resp.content:
                log.info("senate floor activity for %s: not published", day)
                continue
            resp.raise_for_status()
            parsed = parse_senate_day(resp.content, f"senate/{day:%Y-%m-%d}.xml")
        except (httpx.HTTPError, ValueError, ET.ParseError) as e:
            log.warning("senate floor activity for %s: %s", day, e)
            failed.append(day)
            continue
        if parsed and parsed[0]["congress"] not in FLOOR_CONGRESSES:
            log.warning("senate floor activity for %s is from the %sth Congress", day, parsed[0]["congress"])
            failed.append(day)
            continue
        found = [c for c in confirmations(parsed) if c["action_date"].isoformat() not in known]
        log.info("senate floor activity for %s: %d nominations confirmed by voice vote", day, len(found))
        rows.extend(found)
    # No floor-log days given: every logged day is kept as logged.
    return merge_voice_confirmations(logged, rows, set()), failed


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--dry-run", action="store_true", help="report what would be added; write nothing")
    args = parser.parse_args()
    logging.basicConfig(level=logging.INFO, format="%(message)s")
    path = OUT_DIR / "senate_voice_confirmations.json"
    logged = load_voice_confirmations(path)
    merged, failed = backfill(Client(), logged, today_et())
    added = len(merged) - len(logged)
    if failed:
        log.warning("%d days not read (run again to retry): %s", len(failed), ", ".join(map(str, failed)))
    if args.dry_run:
        log.info("would add %d days to %s", added, path)
    elif write_if_changed(path, dumps({"days": merged})):
        log.info("added %d days to %s", added, path)


if __name__ == "__main__":
    main()
