import datetime as dt
import json
import zlib
from pathlib import Path

import httpx
import pytest

from yan.ingest import supreme_court as ingest
from yan.stage import supreme_court as stage

FIXTURES = Path(__file__).parent / "fixtures"
TODAY = dt.date(2026, 12, 7)


def pdf(*dockets, compressed=True):
    """A PDF-shaped file linking to each docket's question presented, in one Flate stream
    (as the Court's calendars do) or in the clear."""
    links = b"".join(b"<</S/URI/URI(https://www.supremecourt.gov/qp/%s-%05dqp.pdf)>>"
                     % (d.split("-")[0].encode(), int(d.split("-")[1])) for d in dockets)
    body = zlib.compress(links) if compressed else links
    return b"%PDF-1.7\n1 0 obj <</Filter/FlateDecode>> stream\r\n" + body + b"\r\nendstream endobj\n%%EOF"


def docket(number, *proceedings, case_number=None, related=()):
    return {
        "CaseNumber": case_number or f"{number} ", "PetitionerTitle": "A, Petitioner", "RespondentTitle": "B",
        "LowerCourt": "Court X", "QPLink": f"../qp/{number.split('-')[0]}-{int(number.split('-')[1]):05d}qp.pdf",
        "RelatedCaseNumber": [{"RelatedType": t, "DisplayCaseNumber": n} for t, n in related],
        "ProceedingsandOrder": [{"Date": d, "Text": t} for d, t in proceedings],
    }


def list_page(*rows, kind="transcript"):
    """A transcript or audio list page with rows of (docket, name, date argued)."""
    cells = "".join(
        f"<tr><td style=\"text-align: left;\"><span style='display:block;width:80px;float:left;'>"
        f"<a href='../{'argument_transcripts' if kind == 'transcript' else 'audio'}/2026/{d}' Target='_blank'>{d}</a>"
        f"</span> <span style='display:block;'>{name}</span></td>\n"
        f"<td style=\"text-align: center; width: 120px;\">{when}</td></tr>" for d, name, when in rows)
    return f"<table><tr><th>Oral Argument</th><th>Date Argued</th></tr>{cells}</table>"


# Stage


def test_calendar_dockets_reads_the_courts_december_2026_calendar():
    dockets = stage.calendar_dockets((FIXTURES / "supreme_court_calendar_December2026.pdf").read_bytes())
    assert sorted(dockets) == sorted(["25-183", "25-842", "25-246", "25-238", "25-566", "25-840", "25-1017",
                                      "26-426", "25-965"])


def test_calendar_dockets_reads_plain_and_compressed_links_once_each():
    assert stage.calendar_dockets(pdf("25-1", "25-1017")) == ["25-1", "25-1017"]
    assert stage.calendar_dockets(pdf("25-6623", compressed=False)) == ["25-6623"]
    assert stage.calendar_dockets(pdf("25-1") + pdf("25-1", compressed=False)) == ["25-1"]


def test_calendar_dockets_ignores_other_links():
    other = b"%PDF-1.7 <</URI(https://www.supremecourt.gov/opinions/25-840.pdf)>> <</URI(https://e.com/qp/25-00001qp.pdf)>>"
    assert stage.calendar_dockets(other) == []


def test_parse_calendar_skips_a_file_that_isnt_a_calendar(caplog):
    assert stage.parse_calendar(pdf("25-1"), "calendars/notes.pdf") == []
    assert stage.parse_calendar(b"<html>", "calendars/December2026.pdf") == []
    assert stage.parse_calendar(pdf("25-1"), "calendars/December2026.pdf") == [
        {"source_file": "calendars/December2026.pdf", "calendar": "December2026", "docket": "25-1"}]


