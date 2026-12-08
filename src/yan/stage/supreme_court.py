"""Parse saved Supreme Court files into the cases on its argument calendars.

Files under data/raw/supreme_court/ (yan.ingest.supreme_court), all from
supremecourt.gov:

    calendars/{Month}{Year}.pdf  a monthly argument calendar, e.g. December2026.pdf
    dockets/{docket}.json        a case's docket, e.g. 25-840.json
    transcripts/{term}.html      the term's list of argument transcripts
    audio/{term}.html            the term's list of argument audio

The calendars are PDFs only. Each case on one links to the Court's
"question presented" PDF (/qp/25-00840qp.pdf), and those links carry the
docket numbers, so calendar_dockets reads the links rather than the page's
text: no PDF library is needed, only zlib to inflate the compressed parts.

Values are staged as strings, as recorded; dbt parses the dates. A file that
isn't what its name says is logged and skipped: the Court's arguments are
secondary to votes, so a bad file never fails the run.
"""

import html
import json
import logging
import re
import zlib
from pathlib import Path
from urllib.parse import urljoin

log = logging.getLogger(__name__)

BASE = "https://www.supremecourt.gov"
# A docket number of a case on the merits docket, e.g. 25-840 (term year, number).
# Original-jurisdiction and application numbers (22O141, 25A123) aren't argued this way.
DOCKET = re.compile(r"(\d{2})-(\d{1,5})", re.ASCII)
CALENDAR = re.compile(r"([A-Z][a-z]+)(\d{4})", re.ASCII)
TERM = re.compile(r"\d{4}", re.ASCII)
# A calendar's link to a case's question presented: /qp/25-00840qp.pdf.
QP_LINK = re.compile(rb"/URI\s*\(https?://www\.supremecourt\.gov/qp/(\d{2})-(\d{5})qp\.pdf\)")
QP_FILE = re.compile(r"(?:\.\./)?qp/(\d{2}-\d{5}qp\.pdf)", re.ASCII)
# Calendars are about 75 KB; a stream inflating past this is not a calendar's.
MAX_INFLATED = 4 * 1024 * 1024
SET_FOR_ARGUMENT = re.compile(r"SET FOR ARGUMENT on (?:[A-Za-z]+, )?([A-Z][a-z]+ \d{1,2}, \d{4})")
ARGUED = re.compile(r"\s*Argued\.")
# One row of a transcript or audio list: the docket number links to the transcript or
# audio, then the case name, then the date argued (11/30/26).
LIST_ROW = re.compile(
    r"<a\s+href=['\"]([^'\"]+)['\"][^>]*>\s*(\d{2}-\d{1,5})\s*</a>\s*</span>\s*"
    r"<span[^>]*>(.*?)</span>\s*</td>\s*<td[^>]*>\s*(\d{1,2}/\d{1,2}/\d{2})\s*</td>",
    re.S | re.ASCII,
)


def docket_number(term: str, number: str) -> str:
    """25-840 from the parts of 25-00840."""
    return f"{term}-{int(number)}"


def _streams(pdf: bytes):
    """The PDF's bytes, then each of its streams inflated (those that are Flate-compressed),
    each cut off at MAX_INFLATED."""
    yield pdf
    for m in re.finditer(rb"stream\r?\n", pdf):
        end = pdf.find(b"endstream", m.end())
        if end < 0:
            break
        try:
            yield zlib.decompressobj().decompress(pdf[m.end():end], MAX_INFLATED)
        except zlib.error:
            continue  # not compressed, or not Flate: its links were in the bytes already


def calendar_dockets(pdf: bytes) -> list[str]:
    """The docket numbers an argument calendar links to, each once, in the order the links
    appear in the file (not the calendar's order: the Court's files list them last first)."""
    dockets = []
    for part in _streams(pdf):
        for term, number in QP_LINK.findall(part):
            docket = docket_number(term.decode(), number.decode())
            if docket not in dockets:
                dockets.append(docket)
    return dockets


def parse_calendar(pdf: bytes, source_file: str) -> list[dict]:
    calendar = Path(source_file).stem
    if not CALENDAR.fullmatch(calendar) or not pdf.startswith(b"%PDF"):
        log.warning("supreme court: %s isn't an argument calendar; skipped", source_file)
        return []
    dockets = calendar_dockets(pdf)
    if not dockets:
        log.warning("supreme court: %s links to no cases", source_file)
    return [{"source_file": source_file, "calendar": calendar, "docket": d} for d in dockets]


def _text(value) -> str | None:
    return value.strip() or None if isinstance(value, str) else None


