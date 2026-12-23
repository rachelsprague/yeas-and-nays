"""Vote files (votes.json, votes/{vote_id}.json) and meta.json. Called by
yan.export.json_export.run."""

from collections import defaultdict

from yan.bot.rules import SPEAKER_QUESTION, decide, measure_label
from yan.config import CONGRESS
from yan.export import summary_html
from yan.measures import bill_label


def with_measure_label(vote: dict) -> dict:
    """Add the measure number in citation form ("H RES 1655" -> "H.Res. 1655") for display.
    A Senate vote on an amendment records no measure number, only the measure the
    amendment is to, which staging gives as its bill: that bill's citation is the label."""
    label = measure_label(vote)
    if not label and vote.get("bill_type") and vote.get("bill_number"):
        label = bill_label(vote["bill_type"], vote["bill_number"])
    return {**vote, "measure_label": label}


def with_bot_posts(vote: dict) -> dict:
    """Add whether the bot posts the vote (yan.bot.rules), so the site can list the same votes."""
    return {**vote, "bot_posts": decide(vote).post}


def summary_document(summary: dict | None) -> dict | None:
    """The CRS summary for a vote's measure, its HTML reduced to formatting tags."""
    if not summary or not (html := summary_html.clean(summary["summary_html"])):
        return None
    return {
        "html": html,
        "version": summary["action_desc"],
        "version_date": summary["action_date"],
        "version_code": summary["version_code"],
    }


SEAT_FIELDS = ("chamber", "state", "district", "party", "caucus_party")


def members_as_of_vote(positions: list[dict], members: dict[str, dict]) -> dict[str, dict]:
    """Party, caucus and seat on the vote date, for the members whose latest (in members.json) differ."""
    as_of = {}
    for p in positions:
        seat = {field: p[field] for field in SEAT_FIELDS}
        latest = members[p["bioguide_id"]]
        if seat != {field: latest[field] for field in SEAT_FIELDS}:
            as_of[p["bioguide_id"]] = seat
    return as_of


def vote_document(vote: dict, positions: list[dict], members: dict[str, dict], summary: dict | None = None,
                  path: dict | None = None) -> dict:
    party_totals = defaultdict(lambda: defaultdict(int))
    caucus_majority = {}
    against = []
    for p in positions:
        party_totals[p["party"]][p["position"]] += 1
        caucus_majority[p["caucus_party"]] = p["caucus_majority_position"]
        if p["voted_against_party_majority"]:
            against.append({
                "bioguide_id": p["bioguide_id"],
                "member_label": p["member_label"],
                "position": p["position_raw"],
            })
    doc = {
        "vote": vote,
        "party_totals": {party: dict(counts) for party, counts in party_totals.items()},
        "caucus_majority_position": caucus_majority,
        "against_party_majority": against,
        "members_as_of_vote": members_as_of_vote(positions, members),
        "positions": {p["bioguide_id"]: p["position_raw"] for p in positions},
        "summary": summary_document(summary),
        "path": path,
    }
    # Only on a Speaker election, so the rest of the files stay as they were.
    if vote.get("question") == SPEAKER_QUESTION:
        doc["speaker_election"] = speaker_election(vote, positions)
    return doc


def speaker_election(vote: dict, positions: list[dict]) -> dict:
    """Votes for each candidate by party on the vote date, and the label ("Johnson (R-LA-4)")
    of the member the result names, or None when it matches no voter."""
    by_party = defaultdict(lambda: defaultdict(int))
    for p in positions:
        if p["position"] == "other":
            by_party[p["party"]][p["position_raw"]] += 1
    labels = {p["bioguide_id"]: p["member_label"] for p in positions}
    return {
        "result_label": labels.get(vote.get("result_bioguide_id")),
        "votes_by_party": {party: dict(votes) for party, votes in by_party.items()},
    }


def meta_document(votes: list[dict], members: list[dict]) -> dict:
    # Chamber -> Congress -> session -> latest roll number (roll numbers restart each session).
    latest = defaultdict(lambda: defaultdict(dict))
    for v in votes:
        by_session = latest[v["chamber"]][str(v["congress"])]
        key = str(v["session"])
        by_session[key] = max(by_session.get(key, 0), v["roll_number"])
    return {
        "congress": CONGRESS,
        "vote_count": len(votes),
        "member_count": len(members),
        "latest_vote_date": max((v["vote_date"] for v in votes), default=None),
        "latest_roll_number": latest,
    }
