"""Member files (members/{bioguide}.json): bills by Congress, votes by policy area and
senator agreement. Called by yan.export.json_export.run."""

from collections import defaultdict


def member_lists(bioguide_id: str, fetched: dict[str, list[int]], bills: dict) -> list[dict] | None:
    """A member's sponsored or cosponsored bills as one group per fetched Congress, newest
    first ({"congress": 120, "bills": [...]}), or None when no list has been fetched."""
    if bioguide_id not in fetched:
        return None
    return [{"congress": c, "bills": bills.get((bioguide_id, c), [])} for c in fetched[bioguide_id]]


def member_vote_areas(rows: list[dict]) -> dict[str, list[dict]]:
    """member_policy_area_stats rows (ordered by member, Congress newest first, then most roll
    calls) as each member's groups: [{"congress": 119, "areas": [...]}, ...]."""
    out: dict[str, list[dict]] = defaultdict(list)
    for row in rows:
        row = dict(row)
        bioguide_id, congress = row.pop("bioguide_id"), int(row.pop("congress"))
        groups = out[bioguide_id]
        if not groups or groups[-1]["congress"] != congress:
            groups.append({"congress": congress, "areas": []})
        groups[-1]["areas"].append(row)
    return dict(out)


# Receipts by FEC source category, in the order the member page draws them. Each key
# is a member_campaign_finance column; the FEC's own labels are in the template.
RECEIPT_SOURCES = (
    "individual_unitemized_contributions",
    "individual_itemized_contributions",
    "other_political_committee_contributions",
    "political_party_committee_contributions",
    "candidate_contribution",
    "loans_made_by_candidate",
)


def member_campaign_finance(rows: list[dict]) -> dict[str, dict]:
    """member_campaign_finance rows as each member's campaign finance block: the newest
    election in full (`latest`) and every election's totals, newest first (`elections`).

    latest.sources lists receipts by FEC category, plus `other` for the rest of receipts
    (transfers from other authorized committees, other loans, offsets and refunds), so
    the parts add up to receipts. When the reported categories add up to more than
    receipts (amended reports can briefly disagree), or none is reported, other is
    null and the page draws no bar. latest.median is null when too few members share
    the election. A member with no election marked is_latest (none with receipts
    reported yet) gets no block."""
    by_member: dict[str, list[dict]] = defaultdict(list)
    for row in rows:
        by_member[row["bioguide_id"]].append(row)
    out = {}
    for bioguide_id, elections in by_member.items():
        elections.sort(key=lambda r: r["election_year"], reverse=True)
        newest = next((r for r in elections if r["is_latest"]), None)
        if newest is None:  # no election with receipts reported yet
            continue
        sources = {k: newest[k] for k in RECEIPT_SOURCES}
        receipts = newest["receipts"]
        other = None
        # With no category reported, the remainder would be all of receipts: leave it unknown.
        if receipts is not None and any(v is not None for v in sources.values()):
            rest = round(receipts - sum(v or 0 for v in sources.values()), 2)
            other = rest if rest >= 0 else None
        median = None
        if newest["chamber_median_receipts"] is not None:
            median = {"receipts": newest["chamber_median_receipts"], "members": newest["chamber_median_count"],
                      "counted": newest["is_full_period"]}
        out[bioguide_id] = {
            "candidate_id": newest["candidate_id"],
            "latest": {
                "election_year": newest["election_year"],
                "period_start": newest["period_start"],
                "coverage_start_date": newest["coverage_start_date"],
                "coverage_end_date": newest["coverage_end_date"],
                "last_report_type": newest["last_report_type"],
                "filed_date": newest["filed_date"],
                "filing_url": newest["filing_url"],
                "filing_amended": newest["filing_amended"],
                "receipts": receipts,
                "disbursements": newest["disbursements"],
                "cash_on_hand": newest["cash_on_hand"],
                "sources": {**sources, "other": other},
                "individual_by_state": None if newest["in_state_itemized"] is None else {
                    "in_state": newest["in_state_itemized"],
                    "out_of_state": newest["out_of_state_itemized"],
                    "through": newest["transaction_coverage_date"],
                },
                "median": median,
            },
            "elections": [
                {k: r[k] for k in ("election_year", "coverage_start_date", "coverage_end_date", "receipts",
                                   "disbursements")}
                for r in elections
            ],
        }
    return out


def member_agreement(rows: list[dict]) -> dict[str, list[dict]]:
    """senator_pair_agreement rows (one per pair, bioguide_id_a before bioguide_id_b) as each
    senator's groups, one per Congress, newest first: [{"congress": 119, "colleagues": [...]}].
    Each colleague is the other senator of a pair, most roll calls both voted on first."""
    by_member: dict[str, dict[int, list[dict]]] = defaultdict(lambda: defaultdict(list))
    for row in rows:
        counts = {k: row[k] for k in ("shared_roll_calls", "both_voted", "same_votes", "different_votes",
                                      "same_votes_pct")}
        congress = int(row["congress"])
        for member, colleague in ((row["bioguide_id_a"], row["bioguide_id_b"]),
                                  (row["bioguide_id_b"], row["bioguide_id_a"])):
            by_member[member][congress].append({"bioguide_id": colleague, **counts})
    return {
        member: [
            {"congress": congress,
             "colleagues": sorted(colleagues, key=lambda c: (-c["both_voted"], c["bioguide_id"]))}
            for congress, colleagues in sorted(groups.items(), reverse=True)
        ]
        for member, groups in by_member.items()
    }
