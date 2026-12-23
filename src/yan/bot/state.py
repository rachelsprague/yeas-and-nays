"""Bot state, committed to the repo so runs are idempotent: the last vote handled per
chamber, and the IDs handled of each other kind of post: laws and vetoes
(laws_and_vetoes.json's outcome IDs), corrections (yan.bot.corrections) and notes
(yan.bot.notes). A vote or other item is "handled" once it has been posted or
skipped, so nothing is posted twice.

    {"house": {"last_vote_id": "h119-2-0333"}, "senate": {"last_vote_id": "s119-2-0262"},
     "laws": {"handled": ["119-hr-185:became_law", ...]},
     "corrections": {"handled": ["s119-1-0201:2026-11-28", ...]},
     "notes": {"handled": ["2026-12-21:house:https://...", ...]}}

A kind is absent until the bot first runs with its source on file (load gives None);
the run then marks every item already there as handled, so it doesn't post them."""

import json
from pathlib import Path

from yan.config import DATA_DIR

STATE_PATH = DATA_DIR / "bot" / "state.json"
CHAMBERS = ("house", "senate")
LAWS = "laws"
CORRECTIONS = "corrections"
NOTES = "notes"
# Kinds of post tracked by the IDs handled, each {"handled": [...]} in the file.
HANDLED = (LAWS, CORRECTIONS, NOTES)


def vote_order(vote_id: str) -> tuple[int, int, int]:
    """Sort key for a vote ID like h119-2-0317: (congress, session, roll)."""
    congress, session, roll = vote_id[1:].split("-")
    return int(congress), int(session), int(roll)


def load(path: Path = STATE_PATH) -> dict:
    """{chamber: last vote ID or None, ..., kind: sorted IDs handled, or None, ...}."""
    if not path.exists():
        return {**{chamber: None for chamber in CHAMBERS}, **{kind: None for kind in HANDLED}}
    data = json.loads(path.read_text())
    state = {chamber: data.get(chamber, {}).get("last_vote_id") for chamber in CHAMBERS}
    for kind in HANDLED:
        state[kind] = data[kind]["handled"] if kind in data else None
    return state


def save(state: dict, path: Path = STATE_PATH) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    doc = {chamber: {"last_vote_id": state[chamber]} for chamber in CHAMBERS}
    for kind in HANDLED:
        if state.get(kind) is not None:
            doc[kind] = {"handled": sorted(set(state[kind]))}
    path.write_text(json.dumps(doc, indent=2, sort_keys=True) + "\n")


def is_new(vote_id: str, chamber_state: str | None) -> bool:
    return chamber_state is None or vote_order(vote_id) > vote_order(chamber_state)
