"""Parse saved Congress.gov committee meetings into meetings, their committees, witnesses and videos.

Each file under data/raw/committee_meetings/{congress}/{chamber}/ is one
meeting from the API's committee-meeting detail endpoint. A meeting becomes
one row (date, type, status, title, room); each committee it lists becomes a
row of committee_meeting_committees, by the API's committee system code (e.g.
ssbk00, hsif14); each witness it lists (the API lists House witnesses only)
becomes a row of committee_meeting_witnesses, numbered in the API's order; each
video link it lists becomes a row of committee_meeting_videos, numbered the
same way. The API lists a video once it's posted, usually twice: the meeting's
Congress.gov page, then the video itself (the committee's YouTube for the
House, senate.gov's player for the Senate).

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


def parse_meeting(doc, source_file: str) -> tuple[dict | None, list[dict], list[dict], list[dict]]:
    meeting = doc.get("committeeMeeting") if isinstance(doc, dict) else None
    event_id = Path(source_file).stem
    if not isinstance(meeting, dict) or str(meeting.get("eventId")) != event_id:
        log.warning("committee meetings: %s isn't meeting %s; skipped", source_file, event_id)
        return None, [], [], []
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
    witnesses = meeting.get("witnesses") if isinstance(meeting.get("witnesses"), list) else []
    witness_rows = [
        {
            "chamber": row["chamber"],
            "event_id": event_id,
            "ordinal": ordinal,
            "name": _text(w.get("name"), "witness name", label),
            "organization": _text(w.get("organization"), "witness organization", label),
            "position": _text(w.get("position"), "witness position", label),
        }
        for ordinal, w in enumerate((w for w in witnesses if isinstance(w, dict)), start=1)
    ]
    videos = meeting.get("videos") if isinstance(meeting.get("videos"), list) else []
    video_rows = [
        {
            "chamber": row["chamber"],
            "event_id": event_id,
            "ordinal": ordinal,
            "url": _text(v.get("url"), "video url", label),
        }
        for ordinal, v in enumerate((v for v in videos if isinstance(v, dict)), start=1)
    ]
    return row, committee_rows, witness_rows, video_rows


def parse_dir(raw_root: Path) -> tuple[list[dict], list[dict], list[dict], list[dict]]:
    meetings, committees, witnesses, videos = [], [], [], []
    for path in sorted(raw_root.glob("*/*/*.json")):
        source_file = str(path.relative_to(raw_root))
        try:
            doc = json.loads(path.read_text())
        except ValueError:
            log.warning("committee meetings: %s isn't JSON; skipped", source_file)
            continue
        row, committee_rows, witness_rows, video_rows = parse_meeting(doc, source_file)
        if row:
            meetings.append(row)
            committees.extend(committee_rows)
            witnesses.extend(witness_rows)
            videos.extend(video_rows)
    return meetings, committees, witnesses, videos
