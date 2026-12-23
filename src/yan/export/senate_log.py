"""The Senate floor log's running logs (senate_floor_actions.json,
senate_voice_confirmations.json) and how the Senate passed each measure without a roll
call, for the vote page's path. Called by yan.export.json_export.run."""

import datetime as dt
import json
from pathlib import Path

from yan.export.common import BILL_TYPE_ORDER, one_line
from yan.ingest.floor import SENATE_DAY_URL
from yan.measures import bill_label


def load_senate_actions(path: Path) -> list[dict]:
    """The actions logged in the last export's senate_floor_actions.json, or none."""
    return json.loads(path.read_text())["actions"] if path.exists() else []


def senate_action_entry(action: dict, latest_votes: dict) -> dict:
    """One senate_floor_actions mart row from the floor log, as logged."""
    day = action["action_date"]
    day = day if isinstance(day, dt.date) else dt.date.fromisoformat(day)
    bill = (action["congress"], action["bill_type"], action["bill_number"])
    return {
        "action_id": action["action_id"],
        "action_date": day.isoformat(),
        "congress": action["congress"],
        "bill_type": action["bill_type"],
        "bill_number": action["bill_number"],
        "measure_label": bill_label(action["bill_type"], action["bill_number"]),
        "title": one_line(action["title"]),
        "kind": action["kind"],
        "method": action["method"],
        "action_text": one_line(action["action_text"]),
        "congress_gov_url": action["congress_gov_url"],
        "floor_log_url": SENATE_DAY_URL.format(day=day),
        "vote_id": latest_votes.get(bill),
    }


def merge_senate_actions(logged: list[dict], floor_log: list[dict], floor_log_days: set[str],
                         latest_votes: dict) -> list[dict]:
    """The running log of measures the Senate decided without a roll call, newest first.

    senate.gov keeps its daily floor log for only the current session, and ingest only its last
    few session days, so entries are kept once logged. A logged entry on a day the floor
    log on hand covers (`floor_log_days`) is replaced by what that log says now; one on an
    older day is kept as logged. Each entry's `vote_id` (the measure's latest roll call on
    this site, from `latest_votes`, keyed by congress, bill type and number) is refreshed,
    so a later roll call is linked."""
    entries = {e["action_id"]: e for e in logged if e["action_date"] not in floor_log_days}
    for action in floor_log:
        entry = senate_action_entry(action, latest_votes)
        entries[entry["action_id"]] = entry
    for entry in entries.values():
        entry["vote_id"] = latest_votes.get((entry["congress"], entry["bill_type"], entry["bill_number"]))

    def within_day(e):
        # Bills, then joint, concurrent and simple resolutions; numbers in numeric order.
        rank = BILL_TYPE_ORDER.index(e["bill_type"]) if e["bill_type"] in BILL_TYPE_ORDER else len(BILL_TYPE_ORDER)
        return rank, int(e["bill_number"]) if e["bill_number"].isdigit() else 0, e["action_id"]
    # Newest day first; sorted is stable, so each day keeps the order above.
    return sorted(sorted(entries.values(), key=within_day), key=lambda e: e["action_date"], reverse=True)


def load_voice_confirmations(path: Path) -> list[dict]:
    """The days logged in the last export's senate_voice_confirmations.json, or none."""
    return json.loads(path.read_text())["days"] if path.exists() else []


def voice_confirmation_days(confirmations: list[dict]) -> list[dict]:
    """senate_voice_confirmations mart rows (or rows built the same way) counted per day:
    nominations, the people they name, and how many of each were military."""
    days = {}
    for c in confirmations:
        day = c["action_date"]
        day = day if isinstance(day, dt.date) else dt.date.fromisoformat(day)
        entry = days.setdefault(day, {
            "date": day.isoformat(), "congress": c["congress"],
            "nominations": 0, "nominees": 0, "military_nominations": 0, "military_nominees": 0,
            "floor_log_url": SENATE_DAY_URL.format(day=day),
        })
        entry["nominations"] += 1
        entry["nominees"] += c["nominees"]
        if c["is_military"]:
            entry["military_nominations"] += 1
            entry["military_nominees"] += c["nominees"]
    return list(days.values())


def merge_voice_confirmations(logged: list[dict], confirmations: list[dict],
                              floor_log_days: set[str]) -> list[dict]:
    """The running log of nominations confirmed by voice vote, one entry per day, newest
    first. As in merge_senate_actions, a logged day the floor log on hand covers
    (`floor_log_days`) is replaced by what that log says now (and dropped if it lists none
    now); an older day is kept as logged."""
    days = {d["date"]: d for d in logged if d["date"] not in floor_log_days}
    for entry in voice_confirmation_days(confirmations):
        days[entry["date"]] = entry
    return sorted(days.values(), key=lambda d: d["date"], reverse=True)


def senate_passages(actions: list[dict], logged: list[dict]) -> dict[tuple, dict]:
    """How the Senate passed or agreed to each measure without a roll call, by (congress,
    bill_type, bill_number): the latest such action's date and method, and whether it was
    without amendment, from the warehouse (floor log and Congress.gov) and the running log.
    For the vote page's path."""
    passages = {}
    for a in [*actions, *logged]:
        if a["kind"] not in ("passed", "agreed_to"):
            continue
        day = a["action_date"]
        day = day.isoformat() if isinstance(day, dt.date) else day
        bill = (a["congress"], a["bill_type"], a["bill_number"])
        if bill not in passages or day > passages[bill]["date"]:
            passages[bill] = {"date": day, "method": a["method"],
                              # As bill_milestones reads Congress.gov's passage action.
                              "unamended": "passed senate without amendment" in (a.get("action_text") or "").lower()}
    return passages
