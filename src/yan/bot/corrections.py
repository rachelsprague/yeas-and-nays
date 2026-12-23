"""Replies for corrections to a vote's official record (data/out/corrections.json, written
by yan.export.corrections), following the STYLE.md template for them:

    Correction to the official record of this vote, seen {date}
    Result: {new result} (previously {old result})      only when the result changed
    {new tally} (previously {old tally})
    {party line, as the vote now stands}
    {link to the vote page}

The bot replies under its own post of the vote, so only a vote it posted gets one, and
only when the result or a count changed: a member's position changing on its own leaves
the post's numbers right. Each correction is replied to once, by its ID.
"""

import datetime as dt

from yan.bot.format import MAX_GRAPHEMES, display_url, grapheme_length, party_line, tally_line, vote_page_url
from yan.bot.laws import one_line
from yan.bot.rules import decide
from yan.cards import AP_MONTHS

# A correction first seen longer ago than this isn't replied to: the reply would come
# long after the post (as when the bot is switched back on after a pause).
MAX_CORRECTION_AGE = dt.timedelta(days=3)


def correction_ids(corrections: list[dict]) -> list[str]:
    """Each logged correction's ID, in log order: `vote_id:seen_on` for a vote's first
    correction seen that day, then `vote_id:seen_on:2`, `:3`, ... for later ones the same day
    (export logs at most one change to a vote per run, but the pipeline runs hourly, so a vote
    can be revised twice in a day). The numbers stay put because the log only appends: its
    committed entries never change or move (scripts/check_data_artifact.py)."""
    seen: dict[str, int] = {}
    ids = []
    for correction in corrections:
        base = f"{correction['vote_id']}:{correction['seen_on']}"
        seen[base] = seen.get(base, 0) + 1
        ids.append(base if seen[base] == 1 else f"{base}:{seen[base]}")
    return ids


def seen_label(iso: str) -> str:
    """"Dec. 23": the year is left out, as the reply comes days after at most."""
    day = dt.date.fromisoformat(iso)
    return f"{AP_MONTHS[day.month - 1]} {day.day}"


def skip_reason(correction: dict, vote_doc: dict | None, today: dt.date) -> str | None:
    """Why the correction is marked handled without a reply, or None to look for the vote's post."""
    if not correction["fields"]:
        return "positions only; the post's result and counts still stand"
    if any(value is None for values in correction["fields"].values() for value in values):
        return "a value is missing from the old or new record"
    if "result" in correction["fields"] and not all(one_line(v) for v in correction["fields"]["result"]):
        return "result isn't one line of text"
    if vote_doc is None:
        return "no vote file"
    if decide(vote_doc["vote"]).kind == "speaker_election":
        return "Speaker ballot; its post is tallied by candidate"
    if today - dt.date.fromisoformat(correction["seen_on"]) > MAX_CORRECTION_AGE:
        return f"first seen more than {MAX_CORRECTION_AGE.days} days ago"
    return None


def format_reply(correction: dict, vote_doc: dict) -> str | None:
    """The reply, or None if it doesn't fit in a post (it always should: no line is cut)."""
    vote, positions = vote_doc["vote"], vote_doc["positions"]
    # The vote file holds only the current tie-break, so the old tally leaves it out.
    old = {**vote, "tie_breaker_vote": None, **{f: values[0] for f, values in correction["fields"].items()}}
    new = {**vote, **{f: values[1] for f, values in correction["fields"].items()}}
    lines = [f"Correction to the official record of this vote, seen {seen_label(correction['seen_on'])}"]
    if "result" in correction["fields"]:
        lines.append(f"Result: {new['result']} (previously {old['result']})")
    lines.append(f"{tally_line(new, positions)} (previously {tally_line(old, positions)})")
    lines.append(party_line(vote_doc["party_totals"]))
    lines.append(display_url(vote_page_url(vote)))
    text = "\n".join(lines)
    return text if grapheme_length(text) <= MAX_GRAPHEMES else None


def post_links(vote: dict) -> set[str]:
    """The link lines a post of this vote ends with: our vote page, or the official record
    for posts made before they linked our pages."""
    return {display_url(vote_page_url(vote)), display_url(vote["source_url"])}
