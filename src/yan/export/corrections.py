"""Corrections to a vote's official record, found by comparing each vote with its last export.

Ingest re-downloads the most recent votes each run (config.REFRESH_RECENT), so a
revised House Clerk or Senate file flows into the warehouse. Before export
overwrites data/out/votes/{vote_id}.json, `find` compares the file already there
with the one about to be written. A change to the result, a count, or a
member's recorded position is a correction:

    {"vote_id": "s119-1-0201", "seen_on": "2026-11-28",
     "fields": {"yea_count": [52, 51], "nay_count": [47, 48]},
     "positions": {"S000001": ["Yea", "Nay"]}}

Old and new values are kept, so the history is complete without the old files.
`seen_on` is the Eastern date this site first saw the change: the official files
don't date their revisions. Entries are never removed; data/out/corrections.json
holds them all, oldest first, and each vote's file carries its own.

A member who is in only one of the two files is left out of `positions`: that
comes from our member data, not the vote record, unless the counts changed too.
A change on more than MAX_VOTES votes in one run is taken to come from our own
code or data (a new way of exporting positions, a fixed member ID), not the
official record, so nothing is logged and the run warns instead.
"""

import json
import logging
from pathlib import Path

log = logging.getLogger(__name__)

# The vote fields that make up the official result and tally.
FIELDS = ("result", "yea_count", "nay_count", "present_count", "not_voting_count")
# More votes than this changed in one run: a change on our side, not a correction.
MAX_VOTES = 5


def compare(old: dict, new: dict) -> dict | None:
    """The changed fields and positions between two vote documents, or None if none changed."""
    fields = {f: [old["vote"].get(f), new["vote"].get(f)] for f in FIELDS
              if old["vote"].get(f) != new["vote"].get(f)}
    old_pos, new_pos = old.get("positions") or {}, new.get("positions") or {}
    # Members in only one file count only when the tally moved too (see module docstring).
    ids = old_pos.keys() | new_pos.keys() if fields else old_pos.keys() & new_pos.keys()
    positions = {i: [old_pos.get(i), new_pos.get(i)] for i in sorted(ids) if old_pos.get(i) != new_pos.get(i)}
    if not fields and not positions:
        return None
    return {"fields": fields, "positions": positions}


def find(vote_dir: Path, docs: dict[str, dict], seen_on: str) -> list[dict]:
    """New corrections: votes whose exported file differs from `docs` (vote_id -> document).

    A vote with no file yet is new, not corrected. Returns [] and warns when more
    than MAX_VOTES votes changed (see module docstring)."""
    found = []
    for vote_id, doc in docs.items():
        path = vote_dir / f"{vote_id}.json"
        if not path.exists():
            continue
        if change := compare(json.loads(path.read_text()), doc):
            found.append({"vote_id": vote_id, "seen_on": seen_on, **change})
    if len(found) > MAX_VOTES:
        # A workflow command, so the run page shows it (as report_dbt_warnings does).
        print(f"::warning title=Corrections not logged::{len(found)} votes changed since the last export "
              f"(e.g. {found[0]['vote_id']}), more than {MAX_VOTES}: taken as a change in this site's code "
              "or data, not the official record.")
        return []
    for c in found:
        log.info("export: correction to %s seen (%s)", c["vote_id"], ", ".join([*c["fields"], *c["positions"]]))
    return found


def load(path: Path) -> list[dict]:
    """Corrections logged so far; none before the first export."""
    return json.loads(path.read_text())["corrections"] if path.exists() else []
