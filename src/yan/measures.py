"""Map a vote's measure number, as recorded, to a Congress.gov bill type and number.

The House records "H R 1013" or "H RES 1655"; the Senate records "H.R. 2347",
"S. 5" or "S.J.Res. 98". Nominations ("PN1129", "PN11-22") and non-measure
questions ("QUORUM", "ADJOURN") have no bill and map to None.
"""

import re

# Letters of the recorded prefix -> Congress.gov API bill type.
BILL_TYPES = {
    "HR": "hr",
    "S": "s",
    "HRES": "hres",
    "SRES": "sres",
    "HJRES": "hjres",
    "SJRES": "sjres",
    "HCONRES": "hconres",
    "SCONRES": "sconres",
}


def parse_measure(measure_number: str | None) -> tuple[str, str] | None:
    """("hres", "1655") for "H RES 1655"; None when the measure isn't a bill or resolution."""
    if not measure_number:
        return None
    # ASCII digits only, at most six: the number goes into URLs and file paths.
    m = re.fullmatch(r"([A-Za-z. ]+?)\s*([0-9]{1,6})", measure_number.strip())
    if not m:
        return None
    bill_type = BILL_TYPES.get(re.sub(r"[^A-Z]", "", m.group(1).upper()))
    # No leading zeros: "H R 0001" is bill 1, and its file name must match "H R 1".
    return (bill_type, str(int(m.group(2)))) if bill_type else None


# "Senate amendment to ", "House amendment to the Senate amendment to ": what the
# House floor schedule writes before the measure when an item is one chamber's
# amendment to the other's bill.
AMENDMENT_BETWEEN_HOUSES = re.compile(r"(?:(?:the\s+)?(?:Senate|House)\s+amendments?\s+to\s+(?:the\s+)?)+", re.I)


def parse_amended_measure(measure_number: str | None) -> tuple[str, str] | None:
    """("hr", "2347") for "Senate amendment to H.R. 2347", the bill an amendment
    between the houses amends; None when the text isn't such an amendment."""
    m = AMENDMENT_BETWEEN_HOUSES.match((measure_number or "").strip())
    return parse_measure(measure_number.strip()[m.end():]) if m else None


def amended_bill_label(measure_number: str | None, bill_type: str, bill_number: str) -> str | None:
    """"Senate amendment to H.R. 1520" for "Senate Amendment to H.R.1520": the
    listed amendment between the houses, with the bill in citation form; None when
    the text isn't such an amendment."""
    m = AMENDMENT_BETWEEN_HOUSES.match((measure_number or "").strip())
    if not m:
        return None
    words = [w if w in ("Senate", "House") else w.lower() for w in m.group(0).title().split()]
    prefix = " ".join(words)
    return f"{prefix[0].upper()}{prefix[1:]} {bill_label(bill_type, bill_number)}"


# Congress.gov bill type -> citation prefix.
CITATION = {
    "hr": "H.R.", "s": "S.", "hres": "H.Res.", "sres": "S.Res.", "hjres": "H.J.Res.",
    "sjres": "S.J.Res.", "hconres": "H.Con.Res.", "sconres": "S.Con.Res.",
}


def bill_label(bill_type: str, bill_number: str) -> str:
    """("hres", "1655") -> "H.Res. 1655"."""
    return f"{CITATION[bill_type]} {bill_number}"


# A bill or resolution number in free text, as lobbying reports write them: "H.R. 1897",
# "H.R.10282", "HR 349", "HR-349", "H. R. 1777", "S.46", "S. 4953", "S 4666", "S-1538",
# "H.Con.Res. 14", "H. Con. Res. 1", "H.J. Res. 61". Letters are matched case-sensitively
# ("H.R. 1's 10 year" isn't S. 10), and longer prefixes come first so "H.Res. 5" isn't
# read as H.R. A prefix right after a letter, digit, period or apostrophe isn't one
# ("U.S. 1", "1's 10"), nor is "Form S-1" (a securities filing). "H-2B" and other
# letter-hyphen forms are left alone: "H-1477" may be a bill, but it may be a visa.
_DOT = r"\.?\s?"
_RES = r"(?:Res|RES|res)"
_CON = r"(?:Con|CON|con)"
_PREFIXES = [
    (rf"H{_DOT}{_CON}{_DOT}{_RES}", "hconres"),
    (rf"S{_DOT}{_CON}{_DOT}{_RES}", "sconres"),
    (rf"H{_DOT}J{_DOT}{_RES}", "hjres"),
    (rf"S{_DOT}J{_DOT}{_RES}", "sjres"),
    (rf"H{_DOT}{_RES}", "hres"),
    (rf"S{_DOT}{_RES}", "sres"),
    (r"H\.?\s?R", "hr"),
    (r"S", "s"),
]
_MEASURE_IN_TEXT = re.compile(
    r"(?<![A-Za-z0-9.'’])(?<!Form )(?<!Forms )"
    + "(?:" + "|".join(f"(?P<{t}>{p})" for p, t in _PREFIXES) + ")"
    # Between prefix and number: a period, spaces or one hyphen ("S.46", "S. 46", "S-46").
    + r"(?:\.\s*|\s*-\s*|\s+)?"
    # Not a figure: no letter or digit after the number, nor a comma or period and a
    # digit ("S 1,000 members", "HR 1.5 percent").
    + r"0*(?P<number>[1-9][0-9]{0,4})(?![0-9A-Za-z]|[.,][0-9])"
    # An ordinal Congress right after the number: "H.R. 5376 (117th Congress)".
    + r"(?:\s*[(,]?\s*(?P<congress>[1-9][0-9]{2})(?:st|nd|rd|th)\b)?"
)


def find_measures(text: str | None) -> list[tuple[str, str, int | None]]:
    """Each bill or resolution named in free text, as (bill type, number, Congress), in
    order of first mention and once each. The Congress is None unless the text gives one
    right after the number ("H.R. 5376 (117th Congress)"); the caller supplies its own
    otherwise. Only the number right after a prefix counts: in "H.R. 1, 2 and 3" just
    H.R. 1 is found."""
    found = []
    for m in _MEASURE_IN_TEXT.finditer(text or ""):
        bill_type = next(t for _, t in _PREFIXES if m.group(t))
        congress = int(m.group("congress")) if m.group("congress") else None
        key = (bill_type, m.group("number"), congress)
        if key not in found:
            found.append(key)
    return found