def test_parse_docket_reads_the_latest_dates_and_cases_heard_with_it():
    doc = docket("25-566",
                 ("Sep 04 2026", "SET FOR ARGUMENT on Wednesday, December 2, 2026.  VIDED."),
                 ("Oct 01 2026", "SET FOR ARGUMENT on Monday, December 7, 2026."),
                 ("Dec 07 2026", "Argued. For petitioners: ..."),
                 related=[("Vide", "25-238"), ("Other", "25-9")])
    assert stage.parse_docket(doc, "dockets/25-566.json") == {
        "source_file": "dockets/25-566.json", "docket": "25-566", "petitioner_title": "A, Petitioner",
        "respondent_title": "B", "lower_court": "Court X",
        "question_presented_url": "https://www.supremecourt.gov/qp/25-00566qp.pdf",
        "set_for_argument": "December 7, 2026", "argued": "Dec 07 2026", "argued_with": "25-238"}


def test_parse_docket_takes_a_capital_cases_number_and_no_dates_when_none():
    row = stage.parse_docket(docket("25-1003", case_number="25-1003 *** CAPITAL CASE ***"), "dockets/25-1003.json")
    assert (row["docket"], row["set_for_argument"], row["argued"], row["argued_with"]) == ("25-1003", None, None, None)


def test_parse_docket_skips_another_cases_docket():
    assert stage.parse_docket(docket("25-1"), "dockets/25-2.json") is None
    assert stage.parse_docket(["not", "a", "docket"], "dockets/25-2.json") is None


def test_parse_argument_list_reads_rows_and_resolves_links():
    page = list_page(("25-842", "Wassily v. Blanche, Att&#8217;y Gen.", "11/30/26"), kind="audio")
    assert stage.parse_argument_list(page, "audio/2026.html", "audio") == [{
        "source_file": "audio/2026.html", "list": "audio", "term": "2026", "docket": "25-842",
        "case_name": "Wassily v. Blanche, Att’y Gen.", "date_argued": "11/30/26",
        "url": "https://www.supremecourt.gov/oral_arguments/audio/2026/25-842"}]


def test_parse_argument_list_skips_links_off_the_courts_site():
    page = list_page(("25-1", "A v. B", "11/30/26")).replace("../argument_transcripts/2026/25-1",
                                                             "https://example.com/25-1")
    assert stage.parse_argument_list(page, "transcripts/2026.html", "transcript") == []


def test_parse_dir_reads_each_kind_of_file(tmp_path):
    (tmp_path / "calendars").mkdir()
    (tmp_path / "calendars" / "December2026.pdf").write_bytes(pdf("25-1"))
    (tmp_path / "dockets").mkdir()
    (tmp_path / "dockets" / "25-1.json").write_text(json.dumps(docket("25-1")))
    (tmp_path / "dockets" / "25-2.json").write_text("{")
    (tmp_path / "transcripts").mkdir()
    (tmp_path / "transcripts" / "2026.html").write_text(list_page(("25-1", "A v. B", "12/01/26")))
    calendar_cases, dockets, lists = stage.parse_dir(tmp_path)
    assert [c["docket"] for c in calendar_cases] == ["25-1"]
    assert [d["docket"] for d in dockets] == ["25-1"]
    assert [(r["list"], r["docket"]) for r in lists] == [("transcript", "25-1")]


# Ingest


CALENDARS_PAGE = """<a href='argument_calendars/MonthlyArgumentCalApril2026.pdf'>April</a>
<a href='argument_calendars/MonthlyArgumentCalNovember2026.pdf'>November</a>
<a href='argument_calendars/MonthlyArgumentCalDecember2026.pdf'>December</a>
<a href='argument_calendars/MonthlyArgumentCalJanuary2027.pdf'>January</a>"""


class FakeClient:
    """Serves the Court's pages from `pages` (path -> bytes, str, dict or an HTTP status);
    records each path requested."""

    def __init__(self, pages):
        self.pages, self.paths = pages, []

    def get(self, url, headers=None):
        assert url.startswith(stage.BASE + "/") and headers is None
        path = url[len(stage.BASE) + 1:]
        self.paths.append(path)
        request = httpx.Request("GET", url)
        page = self.pages.get(path, 404)
        if isinstance(page, int):
            return httpx.Response(page, request=request)
        if isinstance(page, dict):
            return httpx.Response(200, json=page, request=request)
        return httpx.Response(200, content=page.encode() if isinstance(page, str) else page, request=request)


