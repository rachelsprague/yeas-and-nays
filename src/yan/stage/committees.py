"""Flatten congress-legislators' committee files into committees and memberships.

`committees-current.json` lists each House, Senate and joint committee with
its subcommittees nested inside. Both become rows of one table: a
subcommittee's ID is its committee's ID followed by its own two digits (as
the membership file keys it, e.g. SSAF14) and it names its parent.

`committee-membership-current.json` maps each committee or subcommittee ID
to its members: bioguide ID, side (majority or minority), rank on that side,
an optional title (Chairman, Ranking Member, ...), and for joint committees
the member's chamber.

IDs go into page URLs, so a committee ID that isn't a capital H, S or J and
three capital letters (or a subcommittee number that isn't two digits) is
logged and skipped, as is a member entry with a missing or malformed bioguide
ID. Other values of the wrong type are logged and staged as null, as in
yan.stage.legislators. Only current assignments are published, so nothing
here is per Congress.

Committees are secondary to votes: a raw folder without these files (from
before they were ingested) stages no committees rather than failing the run.
A file whose top level is the wrong shape still fails it.
"""

import json
import logging
import re
from pathlib import Path

from yan.stage.legislators import _bioguide, _int, _is_entry, _label, _list, _text

log = logging.getLogger(__name__)

COMMITTEES_FILE = "committees-current.json"
MEMBERSHIP_FILE = "committee-membership-current.json"
COMMITTEE_ID = re.compile(r"[HSJ][A-Z]{3}")
SUBCOMMITTEE_NUMBER = re.compile(r"[0-9]{2}")
MEMBERSHIP_ID = re.compile(r"[HSJ][A-Z]{3}([0-9]{2})?")


def parse_committees(entries: list) -> list[dict]:
    rows = []
    for c in entries:
        if not _is_entry(c):
            continue
        committee_id = _text(c.get("thomas_id"), "thomas_id", "a committee")
        if not committee_id or not COMMITTEE_ID.fullmatch(committee_id):
            log.warning("committees: skipping a committee with malformed ID %s (%s)",
                        _label(c.get("thomas_id")), _label(c.get("name")))
            continue

        def text(entry: dict, field: str, label: str) -> str | None:
            return _text(entry.get(field), field, label)

        rows.append({
            "committee_id": committee_id,
            "parent_committee_id": None,
            "committee_type": text(c, "type", committee_id),
            "name": text(c, "name", committee_id),
            "url": text(c, "url", committee_id),
            "minority_url": text(c, "minority_url", committee_id),
            "jurisdiction": text(c, "jurisdiction", committee_id),
            "jurisdiction_source": text(c, "jurisdiction_source", committee_id),
        })
        for s in _list(c.get("subcommittees")):
            if not _is_entry(s):
                continue
            number = _text(s.get("thomas_id"), "thomas_id", committee_id)
            if not number or not SUBCOMMITTEE_NUMBER.fullmatch(number):
                log.warning("committees: skipping a %s subcommittee with malformed ID %s (%s)",
                            committee_id, _label(s.get("thomas_id")), _label(s.get("name")))
                continue
            sub_id = committee_id + number
            rows.append({
                "committee_id": sub_id,
                "parent_committee_id": committee_id,
                "committee_type": text(c, "type", committee_id),
                "name": text(s, "name", sub_id),
                "url": None,
                "minority_url": None,
                "jurisdiction": None,
                "jurisdiction_source": None,
            })
    return rows


def parse_memberships(rosters: dict) -> list[dict]:
    rows = []
    for committee_id, members in rosters.items():
        if not MEMBERSHIP_ID.fullmatch(committee_id):
            log.warning("committees: skipping members of malformed committee ID %s", _label(committee_id))
            continue
        for m in _list(members):
            if not _is_entry(m):
                continue
            bioguide = _bioguide({"bioguide": m.get("bioguide")}, m.get("name"))
            if not bioguide:
                continue
            label = f"{bioguide} on {committee_id}"
            rows.append({
                "committee_id": committee_id,
                "bioguide_id": bioguide,
                "side": _text(m.get("party"), "party", label),
                "rank": _int(m.get("rank"), "rank", label),
                "title": _text(m.get("title"), "title", label),
                "chamber": _text(m.get("chamber"), "chamber", label),
            })
    return rows


def parse_dir(raw_root: Path) -> tuple[list[dict], list[dict]]:
    committees_path, membership_path = raw_root / COMMITTEES_FILE, raw_root / MEMBERSHIP_FILE
    if not committees_path.exists() or not membership_path.exists():
        log.warning("committees: %s or %s not found; no committees staged", COMMITTEES_FILE, MEMBERSHIP_FILE)
        return [], []
    committees = json.loads(committees_path.read_text())
    if not isinstance(committees, list):
        raise ValueError(f"committees: {COMMITTEES_FILE} top level is {type(committees).__name__}, not a list")
    rosters = json.loads(membership_path.read_text())
    if not isinstance(rosters, dict):
        raise ValueError(f"committees: {MEMBERSHIP_FILE} top level is {type(rosters).__name__}, not a mapping")
    return parse_committees(committees), parse_memberships(rosters)
