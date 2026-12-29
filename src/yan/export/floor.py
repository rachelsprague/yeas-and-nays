"""floor_schedule.json, session_days.json, and the House floor schedule's names for
measures on vote files. Called by yan.export.json_export.run."""

import datetime as dt
import json
import re
from pathlib import Path

from yan.export.common import EASTERN
from yan.measures import amended_bill_label, bill_label


def _title_key(title: str | None) -> str:
    """A title for comparing two listings of one measure: case, spacing, curly quotes,
    ", as amended" and a trailing year ("CHILD Act of 2026") set aside."""
    key = " ".join((title or "").replace("’", "'").lower().split())
    key = re.sub(r",?\s+as amended$", "", key)
    return re.sub(r"\s+of \d{4}$", "", key)


def schedule_names(items: list[dict], votes: dict[str, dict]) -> dict[str, dict]:
    """The House floor schedule's name for a measure, by vote ID, on a roll call on the
    other chamber's amendment ("Senate amendment to H.R. 2347") whose title the schedule
    gives differently from the Clerk's vote record. An amendment can replace a bill's
    text and rename it; the Clerk keeps the bill's own name.

    Other items are left out: their titles differ only in form (a year, "as amended",
    a rule's wording)."""
    names = {}
    for item in items:  # earliest week first
        vote = votes.get(item["vote_id"]) if item["chamber"] == "house" else None
        if not vote or not item["bill_type"]:
            continue
        label = amended_bill_label(item["measure_number"], item["bill_type"], item["bill_number"])
        title = " ".join((item["title"] or "").split())
        if label and title and _title_key(title) != _title_key(vote["measure_title"]):
            names.setdefault(item["vote_id"], {"measure": label, "title": title, "week_date": item["week_date"]})
    return names


def floor_schedule_document(items: list[dict], senate_sessions: list[dict], house_days: list[dict],
                            latest_senate_roll_call: dt.datetime | None = None) -> dict:
    """Floor schedule items with a display label, when the Senate is next set to convene,
    and each chamber's floor status. `latest_senate_roll_call` is the Eastern time of
    the latest Senate roll call, if any.

    The label is the citation form for bills and resolutions ("H.Res. 1650"), else
    the number as listed ("PN1272-3", "H. Res. ___"); amendments name what they amend
    ("Amendment to H.R. 2347" when the amendment's own number is missing, "Senate
    amendment to H.R. 2347" for one between the houses, which carries the bill's type).
    """
    for item in items:
        label = (
            (amended_bill_label(item["measure_number"], item["bill_type"], item["bill_number"])
             or bill_label(item["bill_type"], item["bill_number"]))
            if item["bill_type"] else item["measure_number"]
        )
        item["measure_label"] = f"{label or 'Amendment'} to {item['amends']}" if item["amends"] else label or None
    latest = senate_sessions[-1] if senate_sessions else {}
    # senate.gov flags a pro forma session on the session before it. A pro forma
    # session conducts no business, so a Senate roll call at or after a sitting's
    # (scheduled) time means the Senate turned it into a real session: it isn't
    # pro forma, whatever the flag says. senate.gov's file usually changes only
    # when the Senate adjourns, so while that sitting is under way its row is
    # missing and the latest row is the one before, flagging it.
    # (A sitting's length isn't evidence: the file can lag, so a one-minute pro
    # forma session can look long until its adjournment shows up.)
    def held_roll_call(since: dt.datetime | None) -> bool:
        return bool(since and latest_senate_roll_call and latest_senate_roll_call >= since)

    previous = senate_sessions[-2] if len(senate_sessions) > 1 else {}
    senate_open = latest and not latest.get("adjourn_time_et") and (
        previous.get("next_convene_pro_forma") is not True or held_roll_call(latest["convene_time_et"]))
    next_pro_forma = latest.get("next_convene_pro_forma")
    if next_pro_forma and held_roll_call(latest.get("next_convene_time_et")):
        next_pro_forma = False
    house = house_days[-1] if house_days else {}
    return {
        "items": items,
        # Set when the Senate adjourns; null while it's in session or before any data.
        "senate_next_convene_et": latest.get("next_convene_time_et"),
        "floor_status": {
            "senate": floor_status(
                convened=latest.get("convene_time_et") if senate_open else None,
                next_convene=latest.get("next_convene_time_et"),
                pro_forma=next_pro_forma,
            ),
            "house": floor_status(
                convened=house.get("convene_time_et") if house and not house.get("adjourned") else None,
                next_convene=house.get("next_convene_time_et") if house.get("adjourned") else None,
                pro_forma=None,  # The Clerk's file doesn't say.
            ),
        },
    }


