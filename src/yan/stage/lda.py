"""Parse quarterly lobbying reports (saved by `yan.ingest.lda`) and find the bills they name.

Each data/raw/lda/filings/{YYYY-MM}.json holds the reports posted that month,
keyed by filing ID. Two tables come out:

- lda_filings: one row per report (filing ID, type, year, quarter, posting
  time, client and registrant). The report's link is built from its ID in dbt,
  so a link in the file is never passed on.
- lda_filing_measures: one row per report and bill or resolution it names in
  any lobbying activity's description, found by yan.measures.find_measures.
  The Congress is the one the report's year falls in, unless the text names
  another right after the number ("H.R. 5376 (117th Congress)").

A report seen in more than one file (it can't be, but a hand-copied file could)
is staged once. A report whose year isn't in a tracked Congress names no bills.
The descriptions themselves aren't staged: they're the filer's own words, and
bill pages show only which reports named the measure.
"""

import json
import logging
from pathlib import Path

from yan.config import CONGRESSES
from yan.measures import find_measures

log = logging.getLogger(__name__)

YEAR_CONGRESS = {year: congress for congress, sessions in CONGRESSES.items() for year in sessions.values()}


def parse_dir(raw_dir: Path) -> tuple[list[dict], list[dict]]:
    filings, measures, seen = [], [], set()
    for path in sorted((raw_dir / "filings").glob("*.json")) if (raw_dir / "filings").exists() else []:
        try:
            doc = json.loads(path.read_bytes())["filings"]
        except (ValueError, KeyError, TypeError):
            log.warning("lda: %s isn't a filings file; skipping", path.name)
            continue
        if not isinstance(doc, dict):
            log.warning("lda: %s isn't a filings file; skipping", path.name)
            continue
        for uuid in sorted(doc):
            if uuid in seen:
                continue
            f, m = parse(doc[uuid], path.name)
            if f:
                seen.add(uuid)
                filings.append(f)
                measures += m
    return filings, measures


def parse(filing, source_file: str) -> tuple[dict | None, list[dict]]:
    if not isinstance(filing, dict) or not isinstance(filing.get("filing_uuid"), str) \
            or not isinstance(filing.get("dt_posted"), str):
        log.warning("lda: %s has a filing with no ID or posting time; skipping", source_file)
        return None, []
    uuid = filing["filing_uuid"]
    year = filing.get("filing_year") if type(filing.get("filing_year")) is int else None
    registrant, client = _party(filing.get("registrant")), _party(filing.get("client"))
    row = {
        "source_file": source_file,
        "filing_uuid": uuid,
        "filing_type": _text(filing.get("filing_type")),
        "filing_year": year,
        "filing_period": _text(filing.get("filing_period")),
        "dt_posted": filing["dt_posted"],
        "registrant_id": registrant[0],
        "registrant_name": registrant[1],
        "client_id": client[0],
        "client_name": client[1],
    }
    congress = YEAR_CONGRESS.get(year)
    named = []
    activities = filing.get("lobbying_activities")
    for activity in activities if isinstance(activities, list) else []:
        description = activity.get("description") if isinstance(activity, dict) else None
        for bill_type, number, stated in find_measures(description if isinstance(description, str) else None):
            key = (stated or congress, bill_type, number)
            if key[0] is not None and key not in named:
                named.append(key)
    measures = [{"filing_uuid": uuid, "congress": c, "bill_type": t, "bill_number": n} for c, t, n in named]
    return row, measures


def _party(value) -> tuple[int | None, str | None]:
    if not isinstance(value, dict):
        return None, None
    pid = value.get("id")
    return (pid if type(pid) is int else None), _text(value.get("name"))


def _text(value) -> str | None:
    return value.strip() or None if isinstance(value, str) else None
