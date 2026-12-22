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
