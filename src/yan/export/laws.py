"""laws_and_vetoes.json, bill_funnel.json and policy_area_introduced.json. Called by
yan.export.json_export.run."""

import datetime as dt
import itertools

from yan.export.common import BILL_TYPE_ORDER, one_line
from yan.measures import bill_label


# On one day: laws, then vetoes (a veto and its override never share a day).
OUTCOME_ORDER = ("became_law", "vetoed", "pocket_vetoed")


def laws_document(outcomes: list[dict], latest_votes: dict) -> list[dict]:
    """Laws, vetoes and pocket vetoes (laws_and_vetoes mart), newest first; on one day by
    outcome, then bills before joint resolutions, numbers in numeric order. Each carries the
    measure's citation and its latest roll call on this site (`latest_votes`, as for
    merge_senate_actions), which the site and the bot link to."""
    docs = []
    for o in outcomes:
        day = o["outcome_date"]
        docs.append({
            **o,
            "title": one_line(o["title"]),
            "outcome_date": day.isoformat() if isinstance(day, dt.date) else day,
            "measure_label": bill_label(o["bill_type"], o["bill_number"]),
            "vote_id": latest_votes.get((o["congress"], o["bill_type"], o["bill_number"])),
        })

    def within_day(d):
        rank = BILL_TYPE_ORDER.index(d["bill_type"]) if d["bill_type"] in BILL_TYPE_ORDER else len(BILL_TYPE_ORDER)
        return (OUTCOME_ORDER.index(d["outcome"]), rank,
                int(d["bill_number"]) if d["bill_number"].isdigit() else 0, d["outcome_id"])
    return sorted(sorted(docs, key=within_day), key=lambda d: d["outcome_date"], reverse=True)


def awaiting_document(rows: list[dict], latest_votes: dict) -> list[dict]:
    """Measures presented to the President with no outcome yet (awaiting_president mart),
    soonest deadline first, then as laws_document orders measures. Each carries the
    measure's citation and its latest roll call on this site, as laws_document does."""
    def iso(day):
        return day.isoformat() if isinstance(day, dt.date) else day

    docs = [{
        **r,
        "title": one_line(r["title"]),
        "presented_date": iso(r["presented_date"]),
        "deadline_date": iso(r["deadline_date"]),
        "measure_label": bill_label(r["bill_type"], r["bill_number"]),
        "vote_id": latest_votes.get((r["congress"], r["bill_type"], r["bill_number"])),
    } for r in rows]

    def order(d):
        rank = BILL_TYPE_ORDER.index(d["bill_type"]) if d["bill_type"] in BILL_TYPE_ORDER else len(BILL_TYPE_ORDER)
        return (d["deadline_date"], rank, int(d["bill_number"]) if d["bill_number"].isdigit() else 0, d["bill_id"])
    return sorted(docs, key=order)


def bill_funnel_document(rows: list[dict]) -> dict:
    """The bill funnel (bill_funnel mart): how many measures each Congress reached each step,
    in all and by the same point in its term as the newest Congress. What every row shares
    (the newest Congress, its as-of date and how far into its term that is) is said once at
    the top; each row keeps its own term start and same-point date. All null, with no
    stages, before the first BILLSTATUS download."""
    newest = next((r for r in rows if r["is_newest_congress"]), None)
    shared = ("is_newest_congress", "days_into_term", "as_of_date")
    return {
        "newest_congress": newest and newest["congress"],
        "as_of_date": newest and newest["as_of_date"],
        "days_into_term": newest and newest["days_into_term"],
        "stages": [{k: v for k, v in r.items() if k not in shared} for r in rows],
    }


def policy_area_introduced_document(rows: list[dict]) -> dict:
    """Measures introduced and with a roll call, by policy area (policy_area_introduced
    mart, rows ordered newest Congress first, then most introduced, "Not yet assigned"
    last): one entry per
    Congress, with its totals and as-of date said once. No Congresses before the first
    BILLSTATUS download with policy areas."""
    congresses = []
    for congress, group in itertools.groupby(rows, key=lambda r: r["congress"]):
        group = list(group)
        areas = [{k: r[k] for k in ("area", "area_kind", "introduced", "with_roll_call", "with_roll_call_pct")}
                 for r in group]
        introduced = sum(a["introduced"] for a in areas)
        with_roll_call = sum(a["with_roll_call"] for a in areas)
        congresses.append({
            "congress": congress,
            "as_of_date": group[0]["as_of_date"],
            "introduced": introduced,
            "with_roll_call": with_roll_call,
            # Half up, as the mart's round() does for each area (Python's round() goes to even).
            "with_roll_call_pct": int(1000 * with_roll_call / introduced + 0.5) / 10,
            "areas": areas,
        })
    return {"congresses": congresses}
