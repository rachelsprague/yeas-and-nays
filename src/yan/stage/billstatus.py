"""Parse the BILLSTATUS extracts (data/raw/billstatus/{congress}/{type}.json.gz, written by
yan.ingest.billstatus) into one row per measure, one row per Library of Congress
action, and one row per cosponsor of a measure of a Congress on the site."""

import gzip
import json
from pathlib import Path


def parse_dir(raw_dir: Path) -> tuple[list[dict], list[dict], list[dict]]:
    bills, actions, cosponsors = [], [], []
    for path in sorted(raw_dir.glob("*/*.json.gz")):
        source = f"{path.parent.name}/{path.name}"
        doc = json.loads(gzip.decompress(path.read_bytes()))
        congress, bill_type = str(doc["congress"]), doc["bill_type"]
        for bill in doc["bills"]:
            key = {"source_file": source, "congress": congress, "bill_type": bill_type, "bill_number": bill["number"]}
            bills.append({**key, "introduced_date": bill["introduced_date"]})
            for date, code, kind, text in bill["actions"]:
                actions.append({**key, "action_date": date, "action_code": code, "action_type": kind,
                                "action_text": text})
            # Absent for Congresses not on the site.
            for bioguide_id, date in bill.get("cosponsors", []):
                cosponsors.append({**key, "bioguide_id": bioguide_id, "cosponsored_date": date})
    return bills, actions, cosponsors
