"""Which votes get posted, per the STYLE.md post rules.

Each vote gets a Decision: a vote kind (which also picks the post headline),
or a skip with the reason. Anything not matched by a posting rule is skipped
("Unsure? Default to skip"); every vote still appears on the site.
"""

import re
from dataclasses import dataclass

# Measure types whose passage is posted: bills and joint/concurrent resolutions.
# Simple resolutions (H.Res., S.Res.) are not in the posting list.
POSTED_MEASURE = re.compile(r"^(H\.R\.|S\.|H\.J\.Res\.|S\.J\.Res\.|H\.Con\.Res\.|S\.Con\.Res\.) ")

# Resolutions expelling a member are simple resolutions, but the vote on one
# decides whether a member is removed, so it is posted.
# The Senate titles its resolutions "A resolution ..."; the House uses the gerund alone.
EXPULSION_TITLE = re.compile(r"^(?:an? (?:simple )?resolution )?expelling\b", flags=re.IGNORECASE)
RESOLUTION_MEASURE = re.compile(r"^(H|S)\.(Con\.)?Res\. ")
EXPULSION_QUESTION = re.compile(r"On (Agreeing to )?the Resolution|On Passage", flags=re.IGNORECASE)

_HOUSE_MEASURE_PREFIXES = {
    "H R": "H.R.",
    "H RES": "H.Res.",
    "H J RES": "H.J.Res.",
    "H CON RES": "H.Con.Res.",
    "S": "S.",
    "S RES": "S.Res.",
    "S J RES": "S.J.Res.",
    "S CON RES": "S.Con.Res.",
}

# Tallied by candidate, one roll call per ballot.
SPEAKER_QUESTION = "Election of the Speaker"

RECONSIDERED = ", Upon Reconsideration"


def measure_label(vote: dict) -> str | None:
    """Measure number in the conventional citation form, e.g. "H RES 1655" -> "H.Res. 1655"."""
    number = vote.get("measure_number")
    if not number:
        return None
    if vote["chamber"] == "house":
        m = re.fullmatch(r"([A-Z ]+?) ([0-9]+)", number)
        if m and m.group(1) in _HOUSE_MEASURE_PREFIXES:
            return f"{_HOUSE_MEASURE_PREFIXES[m.group(1)]} {m.group(2)}"
    return number


def outcome(vote: dict) -> bool | None:
    """True if the question was decided in the affirmative, False if not, None if unrecognized."""
    result = vote["result"] or ""
    if re.search(r"(Not Sustained|Failed|Rejected|Defeated)$", result):
        return False
    if re.search(r"(Passed|Agreed to|Confirmed|Sustained|Well Taken)$", result):
        return True
    return None


@dataclass(frozen=True)
class Decision:
    post: bool
    kind: str  # passage | veto_override | nomination | cloture | conference_report | disposing_motion | expulsion
    # | speaker_election | skip
    reason: str
    motion: str | None = None  # table / refer / postpone, for disposing motions


def skip(reason: str) -> Decision:
    return Decision(False, "skip", reason)


def decide(vote: dict) -> Decision:
    question = vote["question"] or ""
    title = vote.get("measure_title") or ""
    measure = measure_label(vote) or ""
    passed = outcome(vote)

    if vote["chamber"] == "house" and question == SPEAKER_QUESTION:
        return Decision(True, "speaker_election", "ballot for Speaker")
    if vote.get("yea_count") is None:
        return skip("not a yea/nay vote (quorum call)")
    if re.search(r"(?i)providing for (the )?consideration", title):
        return skip("rule (H.Res. providing for consideration)")

    if RESOLUTION_MEASURE.match(measure) and EXPULSION_TITLE.match(title) and EXPULSION_QUESTION.match(question):
        return Decision(True, "expulsion", f"vote on {measure or 'a resolution'} expelling a member")

    if vote["chamber"] == "house":
        return _decide_house(vote, question, measure, passed)
    return _decide_senate(vote, question, measure, passed)


def _decide_house(vote, question, measure, passed) -> Decision:
    if question.startswith("Passage, Objections of the President"):
        return Decision(True, "veto_override", "veto override")
    if question == "On Agreeing to the Conference Report":
        return Decision(True, "conference_report", "conference report")
    if question.startswith("On Motion to Suspend the Rules"):
        if passed:
            return Decision(True, "passage", "suspension vote that passed")
        return skip("suspension vote that did not pass")
    if question == "On Passage" or question.startswith("On Agreeing to the Resolution"):
        if POSTED_MEASURE.match(measure):
            return Decision(True, "passage", "passage of a bill or joint/concurrent resolution")
        return skip("simple resolution (not in the posting list)")
    if m := re.fullmatch(r"On Motion to (Table|Refer|Postpone(?: Consideration)?)", question):
        return _disposing_motion(vote, m.group(1), measure, passed)
    return skip(f"procedural or amendment vote: {question}")


