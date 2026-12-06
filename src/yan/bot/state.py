"""Bot state, committed to the repo so runs are idempotent: the last vote handled per
chamber, and the laws and vetoes handled (laws_and_vetoes.json's outcome IDs). A vote
or outcome is "handled" once it has been posted or skipped, so nothing is posted twice
and later corrections to an old vote don't trigger a repost (STYLE.md pacing rules).

    {"house": {"last_vote_id": "h119-2-0333"}, "senate": {"last_vote_id": "s119-2-0262"},
     "laws": {"handled": ["119-hr-185:became_law", ...]}}

"laws" is absent until the bot first runs with laws_and_vetoes.json (load gives None);
the run then marks every outcome already on file as handled, so it doesn't post them."""

import json
from pathlib import Path

from yan.config import DATA_DIR

STATE_PATH = DATA_DIR / "bot" / "state.json"
CHAMBERS = ("house", "senate")
LAWS = "laws"


def vote_order(vote_id: str) -> tuple[int, int, int]:
    """Sort key for a vote ID like h119-2-0317: (congress, session, roll)."""
    congress, session, roll = vote_id[1:].split("-")
    return int(congress), int(session), int(roll)


def load(path: Path = STATE_PATH) -> dict:
    """{chamber: last vote ID or None, ..., "laws": sorted outcome IDs handled, or None}."""
    if not path.exists():
        return {**{chamber: None for chamber in CHAMBERS}, LAWS: None}
    data = json.loads(path.read_text())
    state = {chamber: data.get(chamber, {}).get("last_vote_id") for chamber in CHAMBERS}
    state[LAWS] = data[LAWS]["handled"] if LAWS in data else None
    return state


def save(state: dict, path: Path = STATE_PATH) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    doc = {chamber: {"last_vote_id": state[chamber]} for chamber in CHAMBERS}
    if state.get(LAWS) is not None:
        doc[LAWS] = {"handled": sorted(set(state[LAWS]))}
    path.write_text(json.dumps(doc, indent=2, sort_keys=True) + "\n")


def is_new(vote_id: str, chamber_state: str | None) -> bool:
    return chamber_state is None or vote_order(vote_id) > vote_order(chamber_state)
