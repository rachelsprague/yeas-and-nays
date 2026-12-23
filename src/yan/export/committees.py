"""committees.json, members' committee assignments, and committee meetings
(closed_meetings.json, hearings.json, open_meetings.json). Called by
yan.export.json_export.run."""

import datetime as dt
import json
from collections import defaultdict
from pathlib import Path

from yan.config import CONGRESS
from yan.export.common import one_line


CHAMBER_ORDER = {"house": 0, "senate": 1, "joint": 2}


def closed_meetings_document(meetings: list[dict], committees: list[dict]) -> list[dict]:
    """Closed committee meetings, earliest first, each with the committees meeting (in the
    order given; a meeting the API lists no committee for has none). Titles go on one line
    (some carry line breaks, bullets or tabs)."""
    by_meeting = defaultdict(list)
    for c in committees:
        by_meeting[c["meeting_id"]].append({"committee_id": c["committee_id"], "name": c["name"]})
    return [{**m, "title": one_line(m["title"]), "committees": by_meeting.get(m["meeting_id"], [])}
            for m in meetings]


def load_logged_meetings(path: Path, key: str) -> list[dict]:
    """The list under `key` in the last export's file at `path` (closed_meetings.json,
    hearings.json or open_meetings.json), or none if there is no file."""
    return json.loads(path.read_text())[key] if path.exists() else []


def merge_logged_meetings(logged: list[dict], meetings: list[dict], meeting_ids: set[str]) -> list[dict]:
    """Closed meetings, hearings or open meetings from the warehouse (`meetings`, as
    closed_meetings_document or hearings_document gives them), plus each logged one the
    warehouse no longer has at all (`meeting_ids`), still of this Congress or later;
    earliest first.

    Ingest keeps a meeting's raw file once saved, but the raw files live in a cache, and
    after a cache loss it refetches only the last 30 days of updates, so older meetings
    would drop off the site. A meeting the warehouse has, closed or not, is taken from the
    warehouse, so an update (or a meeting no longer closed) still shows.

    A kept meeting's title goes on one line too, since one logged before that rule may
    still have line breaks."""
    kept = [{**m, "title": one_line(m["title"])}
            for m in logged if m["meeting_id"] not in meeting_ids and int(m["congress"]) >= CONGRESS]

    def order(m):
        when = m["meeting_time_et"]
        return when.isoformat() if isinstance(when, dt.datetime) else when, m["chamber"], m["meeting_id"]
    return sorted(meetings + kept, key=order)


def hearings_document(hearings: list[dict], committees: list[dict], witnesses: list[dict]) -> list[dict]:
    """Open hearings, earliest first, each with its committees (as closed_meetings_document)
    and its witnesses in the order given (none for a hearing the API lists none for)."""
    by_meeting = defaultdict(list)
    for w in witnesses:
        by_meeting[w["meeting_id"]].append({k: v for k, v in w.items() if k != "meeting_id"})
    return [{**h, "witnesses": by_meeting.get(h["meeting_id"], [])}
            for h in closed_meetings_document(hearings, committees)]


def committees_document(committees: list[dict], members: list[dict]) -> list[dict]:
    """Full committees by chamber (House, Senate, joint) and name, each with its members
    (majority first, by rank) and its subcommittees by name, each with theirs."""
    roster = defaultdict(list)
    for m in members:
        roster[m["committee_id"]].append({k: v for k, v in m.items() if k != "committee_id"})
    subs = defaultdict(list)
    for c in committees:
        if c["parent_committee_id"]:
            subs[c["parent_committee_id"]].append({
                "committee_id": c["committee_id"], "name": c["name"],
                "member_count": c["member_count"], "members": roster[c["committee_id"]],
            })
    docs = []
    for c in committees:
        if c["parent_committee_id"]:
            continue
        doc = {k: v for k, v in c.items() if k != "parent_committee_id"}
        doc["members"] = roster[c["committee_id"]]
        doc["subcommittees"] = sorted(subs[c["committee_id"]], key=lambda s: (s["name"] or "", s["committee_id"]))
        docs.append(doc)
    return sorted(docs, key=lambda d: (CHAMBER_ORDER.get(d["chamber"], 3), d["name"] or "", d["committee_id"]))


def member_assignments(committees: list[dict], members: list[dict]) -> dict[str, list[dict]]:
    """Each member's assignments: committees by name, each followed by the member's
    subcommittees on it by name. A subcommittee names its committee, so one listed
    without its committee still shows where it belongs."""
    by_id = {c["committee_id"]: c for c in committees}
    assignments = defaultdict(list)
    for m in members:
        c = by_id[m["committee_id"]]
        parent = by_id.get(c["parent_committee_id"]) if c["parent_committee_id"] else None
        assignments[m["bioguide_id"]].append({
            "committee_id": c["committee_id"],
            "name": c["name"],
            "chamber": c["chamber"],
            "parent_committee_id": c["parent_committee_id"],
            "parent_name": parent["name"] if parent else None,
            "side": m["side"],
            "rank": m["rank"],
            "title": m["title"],
        })

    def order(a: dict) -> tuple:
        committee = a["parent_name"] if a["parent_committee_id"] else a["name"]
        return (committee or "", a["parent_committee_id"] or a["committee_id"],
                a["parent_committee_id"] is not None, a["name"] or "", a["committee_id"])

    return {bioguide_id: sorted(rows, key=order) for bioguide_id, rows in assignments.items()}