def case_number(doc) -> str | None:
    """A docket's case number: its CaseNumber's first word, since a capital case's reads
    "25-1003 *** CAPITAL CASE ***"."""
    number = doc.get("CaseNumber") if isinstance(doc, dict) else None
    return number.split()[0] if isinstance(number, str) and number.split() else None


def parse_docket(doc, source_file: str) -> dict | None:
    """One case from its docket: the parties as titled, the lower court, its question
    presented, the latest date it was set for argument and argued, as recorded, and the
    cases argued with it."""
    docket = Path(source_file).stem
    if case_number(doc) != docket:
        log.warning("supreme court: %s isn't docket %s; skipped", source_file, docket)
        return None
    set_for, argued = None, None
    proceedings = doc.get("ProceedingsandOrder")
    for entry in proceedings if isinstance(proceedings, list) else []:
        if not isinstance(entry, dict) or not isinstance(entry.get("Text"), str):
            continue
        if m := SET_FOR_ARGUMENT.search(entry["Text"]):
            set_for = m.group(1)
        if ARGUED.match(entry["Text"]):
            argued = _text(entry.get("Date"))
    related = doc.get("RelatedCaseNumber")
    argued_with = [_text(r.get("DisplayCaseNumber")) for r in (related if isinstance(related, list) else [])
                   if isinstance(r, dict) and r.get("RelatedType") == "Vide"]
    argued_with = [d for d in argued_with if d and DOCKET.fullmatch(d)]
    qp = QP_FILE.fullmatch(_text(doc.get("QPLink")) or "")
    return {
        "source_file": source_file,
        "docket": docket,
        "petitioner_title": _text(doc.get("PetitionerTitle")),
        "respondent_title": _text(doc.get("RespondentTitle")),
        "lower_court": _text(doc.get("LowerCourt")),
        "question_presented_url": f"{BASE}/qp/{qp.group(1)}" if qp else None,
        "set_for_argument": set_for,
        "argued": argued,
        # Cases the Court hears together ("Vide"), comma-separated: the transcript and
        # audio lists show such a pair once, under one of the numbers.
        "argued_with": ",".join(argued_with) or None,
    }


def parse_argument_list(page: str, source_file: str, kind: str) -> list[dict]:
    """The cases on a term's list of argument transcripts or audio: docket number, the
    case name as listed, the date argued and the link to the transcript or audio."""
    term = Path(source_file).stem
    if not TERM.fullmatch(term):
        log.warning("supreme court: %s isn't a term's list; skipped", source_file)
        return []
    base = f"{BASE}/oral_arguments/argument_{'transcript' if kind == 'transcript' else 'audio'}/{term}"
    rows = []
    for href, docket, name, argued in LIST_ROW.findall(page):
        url = _absolute(base, html.unescape(href))
        if url is None:
            log.warning("supreme court: %s: %s link %r isn't on supremecourt.gov; skipped", source_file, docket, href)
            continue
        rows.append({"source_file": source_file, "list": kind, "term": term, "docket": docket,
                     "case_name": re.sub(r"\s+", " ", html.unescape(re.sub(r"<[^>]*>", "", name))).strip() or None,
                     "date_argued": argued, "url": url})
    return rows


def _absolute(base: str, href: str) -> str | None:
    """href resolved against the list page's address, or None when it leaves supremecourt.gov.
    The lists link with ../ (../audio/2026/25-183)."""
    url = urljoin(base, href)
    return url if url.startswith(BASE + "/") else None


def parse_dir(raw: Path) -> tuple[list[dict], list[dict], list[dict]]:
    """(calendar cases, dockets, argument list rows) from data/raw/supreme_court/."""
    calendar_cases, dockets, lists = [], [], []
    for path in sorted((raw / "calendars").glob("*.pdf")):
        calendar_cases += parse_calendar(path.read_bytes(), path.relative_to(raw).as_posix())
    for path in sorted((raw / "dockets").glob("*.json")):
        source = path.relative_to(raw).as_posix()
        try:
            doc = json.loads(path.read_text())
        except (UnicodeDecodeError, ValueError):
            log.warning("supreme court: %s isn't JSON; skipped", source)
            continue
        if row := parse_docket(doc, source):
            dockets.append(row)
    for kind, folder in (("transcript", "transcripts"), ("audio", "audio")):
        for path in sorted((raw / folder).glob("*.html")):
            lists += parse_argument_list(path.read_text(errors="replace"), path.relative_to(raw).as_posix(), kind)
    return calendar_cases, dockets, lists
