"""Parse saved Congress.gov committee meetings into meetings and their committees.

Each file under data/raw/committee_meetings/{congress}/{chamber}/ is one
meeting from the API's committee-meeting detail endpoint. A meeting becomes
one row (date, type, status, title, room); each committee it lists becomes a
row of committee_meeting_committees, by the API's committee system code (e.g.
ssbk00, hsif14).

Values are staged as strings, as recorded. A value of the wrong type is logged
and staged as null. A file that isn't a meeting, or whose event ID doesn't match
its file name, is logged and skipped: committee meetings are secondary to votes,
so a bad file never fails the run. A raw folder without meetings stages none.
"""

import json
import logging
from pathlib import Path

log = logging.getLogger(__name__)


def _text(value, field: str, label: str) -> str | None:
    if value is None or isinstance(value, str):
        return value.strip() if isinstance(value, str) else None
    if isinstance(value, int) and not isinstance(value, bool):
        return str(value)
    log.warning("committee meetings: %s: %s is %s, not text; staged as null", label, field, type(value).__name__)
    return None


def parse_meeting(doc, source_file: str) -> tuple[dict | None, list[dict]]:
    meeting = doc.get("committeeMeeting") if isinstance(doc, dict) else None
    event_id = Path(source_file).stem
    if not isinstance(meeting, dict) or str(meeting.get("eventId")) != event_id:
        log.warning("committee meetings: %s isn't meeting %s; skipped", source_file, event_id)
        return None, []
    label = f"meeting {event_id}"
    location = meeting.get("location") if isinstance(meeting.get("location"), dict) else {}
    row = {
        "source_file": source_file,
        "congress": _text(meeting.get("congress"), "congress", label),
        "chamber": _text(meeting.get("chamber"), "chamber", label),
        "event_id": event_id,
        "meeting_date": _text(meeting.get("date"), "date", label),
        "meeting_type": _text(meeting.get("type"), "type", label),
        "meeting_status": _text(meeting.get("meetingStatus"), "meetingStatus", label),
        "title": _text(meeting.get("title"), "title", label),
        "building": _text(location.get("building"), "building", label),
        "room": _text(location.get("room"), "room", label),
        "update_date": _text(meeting.get("updateDate"), "updateDate", label),
    }
    committees = meeting.get("committees") if isinstance(meeting.get("committees"), list) else []
    committee_rows = [
        {
            "chamber": row["chamber"],
            "event_id": event_id,
            "system_code": _text(c.get("systemCode"), "systemCode", label),
            "name": _text(c.get("name"), "committee name", label),
        }
        for c in committees if isinstance(c, dict)
    ]
    return row, committee_rows


def parse_dir(raw_root: Path) -> tuple[list[dict], list[dict]]:
    meetings, committees = [], []
    for path in sorted(raw_root.glob("*/*/*.json")):
        source_file = str(path.relative_to(raw_root))
        try:
            doc = json.loads(path.read_text())
        except ValueError:
            log.warning("committee meetings: %s isn't JSON; skipped", source_file)
            continue
        row, committee_rows = parse_meeting(doc, source_file)
        if row:
            meetings.append(row)
            committees.extend(committee_rows)
    return meetings, committees
