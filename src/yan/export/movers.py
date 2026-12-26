"""Who made the motion a House roll call decided, and who offered the amendment one
decided, for the vote's page; and the running log of House floor motions
(house_floor_motions.json) the first comes from. Called by yan.export.json_export.run.

The House Clerk's floor proceedings record a motion as it's made ("Mr. Guest moved to
suspend the rules and pass the bill.") and, later, its result, with the roll call if
there was one ("On motion to suspend the rules ... (Roll no. 300)."). The two can be
days apart (a vote postponed to the next week), and the pipeline keeps only this week's
files, so the lines are logged as they're seen and paired from the whole log.

Members are found by the name the Clerk gives them, which is the same in its floor
proceedings and its roll calls ("Carter (GA)", "Scott, Austin"): a name is matched to a
member only if it stood for exactly one member on the vote's date (house_clerk_names).
An amendment's sponsor comes from the roll call itself ("Roy of Texas Amendment No. 6"),
matched by surname and state the same way. Anything that doesn't match exactly one
member is left out: no mover is shown rather than a guess.

A Senate amendment's sponsor comes from Congress.gov (the senate_amendment_sponsors
mart), which gives it by bioguide ID; the Senate's roll calls don't name who made a
motion, so Senate votes have no motion_by.
"""

import datetime as dt
import json
import re
import unicodedata
from collections import defaultdict
from pathlib import Path

from yan.stage.directory import STATES

# A log entry's keys, as motion_entry writes them.
ENTRY_KEYS = ("action_id", "congress", "day", "time", "measure", "line", "motion", "mover", "vote_id")


def load_motions(path: Path) -> list[dict]:
    """The lines logged in the last export's house_floor_motions.json, or none."""
    return json.loads(path.read_text())["lines"] if path.exists() else []


def motion_entry(row: dict) -> dict:
    """One house_floor_motions mart row as the log keeps it."""
    day = row["legislative_day"]
    return {
        "action_id": row["action_id"],
        "congress": row["congress"],
        "day": day.isoformat() if isinstance(day, dt.date) else day,
        "time": row["action_time_et"].isoformat() if isinstance(row["action_time_et"], dt.datetime)
        else row["action_time_et"],
        "measure": row["measure_number"],
        "line": row["line"],
        "motion": row["motion"],
        "mover": row["mover"],
        "vote_id": row["vote_id"],
    }


def _order(entry: dict) -> tuple:
    # The Clerk's IDs count up through a day; they break a tie between lines logged the same second.
    return entry["time"], int(entry["action_id"]) if entry["action_id"].isdecimal() else 0, entry["action_id"]


def merge_motions(logged: list[dict], current: list[dict]) -> list[dict]:
    """The running log of motions and results, oldest first. A logged line from a day
    the files on hand cover is replaced by what those files say now (the Clerk can
    correct a day's file); one from an older day is kept as logged."""
    entries = [motion_entry(row) for row in current]
    days = {e["day"] for e in entries}
    kept = [e for e in logged if e["day"] not in days]
    return sorted(kept + entries, key=_order)


def paired_motions(log: list[dict]) -> dict[str, dict]:
    """vote_id -> the motion line for each roll call that decided a motion. A result is
    paired with the latest motion of its kind on the same measure (or with no measure,
    as a motion to adjourn) in the same Congress that no earlier result decided: so a
    motion decided by voice vote isn't credited with a later roll call."""
    open_motions = {}
    pairs = {}
    for entry in log:  # oldest first
        key = (entry["congress"], entry["measure"], entry["motion"])
        if entry["line"] == "motion":
            open_motions[key] = entry
            continue
        motion = open_motions.pop(key, None)
        if motion and entry["vote_id"]:
            pairs[entry["vote_id"]] = motion
    return pairs


def plain(name: str) -> str:
    """`name` without accents and with single spaces, as house_clerk_names keeps names."""
    decomposed = unicodedata.normalize("NFKD", name)
    return " ".join("".join(c for c in decomposed if not unicodedata.combining(c)).split())


