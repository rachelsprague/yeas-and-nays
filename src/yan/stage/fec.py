"""Parse members' FEC campaign finance files (saved by `yan.ingest.fec`).

Each data/raw/fec/{candidate ID}.json holds the candidate's totals for every
election they ran in (election_full: two years for the House, six for the
Senate) and, for the newest election, itemized individual contributions by
the contributor's state. Two tables come out:

- fec_totals: one row per candidate per election, with the FEC's own figures
  for receipts, disbursements, cash on hand, and receipts by source category.
  The newest election's row also carries when its latest report was filed, a
  link to it, and whether that filing is an amendment (filed_date, filing_url,
  filing_amended), from the saved latest_filing.
- fec_contributions_by_state: one row per candidate, election and state.

A figure that isn't a number is logged and staged as null; a row with no
election year is skipped. Dates are kept as YYYY-MM-DD.
"""

import datetime as dt
import json
import logging
import math
import re
from pathlib import Path

log = logging.getLogger(__name__)

# Staged column -> the OpenFEC totals field it comes from.
AMOUNTS = {
    "receipts": "receipts",
    "disbursements": "disbursements",
    "cash_on_hand": "last_cash_on_hand_end_period",
    "individual_contributions": "individual_contributions",
    "individual_itemized_contributions": "individual_itemized_contributions",
    "individual_unitemized_contributions": "individual_unitemized_contributions",
    "other_political_committee_contributions": "other_political_committee_contributions",
    "political_party_committee_contributions": "political_party_committee_contributions",
    "candidate_contribution": "candidate_contribution",
    "loans_made_by_candidate": "loans_made_by_candidate",
    "other_receipts": "other_receipts",
}
DATES = {
    "coverage_start_date": "coverage_start_date",
    "coverage_end_date": "coverage_end_date",
    "transaction_coverage_date": "transaction_coverage_date",
}


def parse_dir(raw_dir: Path) -> tuple[list[dict], list[dict]]:
    totals, by_state = [], []
    for path in sorted(raw_dir.glob("*.json")) if raw_dir.exists() else []:
        try:
            doc = json.loads(path.read_bytes())
        except ValueError:
            log.warning("fec: %s isn't JSON; skipping", path.name)
            continue
        t, s = parse(doc, path.name)
        totals += t
        by_state += s
    return totals, by_state


def parse(doc, source_file: str) -> tuple[list[dict], list[dict]]:
    if not isinstance(doc, dict) or not isinstance(doc.get("candidate_id"), str):
        log.warning("fec: %s has no candidate_id; skipping", source_file)
        return [], []
    candidate_id = doc["candidate_id"]
    filing = doc.get("latest_filing") if isinstance(doc.get("latest_filing"), dict) else {}
    totals = []
    for row in doc.get("totals") if isinstance(doc.get("totals"), list) else []:
        year = row.get("candidate_election_year") if isinstance(row, dict) else None
        if type(year) is not int:
            log.warning("fec: %s has a totals row with no election year; skipping", source_file)
            continue
        filed_date, filing_url, filing_amended = _filing(filing, year, source_file)
        totals.append({
            "source_file": source_file,
            "candidate_id": candidate_id,
            "election_year": year,
            "last_report_type": _text(row.get("last_report_type_full")),
            **{col: _amount(row.get(field), field, source_file) for col, field in AMOUNTS.items()},
            **{col: _date(row.get(field), field, source_file) for col, field in DATES.items()},
            "filed_date": filed_date,
            "filing_url": filing_url,
            "filing_amended": filing_amended,
        })

    by_state = []
    block = doc.get("by_state")
    if isinstance(block, dict) and type(block.get("cycle")) is int and isinstance(block.get("results"), list):
        for row in block["results"]:
            if not isinstance(row, dict) or not isinstance(row.get("state"), str):
                continue
            count = row.get("count")
            by_state.append({
                "source_file": source_file,
                "candidate_id": candidate_id,
                "election_year": block["cycle"],
                "state": row["state"],
                "total": _amount(row.get("total"), "total", source_file),
                "contribution_count": count if type(count) is int else None,
            })
    return totals, by_state


# A filing link goes into an href, so only the FEC's own https pages are kept.
FEC_URL = re.compile(r"https://(?:[a-z0-9-]+\.)*fec\.gov/[^\s\"'<>]*")


def _filing(filing: dict, year: int, source_file: str) -> tuple[str | None, str | None, bool | None]:
    """The date the FEC received the report the election's totals run through, a link
    to it (its PDF, else its HTML page, else its .fec file), and whether that filing is
    an amendment (the FEC's amendment_indicator "A"; ingest takes the latest amendment
    when there is one, so the date is then the amendment's), when the saved
    latest_filing is for this election; (None, None, None) otherwise. The flag is None
    too when there's no date, since it only qualifies the date."""
    if filing.get("election_year") != year:
        return None, None, None
    filed = _date(filing.get("receipt_date"), "receipt_date", source_file)
    url = next((u for u in (filing.get(k) for k in ("pdf_url", "html_url", "fec_url"))
                if isinstance(u, str) and FEC_URL.fullmatch(u)), None)
    amended = filing.get("amendment_indicator") == "A" if filed else None
    return filed, url, amended


def _amount(value, field: str, source_file: str) -> float | None:
    if value is None:
        return None
    if type(value) not in (int, float) or not math.isfinite(value):
        log.warning("fec: %s has a non-numeric %s %r; staging null", source_file, field, value)
        return None
    return round(float(value), 2)


def _date(value, field: str, source_file: str) -> str | None:
    if value is None:
        return None
    try:
        return dt.date.fromisoformat(str(value)[:10]).isoformat()
    except ValueError:
        log.warning("fec: %s has a malformed %s %r; staging null", source_file, field, value)
        return None


def _text(value) -> str | None:
    return value.strip() or None if isinstance(value, str) else None
