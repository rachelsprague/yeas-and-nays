"""Parse the House and Senate floor schedule files into rows.

House weekly schedule: one row per floor item (subitems, such as the committee
reports that accompany a bill, are left out). Removed items are kept with
their remove date; dbt drops them.

Senate daily floor activity: one row per status line on each bill, amendment
or nomination ("Cloture motion presented in Senate."), in the order recorded.
Senate session days: one row per time the Senate convened.
House floor days: one row per legislative day in the floor proceedings files
(usually one per file; two when the House adjourns and starts a new legislative
day the same date, as when a Congress ends and the next convenes).
House floor actions: one row per action on a measure in those files, in the
order recorded.
"""

import logging
import re
from pathlib import Path

import defusedxml.ElementTree as ET

log = logging.getLogger(__name__)


def _text(el, path: str) -> str | None:
    value = el.findtext(path)
    if value is None:
        return None
    value = " ".join(value.split())
    return value or None


def parse_house_week(content: bytes, source_file: str) -> list[dict]:
    root = ET.fromstring(content)
    rows = []
    for category in root.iterfind("category"):
        for item in category.iterfind("floor-items/floor-item"):
            rows.append({
                "source_file": source_file,
                "congress": root.get("congress-num"),
                "week_date": root.get("week-date"),
                "category": " ".join(category.get("type", "").split()) or None,
                "category_order": category.get("sort-order"),
                "item_id": item.get("id"),
                "item_order": item.get("sort-order"),
                "legis_num": _text(item, "legis-num"),
                "floor_text": _text(item, "floor-text"),
                "add_date": item.get("add-date") or None,
                "remove_date": item.get("remove-date") or None,
            })
    return rows


def parse_senate_day(content: bytes, source_file: str) -> list[dict]:
    root = ET.fromstring(content)
    activity_date = _text(root, "date_iso_8601")
    congress = _text(root, "congress")
    rows = []
    # Amendments are <document> elements nested under the measure they amend.
    for document in root.iter("document"):
        statuses = [
            " ".join((s.text or "").split())
            for s in document
            if s.tag in ("document_status_text", "amendment_status_text")
        ]
        for order, status in enumerate(s for s in statuses if s):
            rows.append({
                "source_file": source_file,
                "congress": congress,
                "activity_date": activity_date,
                "docnum": _text(document, "docnum"),
                "document_prefix": _text(document, "document_prefix"),
                "document_num": _text(document, "document_num"),
                "amends": _text(document, "amendment_docnum"),
                "sponsor_name": _text(document, "sponsor_name"),
                # Titles wrap mid-sentence in the source, leaving "contact\n." -> "contact .".
                # Only a mark that ends a word is joined back, so " .NET" or " .5" keeps its space.
                "document_title": re.sub(r" ([.,;:])(?=\s|$)", r"\1", _text(document, "document_title") or "") or None,
                "status_order": str(order),
                "status_text": status,
            })
    return rows


def parse_session_days(content: bytes, source_file: str) -> list[dict]:
    root = ET.fromstring(content)
    return [
        {
            "source_file": source_file,
            "congress": root.get("Congress"),
            "legislative_day": (day.get("LegislativeDayDate") or "")[:10] or None,
            "convene_time": _text(session, "ConveneDate"),
            "adjourn_time": _text(session, "AdjournDate"),
            "next_convene_time": _text(session, "NextConveneDate"),
            # "Y" or "N"; empty on many older entries.
            "next_convene_pro_forma": _text(session, "IsNextConveneProforma"),
        }
        for day in root.iter("LegislativeDay")
        for session in day.iterfind("SessionDay")
    ]


# The Clerk's action codes for "The House convened" (starting a new legislative day,
# or returning from a recess) and for "The House adjourned" or "do now recess".
HOUSE_CONVENED = "H20100"
HOUSE_ADJOURNED_OR_RECESSED = "H61000"


def _action_times(root, code: str) -> list[str]:
    """The times of the floor actions with the Clerk's action code `code`. The times are
    fixed width ("20261113T10:00:00"), so they sort as text; the file lists the newest first."""
    times = []
    for action in root.iterfind("floor_actions/floor_action"):
        time = action.find("action_time")
        if action.get("act-id") == code and time is not None and time.get("for-search"):
            times.append(time.get("for-search"))
    return sorted(times)


def _day_starts(root) -> list[str | None]:
    """When each legislative day in the file began, oldest first: the convenings
    "starting a new legislative day" (others return from a recess). A file usually
    holds one; two when the House adjourns and starts a new day the same date
    (Mar. 27, 2026: 9:00 a.m. and 9:30 p.m.), as on the day a Congress ends and the
    next convenes (Jan. 3, 2025: the 118th sat 11:00 to 11:57 and adjourned sine
    die, the 119th convened at noon).
    If no convening says so, the first convening began the day; with none, [None]."""
    starts = []
    for action in root.iterfind("floor_actions/floor_action"):
        time, description = action.find("action_time"), action.find("action_description")
        text = " ".join("".join(description.itertext()).split()).lower() if description is not None else ""
        if (action.get("act-id") == HOUSE_CONVENED and time is not None and time.get("for-search")
                and "starting a new legislative day" in text):
            starts.append(time.get("for-search"))
    if starts:
        return sorted(starts)
    convened = _action_times(root, HOUSE_CONVENED)
    return [convened[0] if convened else None]


