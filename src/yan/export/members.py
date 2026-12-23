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
