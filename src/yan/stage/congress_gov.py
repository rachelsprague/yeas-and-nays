"""Parse Congress.gov responses: bills (details), CRS summaries (one per bill version), bill
actions, bill text versions, Senate amendments' sponsors, and the bills each member
sponsored and cosponsored."""

import json
import logging
import re
from pathlib import Path

log = logging.getLogger(__name__)

# Bill numbers go into URLs and file names downstream, so a response's number must be
# plain ASCII digits (the same limit as measures.parse_measure).
BILL_NUMBER = re.compile(r"[0-9]{1,6}")
CONGRESS = re.compile(r"[0-9]{1,3}")
BILL_TYPE = re.compile(r"[A-Za-z]{1,8}")


def bill_number(value) -> str:
    """A Congress.gov bill number as text, or ValueError when it isn't one to six ASCII digits."""
    text = str(value)
    if not BILL_NUMBER.fullmatch(text):
        raise ValueError(f"congress.gov bill number {text[:20]!r} is not one to six ASCII digits")
    return text


def congress_number(value) -> str:
    """A Congress.gov congress number as text, or ValueError when it isn't one to three ASCII digits."""
    text = str(value)
    if not CONGRESS.fullmatch(text):
        raise ValueError(f"congress.gov congress {text[:20]!r} is not one to three ASCII digits")
    return text


def bill_type(value) -> str:
    """A Congress.gov bill type (hr, sjres, ...) lowercased, or ValueError when it isn't one to eight ASCII letters."""
    if not isinstance(value, str) or not BILL_TYPE.fullmatch(value):
        raise ValueError(f"congress.gov bill type {str(value)[:20]!r} is not one to eight ASCII letters")
    return value.lower()


def parse_summaries(content: bytes, source_file: str) -> list[dict]:
    doc = json.loads(content)
    request = doc["request"]
    return [
        {
            "source_file": source_file,
            "congress": congress_number(request["congress"]),
            "bill_type": bill_type(request["billType"]),
            "bill_number": bill_number(request["billNumber"]),
            "version_code": s.get("versionCode"),
            "action_date": s.get("actionDate"),
            "action_desc": s.get("actionDesc"),
            "update_date": s.get("updateDate"),
            "summary_html": s.get("text"),
        }
        for s in doc["summaries"]
    ]


def parse_actions(content: bytes, source_file: str) -> list[dict]:
    """One row per recorded action. The API lists up to 250, newest first; a bill with more
    is logged, and its oldest actions are left out."""
    doc = json.loads(content)
    request = doc["request"]
    actions = doc["actions"]
    count = (doc.get("pagination") or {}).get("count")
    if isinstance(count, int) and count > len(actions):
        log.warning("congress.gov %s: %d of %d actions fetched", source_file, len(actions), count)
    return [
        {
            "source_file": source_file,
            "congress": congress_number(request["congress"]),
            "bill_type": bill_type(request["billType"]),
            "bill_number": bill_number(request["billNumber"]),
            "action_date": a.get("actionDate"),
            "action_code": a.get("actionCode"),
            "action_type": a.get("type"),
            "source_system_code": str((a.get("sourceSystem") or {}).get("code", "")) or None,
            "action_text": a.get("text"),
        }
        for a in actions
    ]


def parse_text_versions(content: bytes, source_file: str) -> list[dict]:
    """One row per official text version of a bill (Introduced in House, Engrossed
    Amendment Senate, Enrolled Bill, Public Law...), in the API's order, with the links to
    its formatted text and PDF. `version_date` is as the API gives it, a UTC time at the
    start of the day in Washington (or null: an enrolled bill often has none); `position`
    is the version's place in the API's list, counted from 0."""
    doc = json.loads(content)
    request = doc["request"]
    rows = []
    for position, v in enumerate(doc["textVersions"]):
        urls = {f.get("type"): f.get("url") for f in v.get("formats") or [] if isinstance(f, dict)}
        rows.append({
            "source_file": source_file,
            "congress": congress_number(request["congress"]),
            "bill_type": bill_type(request["billType"]),
            "bill_number": bill_number(request["billNumber"]),
            "position": str(position),
            "version_type": v.get("type"),
            "version_date": v.get("date"),
            "text_url": urls.get("Formatted Text"),
            "pdf_url": urls.get("PDF"),
        })
    return rows


def parse_text_versions_dir(raw_root: Path) -> list[dict]:
    """Every bill's text versions from everything under data/raw/congress_gov/."""
    rows = []
    for path in sorted(raw_root.glob("*/text/*.json")):
        rows += parse_text_versions(path.read_bytes(), str(path.relative_to(raw_root)))
    return rows


def parse_actions_dir(raw_root: Path) -> list[dict]:
    """Every bill's actions from everything under data/raw/congress_gov/."""
    rows = []
    for path in sorted(raw_root.glob("*/actions/*.json")):
        rows += parse_actions(path.read_bytes(), str(path.relative_to(raw_root)))
    return rows


