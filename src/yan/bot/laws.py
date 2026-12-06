"""Posts for measures that became law or were vetoed (data/out/laws_and_vetoes.json),
following the STYLE.md template for them:

    {Measure}, "{official title}" became Public Law {number} on {date}
    {Measure}, "{official title}" became Public Law {number} over the President's veto on {date}
    The President vetoed {Measure}, "{official title}" on {date}
    {Measure}, "{official title}" was pocket vetoed on {date}
    {link to the measure's latest roll call on the site}

"became law" stands in for "became Public Law {number}" until Congress.gov lists the
number. The date is the action's: a post can go out days later, as Congress.gov records
the action days after it happens.
"""

import datetime as dt
import json
import re
from pathlib import Path

from yan.bot.format import (ELLIPSIS, MAX_GRAPHEMES, MIN_TITLE, PostTooLong, closing_marks, cut_title,
                            display_url, grapheme_length, vote_page_url)
from yan.cards import ap_date
from yan.config import OUT_DIR

# An outcome first seen this long after its date isn't posted: Congress.gov records an
# action days after it happens, not weeks, so a late one is old news (or a backfill, as
# when the export lists a measure again after a lapse) and is marked handled instead.
MAX_OUTCOME_AGE = dt.timedelta(days=30)
NOT_ONE_LINE = re.compile("[\\x00-\\x1f\\x7f-\\x9f\\u2028\\u2029\\u202a-\\u202e\\u2066-\\u2069]")


def load_outcomes(out_dir: Path = OUT_DIR) -> list[dict] | None:
    """Every outcome, oldest first; None before the export first writes the file."""
    path = out_dir / "laws_and_vetoes.json"
    if not path.exists():
        return None
    outcomes = json.loads(path.read_text())["outcomes"]  # newest first
    return sorted(reversed(outcomes), key=lambda o: o["outcome_date"])


def headline(outcome: dict, title: str) -> str:
    label = outcome["measure_label"]
    cited = f'{label}, "{title}"' if title else label
    on = f"on {ap_date(outcome['outcome_date'])}"
    if outcome["outcome"] == "became_law":
        kind = "Private" if outcome["law_type"] == "private" else "Public"
        law = f"{kind} Law {outcome['law_number']}" if outcome["law_number"] else "law"
        veto = " over the President's veto" if outcome["over_veto"] else ""
        return f"{cited} became {law}{veto} {on}"
    if outcome["outcome"] == "vetoed":
        return f"The President vetoed {cited} {on}"
    if outcome["outcome"] == "pocket_vetoed":
        return f"{cited} was pocket vetoed {on}"
    raise ValueError(f"no headline for outcome {outcome['outcome']!r}")


def page_url(outcome: dict, votes_by_id: dict[str, dict]) -> str | None:
    """The page of the measure's latest roll call on the site, or None without one."""
    vote = votes_by_id.get(outcome["vote_id"])
    return vote_page_url(vote) if vote else None


def format_outcome_post(outcome: dict, url: str, max_length: int = MAX_GRAPHEMES) -> str:
    """The post, with only the title shortened (as format_post does) when it runs long."""
    title = (outcome["title"] or "").strip()
    link = "\n" + display_url(url)
    text = headline(outcome, title) + link
    if grapheme_length(text) <= max_length:
        return text
    keep = len(title) - (grapheme_length(text) - max_length) - len(ELLIPSIS)
    for length in range(keep, MIN_TITLE - 1, -1):
        short = cut_title(title, length)
        text = headline(outcome, short + ELLIPSIS + closing_marks(short)) + link
        if grapheme_length(text) <= max_length:
            return text
    raise PostTooLong(f"{outcome['outcome_id']}: cannot fit post in {max_length} characters")


def one_line(text: str) -> bool:
    """No line breaks, other control characters or bidirectional overrides (as the
    artifact check requires), so a title can't add lines or reorder the post."""
    return not NOT_ONE_LINE.search(text)


def skip_reason(outcome: dict, url: str | None, today: dt.date) -> str | None:
    """Why the outcome is marked handled without a post, or None to post it."""
    if url is None:
        return "no roll call on the site to link"
    if not one_line(outcome["title"] or "") or not one_line(outcome["measure_label"]):
        return "title or measure isn't one line of text"
    if today - dt.date.fromisoformat(outcome["outcome_date"]) > MAX_OUTCOME_AGE:
        return f"more than {MAX_OUTCOME_AGE.days} days old when first seen"
    return None
