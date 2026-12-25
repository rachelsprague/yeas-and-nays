"""Bill lobbying files (lobbying/{bill_id}.json): for a bill or resolution with a
recorded vote that any current lobbying report (LD-2) names, how many organizations
and reports named it, the median among the Congress's named measures (itself included), and
every report by quarter, newest quarter first. Called by yan.export.json_export.run.

Reports are listed in full, alphabetically by client, then registrant: never a
selection or an order by size (STYLE.md). No dollar amounts: a report's income or
expenses cover every issue in it, not one bill. Nothing says which side a client
took; the reports don't.
"""

from collections import defaultdict


def lobbying_documents(measures: list[dict], filings: list[dict]) -> dict[str, dict]:
    """bill_id -> its file's document, for each row of the bill_lobbying mart. filings are
    bill_lobbying_filings rows, in any order; one for a measure not in `measures` is
    left out."""
    by_quarter: dict[str, dict] = defaultdict(lambda: defaultdict(list))
    for f in filings:
        by_quarter[f["bill_id"]][(f["filing_year"], f["quarter"])].append(f)
    docs = {}
    for m in sorted(measures, key=lambda r: r["bill_id"]):
        quarters = []
        for (year, quarter), rows in sorted(by_quarter[m["bill_id"]].items(), reverse=True):
            # The filing ID last, so the order never depends on the rows' order.
            rows.sort(key=lambda r: (_fold(r["client_name"]), _fold(r["registrant_name"]), r["filing_url"] or "",
                                     r["filing_uuid"]))
            quarters.append({
                "year": year,
                "quarter": quarter,
                "organization_count": len({_organization(r) for r in rows}),
                "filing_count": len(rows),
                "filings": [{
                    "client_name": r["client_name"],
                    "registrant_name": r["registrant_name"],
                    "filing_type": r["filing_type"],
                    "posted_date": r["posted_date"],
                    "filing_url": r["filing_url"],
                } for r in rows],
            })
        docs[m["bill_id"]] = {
            "bill_id": m["bill_id"],
            "congress": m["congress"],
            "organization_count": m["organization_count"],
            "filing_count": m["filing_count"],
            "first_quarter": {"year": m["first_year"], "quarter": m["first_quarter"]},
            "last_quarter": {"year": m["last_year"], "quarter": m["last_quarter"]},
            "congress_measure_count": m["congress_measure_count"],
            "congress_median_organizations": _number(m["congress_median_organizations"]),
            "quarters": quarters,
        }
    return docs


def _organization(row: dict) -> str:
    """The client, as bill_lobbying counts it: by ID, else by name, else the filing alone."""
    if row.get("client_id") is not None:
        return f"id:{row['client_id']}"
    return f"name:{row['client_name']}" if row.get("client_name") else f"filing:{row['filing_uuid']}"


def _fold(name: str | None) -> str:
    return (name or "").casefold()


def _number(value):
    """A median as a whole number when it is one (2.0 -> 2), else as is (2.5)."""
    return int(value) if isinstance(value, float) and value.is_integer() else value