def parse_bill(content: bytes, source_file: str) -> dict:
    bill = json.loads(content)["bill"]
    # A bill has one sponsor; the API returns a list. (Committee-reported
    # measures can have none.)
    sponsor = (bill.get("sponsors") or [{}])[0]
    return {
        "source_file": source_file,
        "congress": congress_number(bill["congress"]),
        "bill_type": bill_type(bill["type"]),
        "bill_number": bill_number(bill["number"]),
        "title": bill.get("title"),
        "introduced_date": bill.get("introducedDate"),
        "origin_chamber": bill.get("originChamber"),
        "sponsor_bioguide_id": sponsor.get("bioguideId"),
        "sponsor_full_name": sponsor.get("fullName"),
        "cosponsor_count": str((bill.get("cosponsors") or {}).get("count", 0)),
        "policy_area": (bill.get("policyArea") or {}).get("name"),
        "latest_action_date": (bill.get("latestAction") or {}).get("actionDate"),
        "latest_action_text": (bill.get("latestAction") or {}).get("text"),
        "legislation_url": bill.get("legislationUrl"),
        "update_date": bill.get("updateDate"),
    }


def parse_amendment(content: bytes, source_file: str) -> dict:
    """A Senate amendment's sponsor. An amendment has one sponsor; the API returns a list
    (empty, or a sponsor with no bioguide ID, leaves it null)."""
    amendment = json.loads(content)["amendment"]
    if str(amendment.get("type", "")).upper() != "SAMDT":
        raise ValueError(f"congress.gov {source_file}: amendment type {str(amendment.get('type'))[:20]!r} is not SAMDT")
    sponsor = (amendment.get("sponsors") or [{}])[0]
    return {
        "source_file": source_file,
        "congress": congress_number(amendment["congress"]),
        "amendment_number": bill_number(amendment["number"]),
        "sponsor_bioguide_id": sponsor.get("bioguideId"),
        "sponsor_full_name": sponsor.get("fullName"),
    }


def parse_amendments_dir(raw_root: Path) -> list[dict]:
    """Every voted Senate amendment's sponsor from everything under data/raw/congress_gov/."""
    return [parse_amendment(path.read_bytes(), str(path.relative_to(raw_root)))
            for path in sorted(raw_root.glob("*/amendments/*.json"))]


def member_list_rows(doc: dict, source_file: str, list_key: str) -> list[dict]:
    """One row per bill in a member's list. The fetch drops repeats, but a file cached
    before it did can still hold one, so repeats (same Congress, type and number) are
    dropped here too, keeping the first."""
    seen = set()
    items = []
    for item in doc[list_key]:
        bill = (congress_number(item["congress"]), bill_type(item["type"]), bill_number(item["number"]))
        if bill not in seen:
            seen.add(bill)
            items.append(item)
    return [
        {
            "source_file": source_file,
            "bioguide_id": doc["bioguideId"],
            "congress": congress_number(item["congress"]),
            "bill_type": bill_type(item["type"]),
            "bill_number": bill_number(item["number"]),
            "title": item.get("latestTitle") or item.get("title"),
            "introduced_date": item.get("introducedDate"),
            "latest_action_date": (item.get("latestAction") or {}).get("actionDate"),
            "latest_action_text": (item.get("latestAction") or {}).get("text"),
            "policy_area": (item.get("policyArea") or {}).get("name"),
        }
        for item in items
    ]


def parse_sponsored_dir(raw_root: Path) -> tuple[list[dict], list[dict]]:
    """(sponsored, lists): every sponsored bill, and one row per member whose list has been
    fetched (see parse_member_lists_dir)."""
    return parse_member_lists_dir(raw_root, "sponsored")


def parse_cosponsored_dir(raw_root: Path) -> tuple[list[dict], list[dict]]:
    """(cosponsored, lists): every cosponsored bill, and one row per member whose list has
    been fetched (see parse_member_lists_dir)."""
    return parse_member_lists_dir(raw_root, "cosponsored")


def parse_member_lists_dir(raw_root: Path, kind: str) -> tuple[list[dict], list[dict]]:
    """(bills, lists) for one kind of member list. Lists fill in over several runs, and a
    fetch that fails leaves no file, so a member with no rows may just not have been fetched
    yet; `lists` tells that apart from a list with nothing on it."""
    bills, lists = [], []
    for path in sorted(raw_root.glob(f"*/{kind}/*.json")):
        source_file = str(path.relative_to(raw_root))
        doc = json.loads(path.read_bytes())
        rows = member_list_rows(doc, source_file, f"{kind}Legislation")
        bills += rows
        lists.append({"source_file": source_file, "bioguide_id": doc["bioguideId"],
                      "congress": str(doc["congress"]), "bill_count": str(len(rows))})
    return bills, lists


def parse_dir(raw_root: Path) -> tuple[list[dict], list[dict]]:
    """(bills, summaries) from everything under data/raw/congress_gov/."""
    bills = [parse_bill(p.read_bytes(), str(p.relative_to(raw_root)))
             for p in sorted(raw_root.glob("*/bills/*.json"))]
    summaries = []
    for path in sorted(raw_root.glob("*/summaries/*.json")):
        summaries += parse_summaries(path.read_bytes(), str(path.relative_to(raw_root)))
    return bills, summaries