def floor_status(convened: dt.datetime | None, next_convene: dt.datetime | None, pro_forma: bool | None) -> dict:
    """A chamber's floor status as of the latest data: when it convened if it hadn't
    adjourned yet, else when it next convenes and whether that's a pro forma session
    (null when not recorded). Times carry their Eastern offset, so a browser can
    compare them with its own clock."""
    return {
        "convened_at": _eastern(convened),
        "next_convene_at": _eastern(next_convene),
        "next_convene_pro_forma": pro_forma,
    }


def _eastern(value: dt.datetime | None) -> dt.datetime | None:
    return value.replace(tzinfo=EASTERN) if value else None


SESSION_CHAMBERS = ("house", "senate")


def session_days_document(rows: list[dict]) -> dict[str, list[dict]]:
    """The session_days mart by chamber, oldest first: when each sitting convened and
    adjourned (with the Eastern offset, as text) and the Senate's pro forma flag."""
    doc = {chamber: [] for chamber in SESSION_CHAMBERS}
    for row in rows:
        adjourned = _eastern(row["adjourn_time_et"])
        doc[row["chamber"]].append({
            "date": row["session_date"].isoformat(),
            "congress": row["congress"],
            "convened_at": _eastern(row["convene_time_et"]).isoformat(),
            "adjourned_at": adjourned.isoformat() if adjourned else None,
            "pro_forma": row["pro_forma"],
        })
    for sittings in doc.values():
        sittings.sort(key=lambda s: s["convened_at"])
    return doc


def load_session_days(path: Path) -> dict[str, list[dict]]:
    """The last export's session_days.json, or an empty log if there is none.

    Read before anything is written, and checked here, so a malformed log fails the
    run with nothing changed rather than partway through the writes."""
    logged = json.loads(path.read_text()) if path.exists() else {}
    if not isinstance(logged, dict):
        raise ValueError(f"{path}: must be an object")
    log = {chamber: logged.get(chamber, []) for chamber in SESSION_CHAMBERS}
    for chamber, sittings in log.items():
        if not isinstance(sittings, list):
            raise ValueError(f"{path}: {chamber} must be a list")
        for n, s in enumerate(sittings):
            if not (isinstance(s, dict) and isinstance(s.get("date"), str) and isinstance(s.get("convened_at"), str)):
                raise ValueError(f"{path}: {chamber} entry {n} needs a date and convened_at")
    return log


def merge_session_days(logged: dict[str, list[dict]], current: dict[str, list[dict]]) -> dict[str, list[dict]]:
    """Every sitting logged so far, plus the floor files' (`current`, from
    session_days_document), oldest first.

    The floor files hold only recent sittings (this session for the Senate, this week
    for the House), so the log is what keeps the rest. On a date the files cover, they
    replace what was logged, so a time the source has since corrected, or an
    adjournment recorded after the last run, doesn't leave a stale entry."""
    merged = {}
    for chamber in SESSION_CHAMBERS:
        sittings = current.get(chamber, [])
        covered = {s["date"] for s in sittings}
        kept = [s for s in logged.get(chamber, []) if s["date"] not in covered]
        merged[chamber] = sorted(kept + sittings, key=lambda s: s["convened_at"])
    return merged