def court(**overrides):
    pages = {
        "oral_arguments/calendarsandlists.aspx": CALENDARS_PAGE,
        "oral_arguments/argument_calendars/MonthlyArgumentCalApril2026.pdf": pdf("25-90"),
        "oral_arguments/argument_calendars/MonthlyArgumentCalNovember2026.pdf": pdf("25-10"),
        "oral_arguments/argument_calendars/MonthlyArgumentCalDecember2026.pdf": pdf("25-20", "25-21"),
        "oral_arguments/argument_calendars/MonthlyArgumentCalJanuary2027.pdf": pdf("25-30"),
        "RSS/Cases/JSON/25-10.json": docket("25-10", ("Nov 02 2026", "Argued. For petitioner: ...")),
        "RSS/Cases/JSON/25-20.json": docket("25-20", ("Dec 07 2026", "Argued. For petitioner: ...")),
        "RSS/Cases/JSON/25-21.json": docket("25-21", ("Sep 04 2026", "SET FOR ARGUMENT on Tuesday, December 8, 2026.")),
        "RSS/Cases/JSON/25-30.json": docket("25-30"),
        "oral_arguments/argument_transcript/2026": list_page(("25-20", "A v. B", "12/07/26")),
        "oral_arguments/argument_audio/2026": list_page(kind="audio"),
        "oral_arguments/argument_transcript/2025": list_page(),
        "oral_arguments/argument_audio/2025": list_page(kind="audio"),
    }
    return FakeClient({**pages, **overrides})


@pytest.fixture
def raw(monkeypatch, tmp_path):
    monkeypatch.setattr(ingest, "RAW_DIR", tmp_path)
    return tmp_path / "supreme_court"


def saved(raw):
    return sorted(p.relative_to(raw).as_posix() for p in raw.rglob("*") if p.is_file())


@pytest.mark.parametrize("day, term", [(dt.date(2026, 10, 1), 2026), (dt.date(2027, 9, 30), 2026),
                                       (dt.date(2026, 9, 30), 2025)])
def test_term_of(day, term):
    assert ingest.term_of(day) == term


def test_first_run_saves_this_terms_calendars_their_dockets_and_both_terms_lists(raw, capsys):
    client = court()
    ingest.ingest(client, today=TODAY)
    assert saved(raw) == [
        "audio/2025.html", "audio/2026.html",
        "calendars/December2026.pdf", "calendars/January2027.pdf", "calendars/November2026.pdf",
        "dockets/25-10.json", "dockets/25-20.json", "dockets/25-21.json", "dockets/25-30.json",
        "transcripts/2025.html", "transcripts/2026.html",
    ]
    # Last term's calendar is never fetched.
    assert not any("April2026" in p for p in client.paths)
    assert "::warning" not in capsys.readouterr().out


def test_later_runs_refetch_recent_calendars_unargued_dockets_and_this_terms_lists(raw):
    ingest.ingest(court(), today=TODAY)
    (raw / "calendars" / "October2026.pdf").write_bytes(pdf("25-5"))
    (raw / "dockets" / "25-5.json").write_text(json.dumps(docket("25-5", ("Oct 06 2026", "Argued."))))
    client = court(**{"oral_arguments/calendarsandlists.aspx":
                      CALENDARS_PAGE + "<a href='argument_calendars/MonthlyArgumentCalOctober2026.pdf'>"})
    ingest.ingest(client, today=TODAY)
    assert sorted(client.paths) == sorted([
        "oral_arguments/calendarsandlists.aspx",
        # November (last month) and later; October is saved and older.
        "oral_arguments/argument_calendars/MonthlyArgumentCalNovember2026.pdf",
        "oral_arguments/argument_calendars/MonthlyArgumentCalDecember2026.pdf",
        "oral_arguments/argument_calendars/MonthlyArgumentCalJanuary2027.pdf",
        # Not yet argued.
        "RSS/Cases/JSON/25-21.json", "RSS/Cases/JSON/25-30.json",
        "oral_arguments/argument_transcript/2026", "oral_arguments/argument_audio/2026",
    ])


