"""Posts for the site's hand-written notes (site/_data/notes.yml), following the STYLE.md
template for them:

    {note text}
    Source: {source}
    yeasandnaysdata.com/notes/

Only notes written by hand are posted, not the ones the site writes from the floor data
each build (site/_plugins/notes.rb), which can come every few days in a recess. Each
note is posted once, within a couple of days of its date, after it shows on /notes/.
"""

import datetime as dt
from pathlib import Path

import yaml

from yan.bot.format import MAX_GRAPHEMES, display_url, grapheme_length
from yan.bot.laws import one_line
from yan.config import REPO_ROOT, SITE_URL

NOTES_PATH = REPO_ROOT / "site" / "_data" / "notes.yml"
NOTES_URL = f"{SITE_URL}/notes/"
# A note first seen longer than this after its date isn't posted: notes are posted the
# day they go up, and an old one is out of date (or the bot was paused).
MAX_NOTE_AGE = dt.timedelta(days=2)
REQUIRED = ("date", "until", "text", "source", "url")


def load_notes(path: Path | None = None) -> list[dict] | None:
    """Every well-formed note in path (NOTES_PATH by default), oldest first; None without
    the file. The site build fails on a malformed entry (notes.rb), so one is left out here
    until it's fixed."""
    path = path or NOTES_PATH
    if not path.exists():
        return None
    entries = yaml.safe_load(path.read_text()) or []
    notes = []
    for entry in entries if isinstance(entries, list) else []:
        if not isinstance(entry, dict) or any(not str(entry.get(k) or "").strip() for k in REQUIRED):
            continue
        try:
            note = {**entry, "date": _date(entry["date"]), "until": _date(entry["until"])}
        except (TypeError, ValueError):
            continue
        notes.append(note)
    return sorted(notes, key=lambda n: n["date"])


def _date(value) -> dt.date:
    if isinstance(value, dt.date):
        return value
    return dt.date.fromisoformat(value)


def note_id(note: dict) -> str:
    """Date, chamber and source link, not the text: fixing a typo in a note posted
    already doesn't post it again."""
    return f"{note['date'].isoformat()}:{note.get('chamber') or 'both'}:{note['url']}"


def skip_reason(note: dict, today: dt.date) -> str | None:
    """Why the note is marked handled without a post, or None to post it. A note dated
    after today waits (see `waiting`)."""
    if not one_line(str(note["text"])) or not one_line(str(note["source"])):
        return "text or source isn't one line of text"
    if today > note["until"]:
        return "past its until date"
    if today - note["date"] > MAX_NOTE_AGE:
        return f"more than {MAX_NOTE_AGE.days} days old when first seen"
    return None


def waiting(note: dict, today: dt.date) -> bool:
    """Dated after today: it goes up on its date."""
    return note["date"] > today


def format_note_post(note: dict) -> str | None:
    """The post, or None if it doesn't fit (notes are a sentence or two; none is cut)."""
    text = f"{str(note['text']).strip()}\nSource: {str(note['source']).strip()}\n{display_url(NOTES_URL)}"
    return text if grapheme_length(text) <= MAX_GRAPHEMES else None