class ClerkNames:
    """The Clerk's names for House members (house_clerk_names rows), and who each stood
    for on a date."""

    def __init__(self, rows: list[dict]):
        self.by_name = defaultdict(list)
        self.by_state = defaultdict(list)
        for row in rows:
            entry = (row["bioguide_id"], row["clerk_name"], row["state"], row["first_vote_date"],
                     row["last_vote_date"])
            self.by_name[(row["congress"], row["clerk_name"])].append(entry)
            self.by_state[(row["congress"], row["state"])].append(entry)

    @staticmethod
    def _one(entries, on: dt.date) -> str | None:
        members = {bioguide_id for bioguide_id, _, _, first, last in entries if first <= on <= last}
        return members.pop() if len(members) == 1 else None

    def member(self, congress: int, name: str, on: dt.date) -> str | None:
        """The member the Clerk's `name` ("Carter (GA)") stood for on `on`, if exactly one."""
        return self._one(self.by_name.get((congress, plain(name)), []), on)

    def member_from(self, congress: int, state: str, name: str, on: dt.date) -> str | None:
        """The member from `state` that a roll call's amendment author names, by surname
        ("Roy") or first name and surname ("Austin Scott"), if exactly one on `on`."""
        words = plain(name)
        matches = []
        for entry in self.by_state.get((congress, state), []):
            surname, _, first = re.sub(r" \([A-Z]{2}\)$", "", entry[1]).partition(", ")
            if words in (surname, f"{first} {surname}" if first else surname):
                matches.append(entry)
        return self._one(matches, on)


# "Roy of Texas Amendment No. 6", "Waters of California Part B Amendment No. 3",
# "Carter of Texas Amendment En Bloc No. 2", "Austin Scott of Georgia Amendment".
_AUTHOR = re.compile(r"^(.+?) of ([A-Za-z .]+?) (?:Part [A-Z] )?Amendment\b", re.IGNORECASE)


def amendment_author(author: str | None) -> tuple[str, str] | None:
    """(name, state code) from a House roll call's amendment author, or None if it
    doesn't read as one."""
    match = _AUTHOR.match(" ".join((author or "").split()))
    if not match:
        return None
    state = STATES.get(match.group(2).upper())
    return (match.group(1), state) if state else None


def vote_movers(votes: list[dict], log: list[dict], names: ClerkNames,
                senate_sponsors: dict[str, str] | None = None) -> dict[str, dict]:
    """vote_id -> what the vote's page says about who brought the question: for a House
    roll call on a motion, `motion_by` (the member, the kind of motion, and the day of the
    Clerk's floor proceedings that recorded it); for one on an amendment, `amendment_by`
    (its sponsor). For a Senate roll call on an amendment, or on a motion about one,
    `amendment_by` is its sponsor from Congress.gov (`senate_sponsors`, vote_id ->
    bioguide ID, the senate_amendment_sponsors mart, which export narrows to sponsors the
    roll call lists). Only votes with a member matched are included."""
    pairs = paired_motions(log)
    movers = {}
    for vote in votes:
        if vote["chamber"] == "senate" and (sponsor := (senate_sponsors or {}).get(vote["vote_id"])):
            movers[vote["vote_id"]] = {"amendment_by": {"bioguide_id": sponsor}}
        if vote["chamber"] != "house":
            continue
        found = {}
        motion = pairs.get(vote["vote_id"])
        if motion:
            member = names.member(vote["congress"], motion["mover"], vote["vote_date"])
            if member:
                found["motion_by"] = {"bioguide_id": member, "motion": motion["motion"], "day": motion["day"]}
        author = amendment_author(vote.get("amendment_author"))
        if author:
            member = names.member_from(vote["congress"], author[1], author[0], vote["vote_date"])
            if member:
                found["amendment_by"] = {"bioguide_id": member}
        if found:
            movers[vote["vote_id"]] = found
    return movers
