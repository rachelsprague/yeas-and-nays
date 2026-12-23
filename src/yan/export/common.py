"""Helpers the export modules share: the Eastern time zone, the order of bill types, and
one-line titles."""

import re
from zoneinfo import ZoneInfo

from yan.text import NOT_ONE_LINE_CHARS


EASTERN = ZoneInfo("America/New_York")


BILL_TYPE_ORDER = ("hr", "s", "hjres", "sjres", "hconres", "sconres", "hres", "sres")


NOT_ONE_LINE_RUN = re.compile(NOT_ONE_LINE_CHARS + "+")


def one_line(text: str | None) -> str | None:
    """A title with each run of line breaks, control characters and bidirectional overrides
    replaced by one space, so it passes the artifact check's one-line rule. Text that
    already passes is returned unchanged (committed entries must not change)."""
    return NOT_ONE_LINE_RUN.sub(" ", text) if text else text
