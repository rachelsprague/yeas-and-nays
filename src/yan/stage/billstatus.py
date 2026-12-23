"""Parse the BILLSTATUS extracts (data/raw/billstatus/{congress}/{type}.json.gz, written by
yan.ingest.billstatus) into one row per measure (with its policy area, for a Congress on
the site), one row per Library of Congress
action, and one row per cosponsor of a measure of a Congress on the site."""

import gzip
import json
import zlib
from pathlib import Path

from yan.stage import congress_gov


def _require(item, keys: tuple[str, ...], source: str, what: str) -> None:
    """Raise a ValueError naming the file when `item` isn't a dict holding every key in `keys`."""
    if not isinstance(item, dict):
        raise ValueError(f"{source}: {what} is not an object")
    missing = [key for key in keys if key not in item]
    if missing:
        raise ValueError(f"{source}: {what} is missing {', '.join(missing)}")


def _require_list(value, source: str, what: str, length: int | None = None) -> None:
    """Raise a ValueError naming the file when `value` isn't a list, or an entry isn't a list of `length`."""
    if not isinstance(value, list):
        raise ValueError(f"{source}: {what} is not a list")
    if length is not None:
        for entry in value:
            if not isinstance(entry, list) or len(entry) != length:
                raise ValueError(f"{source}: {what} has an entry that is not a list of {length} values")


def parse_dir(raw_dir: Path) -> tuple[list[dict], list[dict], list[dict]]:
    bills, actions, cosponsors = [], [], []
    for path in sorted(raw_dir.glob("*/*.json.gz")):
        source = f"{path.parent.name}/{path.name}"
        try:
            doc = json.loads(gzip.decompress(path.read_bytes()))
        # BadGzipFile is an OSError, JSONDecodeError a ValueError; a damaged deflate stream raises zlib.error.
        except (OSError, EOFError, ValueError, zlib.error) as error:
            raise ValueError(f"{source}: can't read the file ({type(error).__name__}: {error})") from error
        # Ingest matches these against the file it fetched before saving; check their
        # format again so staging doesn't depend on ingest having been the only writer.
        _require(doc, ("congress", "bill_type", "bills"), source, "the file")
        try:
            congress = congress_gov.congress_number(doc["congress"])
            bill_type = congress_gov.bill_type(doc["bill_type"])
        except ValueError as error:
            raise ValueError(f"{source}: {error}") from error
        # The path says which file this is; a file whose content disagrees was misplaced or edited.
        if (congress, bill_type) != (path.parent.name, path.name.removesuffix(".json.gz")):
            raise ValueError(f"{source}: holds congress {congress} {bill_type}, not what its path says")
        _require_list(doc["bills"], source, "bills")
        for bill in doc["bills"]:
            _require(bill, ("number", "introduced_date", "actions"), source, "a bill")
            _require_list(bill["actions"], source, "a bill's actions", 4)
            _require_list(bill.get("cosponsors", []), source, "a bill's cosponsors", 2)
            try:
                number = congress_gov.bill_number(bill["number"])
            except ValueError as error:
                raise ValueError(f"{source}: {error}") from error
            key = {"source_file": source, "congress": congress, "bill_type": bill_type, "bill_number": number}
            # policy_area is absent for Congresses not on the site, and in a file saved before
            # areas were kept; has_policy_areas tells those apart from a measure with none yet.
            bills.append({**key, "introduced_date": bill["introduced_date"], "policy_area": bill.get("policy_area"),
                          "has_policy_areas": "policy_area" in bill})
            for date, code, kind, text in bill["actions"]:
                actions.append({**key, "action_date": date, "action_code": code, "action_type": kind,
                                "action_text": text})
            # Absent for Congresses not on the site.
            for bioguide_id, date in bill.get("cosponsors", []):
                cosponsors.append({**key, "bioguide_id": bioguide_id, "cosponsored_date": date})
    return bills, actions, cosponsors
