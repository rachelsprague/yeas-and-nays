import datetime as dt
from pathlib import Path

import httpx
import pytest
import yaml

from congress_pin import pin_congress
from yan.http import Client
from yan.ingest import floor as ingest
from yan.ingest import senate_confirmations_backfill as backfill


@pytest.fixture(autouse=True)
def in_the_119th(monkeypatch):
    """The fixtures are 119th Congress Senate days."""
    pin_congress(monkeypatch, 119)


UNIT_TESTS = Path(__file__).parent.parent / "transform" / "models" / "marts" / "floor" / "_floor_unit_tests.yml"


def test_confirmations_match_the_dbt_models_unit_test():
    """The backfill builds the senate_voice_confirmations model's rows in Python: given the
    model's unit test inputs, it must give that test's expected rows."""
    [test] = [t for t in yaml.safe_load(UNIT_TESTS.read_text())["unit_tests"]
              if t["model"] == "senate_voice_confirmations"]
    [given] = test["given"]
    # As staged: every value a string (or None), as parse_senate_day gives it.
    rows = [{k: None if v is None else str(v) for k, v in row.items()} for row in given["rows"]]
    found = [{"confirmation_id": f"{backfill._id_part(c['docnum'])}:{c['action_date']}", "docnum": c["docnum"],
              "nominees": c["nominees"], "is_military": c["is_military"]}
             for c in backfill.confirmations(rows)]
    assert sorted(found, key=lambda r: r["confirmation_id"]) == sorted(
        test["expect"]["rows"], key=lambda r: r["confirmation_id"])


SESSION_DAYS = b"""<?xml version="1.0" encoding="UTF-8"?><CongressSessionDayConvenings Congress="119" SessionNumber="2">
  <LegislativeDay LegislativeDayDate="2026-11-09T00:00:00-05:00"><SessionDay>
    <ConveneDate>2026-11-09T15:00:00-05:00</ConveneDate></SessionDay></LegislativeDay>
  <LegislativeDay LegislativeDayDate="2026-11-10T00:00:00-05:00"><SessionDay>
    <ConveneDate>2026-11-10T10:00:00-05:00</ConveneDate></SessionDay></LegislativeDay>
  <LegislativeDay LegislativeDayDate="2026-11-11T00:00:00-05:00"><SessionDay>
    <ConveneDate>2026-11-11T10:00:00-05:00</ConveneDate></SessionDay></LegislativeDay>
  <LegislativeDay LegislativeDayDate="2026-11-12T00:00:00-05:00"><SessionDay>
    <ConveneDate>2026-11-12T10:00:00-05:00</ConveneDate></SessionDay></LegislativeDay>
  <LegislativeDay LegislativeDayDate="2026-11-13T00:00:00-05:00"><SessionDay>
    <ConveneDate>2026-11-13T10:00:00-05:00</ConveneDate></SessionDay></LegislativeDay>
</CongressSessionDayConvenings>"""


def _document(docnum: str, title: str, *statuses: str) -> str:
    texts = "".join(f"<document_status_text>\n{s}\n</document_status_text>" for s in statuses)
    return (f"<document><docnum> {docnum}</docnum><document_prefix>{docnum[:2]}</document_prefix>"
            f"<document_title><![CDATA[{title}]]></document_title>{texts}</document>")


def _floor_log(day: str, *documents: str) -> bytes:
    return (f'<?xml version="1.0" encoding="UTF-8"?><daily_senate_floor_activity><congress>119</congress>'
            f'<date_iso_8601>{day}</date_iso_8601><section type="executive_business">'
            f'{"".join(documents)}</section></daily_senate_floor_activity>').encode()


NOV_10 = _floor_log(
    "2026-11-10",
    _document("PN975", "183 nominations in the Army beginning with Kyle R. Abruzzese and ending with\n1253917012",
              "Confirmed by the Senate by Voice Vote."),
    _document("PN1135", "Brig. Gen. David C. Phillips, in the Army, to be Lieutenant General",
              "Confirmed by the Senate by Voice Vote."),
    _document("PN1255-6", "Natasha Franceschi, of California, to be Ambassador to the Republic of Nicaragua",
              "Confirmed by the Senate by Voice Vote."),
    _document("PN730-7", "Scott Bessent, of South Carolina, to be United States Governor",
              "Confirmed by the Senate by Yea-Nay Vote. 49 - 41. Record Vote Number: 330"),
)


def test_backfill_adds_each_unlogged_session_days_counts(monkeypatch):
    monkeypatch.setattr("yan.http.RETRY_BACKOFF_SECONDS", [])
    fetched = []

    def handler(request):
        url = str(request.url)
        fetched.append(url)
        return {
            ingest.SENATE_DAYS_URL: httpx.Response(200, content=SESSION_DAYS),
            ingest.SENATE_DAY_URL.format(day=dt.date(2026, 11, 10)): httpx.Response(200, content=NOV_10),
            ingest.SENATE_DAY_URL.format(day=dt.date(2026, 11, 11)): httpx.Response(500, text="error"),
        }.get(url, httpx.Response(200, text="<html>not found</html>"))

    logged = [{"date": "2026-11-09", "congress": 119, "nominations": 9, "nominees": 9, "military_nominations": 0,
               "military_nominees": 0, "floor_log_url": "https://example.gov/logged"}]
    merged, failed = backfill.backfill(Client(delay=0, transport=httpx.MockTransport(handler)),
                                       logged, dt.date(2026, 11, 12))

    # Nov. 9 is logged and Nov. 13 is after today: neither is fetched.
    assert [u for u in fetched if u != ingest.SENATE_DAYS_URL] == [
        ingest.SENATE_DAY_URL.format(day=dt.date(2026, 11, d)) for d in (10, 11, 12)]
    assert failed == [dt.date(2026, 11, 11)]
    assert merged == [
        {"date": "2026-11-10", "congress": 119, "nominations": 3, "nominees": 185,
         "military_nominations": 2, "military_nominees": 184,
         "floor_log_url": ingest.SENATE_DAY_URL.format(day=dt.date(2026, 11, 10))},
        logged[0],  # already logged: left as it was
    ]


def test_confirmations_skip_rows_whose_congress_or_date_dont_parse():
    rows = [{"congress": c, "activity_date": d, "docnum": "PN1", "document_prefix": "PN", "status_order": "0",
             "document_title": "A, in the Navy, to be Captain", "status_text": "Confirmed by the Senate by Voice Vote."}
            for c, d in (("11²", "2026-11-10"), ("119", "Nov. 10"), ("119", None))]
    assert backfill.confirmations(rows) == []