def _decide_senate(vote, question, measure, passed) -> Decision:
    vote_title = vote.get("vote_title") or ""
    if question.startswith(("On the Cloture Motion", "On Cloture on")):
        return _with_subject(vote, Decision(True, "cloture", "cloture"))
    if question.startswith("On the Nomination"):
        return _with_subject(vote, Decision(True, "nomination", "nomination"))
    if re.match(r"On (Overriding the Veto|the Veto Message)|.*Objections of the President", question):
        return Decision(True, "veto_override", "veto override")
    if question.startswith("On the Conference Report"):
        return Decision(True, "conference_report", "conference report")
    if question.startswith(("On Passage of the Bill", "On the Joint Resolution", "On the Concurrent Resolution")):
        if POSTED_MEASURE.match(measure):
            return Decision(True, "passage", "passage of a bill or joint/concurrent resolution")
        return skip(f"passage vote on an unrecognized measure type: {measure}")
    if m := re.match(r"On the Motion to (Table|Refer|Postpone)", question):
        # The Senate's vote title names what is being tabled: the measure
        # itself, or an amendment, motion, point of order, or appeal.
        target = re.sub(r"^.*?Motion to (Table|Refer|Postpone)\b:?\s*", "", vote_title, flags=re.I)
        if vote.get("amendment_number") or re.search(r"(?i)amdt|motion|point of order|appeal", target):
            return skip(f"motion to {m.group(1).lower()} an amendment, motion, or point of order")
        return _disposing_motion(vote, m.group(1), measure, passed)
    return skip(f"procedural or amendment vote: {question}")


def _disposing_motion(vote, motion, measure, passed) -> Decision:
    """STYLE.md exception: a motion to table/refer/postpone that ends floor
    consideration of a measure is posted. Only an agreed-to motion ends
    consideration; a rejected one leaves the measure pending."""
    motion = motion.split()[0].lower()
    if vote.get("amendment_number") or not measure:
        return skip(f"motion to {motion} not directed at a measure")
    if not passed:
        return skip(f"motion to {motion} {measure} not agreed to (measure still pending)")
    return Decision(True, "disposing_motion", f"motion to {motion} that disposes of {measure}", motion=motion)


def _with_subject(vote, decision) -> Decision:
    """Cloture and nomination headlines name only the title, or the measure
    without one; with neither, the post would have no subject."""
    if not headline_title(vote, decision):
        return skip(f"{decision.reason} vote with no title or number to cite")
    return decision


def headline_title(vote: dict, decision: Decision) -> str:
    """The official title or nominee + position that goes in the headline."""
    title = (vote.get("measure_title") or "").strip()
    if decision.kind == "nomination":
        # Official form: "Peter Hegseth, of Tennessee, to be Secretary of Defense"
        m = re.fullmatch(r"(.+?), of [^,]+, to be (.+)", title)
        # No official title: cite the nomination number (decide skips a vote with neither).
        return f"{m.group(1)} as {m.group(2)}" if m else title or (measure_label(vote) or "").strip()
    if decision.kind == "cloture":
        # Official forms vary: "Motion to Invoke Cloture: Motion to Proceed to S. 5",
        # "... Cloture on the Motion to Proceed: H.R. 7008", "... Cloture Re: Amdt. No. 4308",
        # "Upon Reconsideration, Motion to Invoke Cloture ...". All become the most
        # common form, "Motion to Proceed to {measure}", with reconsideration last
        # as the Senate also writes it ("..., Upon Reconsideration").
        # The Senate's capitalization varies too, so match ignoring case.
        stripped = (vote.get("vote_title") or "").strip()
        reconsidered = re.match(r"^Upon Reconsideration[,:]\s*", stripped, flags=re.IGNORECASE)
        if reconsidered:
            stripped = stripped[reconsidered.end():]
        stripped = re.sub(r"^Motion to Invoke Cloture(?::\s*|\s+Re:\s*|\s+on\s+)(?:the\s+)?", "", stripped,
                          flags=re.IGNORECASE)
        stripped = re.sub(r"^Motion to Proceed(?::\s*|\s+to\s+)", "Motion to Proceed to ", stripped,
                          flags=re.IGNORECASE)
        if reconsidered and stripped and not re.search(RECONSIDERED + "$", stripped, flags=re.IGNORECASE):
            stripped += RECONSIDERED
        return stripped or title or (measure_label(vote) or "").strip()
    return title