def test_failed_requests_are_logged_and_the_run_goes_on(raw, capsys):
    ingest.ingest(court(**{"oral_arguments/argument_calendars/MonthlyArgumentCalDecember2026.pdf": 503,
                           "RSS/Cases/JSON/25-30.json": 500,
                           "oral_arguments/argument_transcript/2026": 404}), today=TODAY)
    assert saved(raw) == [
        "audio/2025.html", "audio/2026.html", "calendars/January2027.pdf", "calendars/November2026.pdf",
        "dockets/25-10.json", "transcripts/2025.html",
    ]
    assert "::warning" not in capsys.readouterr().out


def test_a_calendars_page_without_calendars_warns_on_the_run_page(raw, capsys):
    ingest.ingest(court(**{"oral_arguments/calendarsandlists.aspx": "<html>new site</html>"}), today=TODAY)
    out = capsys.readouterr().out
    assert out.startswith("::warning title=Supreme Court files changed::")
    assert "links to no argument calendars" in out


def test_a_calendar_without_cases_or_a_wrong_docket_isnt_saved_and_warns(raw, capsys):
    ingest.ingest(court(**{"oral_arguments/argument_calendars/MonthlyArgumentCalJanuary2027.pdf": b"%PDF-1.7",
                           "RSS/Cases/JSON/25-21.json": docket("25-99")}), today=TODAY)
    assert "calendars/January2027.pdf" not in saved(raw)
    assert "dockets/25-21.json" not in saved(raw)
    out = capsys.readouterr().out
    assert "calendar January2027 isn't a PDF linking to cases" in out
    assert "docket 25-21 isn't that case's docket" in out


def test_a_case_argued_before_and_on_a_later_calendar_is_fetched_again(raw):
    # 25-10 was argued in November; the January calendar lists it again (reargument).
    january = "oral_arguments/argument_calendars/MonthlyArgumentCalJanuary2027.pdf"
    ingest.ingest(court(**{january: pdf("25-30", "25-10")}), today=TODAY)
    client = court(**{january: pdf("25-30", "25-10")})
    ingest.ingest(client, today=TODAY)
    assert "RSS/Cases/JSON/25-10.json" in client.paths
    # Argued in its own calendar's month, or days before it (December's sitting can begin
    # Nov. 30): not fetched again.
    assert "RSS/Cases/JSON/25-20.json" not in client.paths
    (raw / "dockets" / "25-20.json").write_text(json.dumps(docket("25-20", ("Nov 30 2026", "Argued."))))
    client = court(**{january: pdf("25-30", "25-10")})
    ingest.ingest(client, today=TODAY)
    assert "RSS/Cases/JSON/25-20.json" not in client.paths


def test_last_argued_reads_the_latest_argument(tmp_path):
    path = tmp_path / "25-1.json"
    assert ingest.last_argued(path) is None
    path.write_text(json.dumps(docket("25-1", ("Oct 06 2026", "Argued. For petitioner: ..."),
                                      ("Jan 12 2027", "Argued. For petitioner: ..."))))
    assert ingest.last_argued(path) == dt.date(2027, 1, 12)
    path.write_text(json.dumps(docket("25-1", ("Sep 04 2026", "SET FOR ARGUMENT on Monday, December 7, 2026."))))
    assert ingest.last_argued(path) is None


def test_an_oversized_calendar_isnt_saved_and_warns(monkeypatch, raw, capsys):
    monkeypatch.setattr(ingest, "MAX_CALENDAR_BYTES", 100)
    ingest.ingest(court(), today=TODAY)
    assert not (raw / "calendars").exists()
    assert "calendar December2026 is" in capsys.readouterr().out


def test_a_list_page_without_its_header_isnt_saved_and_warns(raw, capsys):
    ingest.ingest(court(**{"oral_arguments/argument_audio/2026": "<html>Page not found</html>"}), today=TODAY)
    assert "audio/2026.html" not in saved(raw)
    assert "the 2026 audio list has no Date Argued column" in capsys.readouterr().out


def test_a_capital_cases_docket_is_saved(raw):
    ingest.ingest(court(**{"RSS/Cases/JSON/25-30.json": docket("25-30", case_number="25-30 *** CAPITAL CASE ***")}),
                  today=TODAY)
    assert (raw / "dockets" / "25-30.json").exists()