def _day_congresses(root, count: int) -> list[str | None]:
    """The Congress of each of the file's `count` legislative days, oldest first.
    A file spanning two Congresses names both ("119:118"): the last day is the
    newer Congress's, any before it the older's. Finding only one day in such a
    file means the convening that ended the older Congress's day wasn't recognized
    (its wording changed?): that is logged, and the day goes to the newer Congress."""
    element = root.find("legislative_congress")
    value = element.get("congress") if element is not None else None
    if not value or ":" not in value:
        return [value] * count
    parts = value.split(":")
    if count < len(parts):
        log.warning("House floor file names Congresses %s but holds %d legislative day(s)", value, count)
    # isdecimal, not isdigit: "²" is a digit int() refuses.
    ordered = sorted(parts, key=int) if all(p.isdecimal() for p in parts) else parts[::-1]
    return [ordered[0]] * (count - 1) + [ordered[-1]]


def _day_index(starts: list[str | None], time: str | None) -> int:
    """Which of the file's legislative days (by their start times) `time` falls in."""
    if not time:
        return len(starts) - 1
    return max([0] + [n for n, start in enumerate(starts) if start and time >= start])


def parse_house_day(content: bytes, source_file: str) -> list[dict]:
    """For each legislative day in the file (usually one; see _day_starts): when the
    House convened and, once that day has ended, when it adjourned and when the House
    next convened or convenes: for the last day, the Clerk's time once it has
    adjourned; for an earlier one, when the next day in the file began, cut to the
    Clerk's minutes. Times are Eastern ("20261113T10:00:00", "20261117T12:00").

    A day with a recess has a convening for each part; the one starting the day is
    when it began. Recesses and the adjournment share an action code, so the last
    before the next day begins is the adjournment. The file's last day has none
    until the Clerk marks it finished; an earlier day is finished once the next begins."""
    root = ET.fromstring(content)
    day = root.find("legislative_day")
    finished = root.find("floor_actions/legislative_day_finished")
    finished_text = _text(root, "floor_actions/legislative_day_finished")
    starts = _day_starts(root)
    congresses = _day_congresses(root, len(starts))
    adjourned_by_day = [[] for _ in starts]
    for time in _action_times(root, HOUSE_ADJOURNED_OR_RECESSED):
        adjourned_by_day[_day_index(starts, time)].append(time)
    rows = []
    for n, start in enumerate(starts):
        last = n == len(starts) - 1
        adjourned = adjourned_by_day[n] if not last or finished_text == "Yes" else []
        if last:
            next_convene = finished.get("next-legislative-day-convenes") if finished is not None else None
        else:
            # "20250103T12:00:00" -> "20250103T12:00", the form the Clerk's next-convene time takes.
            next_convene = starts[n + 1][:len("YYYYMMDDTHH:MM")]
        rows.append({
            "source_file": source_file,
            "congress": congresses[n],
            "legislative_day": day.get("date") if day is not None else None,
            "convene_time": start,
            "adjourn_time": adjourned[-1] if adjourned else None,
            "finished": finished_text if last else "Yes",
            "next_convene_time": next_convene,
        })
    return rows


def parse_house_actions(content: bytes, source_file: str) -> list[dict]:
    """The actions on a measure. On a day spanning two Congresses, each action is
    given the Congress of the legislative day it falls in (parse_house_day)."""
    root = ET.fromstring(content)
    starts = _day_starts(root)
    congresses = _day_congresses(root, len(starts))
    rows = []
    for action in root.iterfind("floor_actions/floor_action"):
        measure, time = _text(action, "action_item"), action.find("action_time")
        if not measure:
            continue
        # itertext: a description can hold links.
        description = action.find("action_description")
        rows.append({
            "source_file": source_file,
            "congress": congresses[_day_index(starts, time.get("for-search") if time is not None else None)],
            "action_id": action.get("unique-id"),
            "action_code": action.get("act-id"),
            "action_time": time.get("for-search") if time is not None else None,
            "measure_number": measure,
            "action_text": " ".join("".join(description.itertext()).split()) or None if description is not None else None,
        })
    return rows


def parse_dir(raw_root: Path) -> tuple[list[dict], list[dict], list[dict], list[dict], list[dict]]:
    house, senate, days, house_days, house_actions = [], [], [], [], []
    for path in sorted(raw_root.glob("house/????-??-??.xml")):
        house.extend(parse_house_week(path.read_bytes(), path.relative_to(raw_root).as_posix()))
    for path in sorted(raw_root.glob("senate/????-??-??.xml")):
        senate.extend(parse_senate_day(path.read_bytes(), path.relative_to(raw_root).as_posix()))
    days_file = raw_root / "senate" / "session_days.xml"
    if days_file.exists():
        days = parse_session_days(days_file.read_bytes(), days_file.relative_to(raw_root).as_posix())
    for path in sorted(raw_root.glob("house_days/????-??-??.xml")):
        content, source_file = path.read_bytes(), path.relative_to(raw_root).as_posix()
        house_days.extend(parse_house_day(content, source_file))
        house_actions.extend(parse_house_actions(content, source_file))
    return house, senate, days, house_days, house_actions
