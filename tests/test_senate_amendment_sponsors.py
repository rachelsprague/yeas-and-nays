"""Who offered the amendment a Senate roll call is on: the Congress.gov amendment fetch
(yan.ingest.congress_gov), its parser (yan.stage.congress_gov), and the vote file's
amendment_by (yan.export.movers)."""

import datetime as dt
import json
from pathlib import Path

import httpx
import pytest

from yan.export.movers import ClerkNames, vote_movers
from yan.ingest import congress_gov
from yan.stage.congress_gov import parse_amendment, parse_amendments_dir

FIXTURE = Path(__file__).parent / "fixtures" / "senate_119_2_00249_amendment.xml"


def _amendment(number="2963", congress=119, sponsors=None, kind="SAMDT") -> dict:
    if sponsors is None:
        sponsors = [{"bioguideId": "M001244", "fullName": "Sen. Moody, Ashley [R-FL]"}]
    return {"amendment": {"congress": congress, "number": number, "type": kind, "sponsors": sponsors},
            "request": {"amendmentNumber": number, "amendmentType": "samdt", "congress": str(congress)}}


class _Client:
    """Serves each amendment, except those in `missing` (HTTP 404), `slow` (a timeout) and
    `broken` (HTTP 500)."""

    def __init__(self, missing=(), slow=(), broken=()):
        self.missing, self.slow, self.broken, self.urls, self.headers = missing, slow, broken, [], []

    def get(self, url, headers=None):
        self.urls.append(url)
        self.headers.append(headers)
        request = httpx.Request("GET", url)
        number = url.split("/samdt/")[1].split("?")[0]
        if number in self.slow:
            raise httpx.ReadTimeout("slow", request=request)
        if number in self.missing:
            return httpx.Response(404, request=request)
        if number in self.broken:
            return httpx.Response(500, request=request)
        return httpx.Response(200, json=_amendment(number), request=request)


@pytest.fixture
def raw(monkeypatch, tmp_path):
    monkeypatch.setattr(congress_gov, "RAW_DIR", tmp_path)
    return tmp_path


def _voted(*numbers, on=dt.date(2026, 9, 28)):
    return {(119, n): on - dt.timedelta(days=i) for i, n in enumerate(numbers)}


def test_voted_senate_amendments_reads_the_roll_calls_amendment_number(raw):
    vote_dir = raw / "senate" / "119" / "2"
    vote_dir.mkdir(parents=True)
    (vote_dir / "vote_119_2_00249.xml").write_bytes(FIXTURE.read_bytes())
    # The vote is on S.Amdt. 6835 (to S.Amdt. 6776 to S. 4668).
    assert congress_gov.voted_senate_amendments() == {(119, "6835"): dt.date(2026, 9, 28)}


def test_each_amendment_is_fetched_once_with_the_key_in_a_header(raw):
    client = _Client()
    congress_gov.ingest_amendments(client, "k", _voted("2963", "10"))
    assert client.urls == [congress_gov.AMENDMENT_URL.format(congress=119, number=n) for n in ("2963", "10")]
    assert all(h == {"X-Api-Key": "k"} for h in client.headers)
    assert not any("=k" in url or "api_key" in url for url in client.urls)
    saved = json.loads(congress_gov.amendment_path(119, "2963").read_text())
    assert saved["amendment"]["sponsors"][0]["bioguideId"] == "M001244"

    # A sponsor doesn't change: a saved amendment is never fetched again.
    again = _Client()
    congress_gov.ingest_amendments(again, "k", _voted("2963", "10"))
    assert again.urls == []


def test_missing_amendments_are_fetched_newest_vote_first_up_to_a_cap(raw, monkeypatch):
    monkeypatch.setattr(congress_gov, "AMENDMENTS_PER_RUN", 2)
    client = _Client()
    congress_gov.ingest_amendments(client, "k", _voted("1", "2", "3"))  # 1 voted on last
    assert [u.split("/samdt/")[1].split("?")[0] for u in client.urls] == ["1", "2"]
    client = _Client()
    congress_gov.ingest_amendments(client, "k", _voted("1", "2", "3"))
    assert [u.split("/samdt/")[1].split("?")[0] for u in client.urls] == ["3"]


def test_an_amendment_not_on_congress_gov_yet_or_timing_out_is_tried_next_run(raw, caplog):
    congress_gov.ingest_amendments(_Client(missing=["1"], slow=["2"]), "k", _voted("1", "2", "3"))
    assert "119/samdt1 not found (HTTP 404); trying again next run" in caplog.text
    assert "119/samdt2 failed (ReadTimeout); trying again next run" in caplog.text
    assert not congress_gov.amendment_path(119, "1").exists()
    assert not congress_gov.amendment_path(119, "2").exists()
    assert congress_gov.amendment_path(119, "3").exists()


def test_timeouts_in_a_row_stop_the_amendment_fetches(raw, caplog):
    client = _Client(slow=["1", "2", "3"])
    congress_gov.ingest_amendments(client, "k", _voted("1", "2", "3", "4"))
    assert "3 amendments failed in a row; stopping amendment fetches" in caplog.text
    assert not any("/samdt/4?" in url for url in client.urls)


def test_another_error_fails_the_run(raw):
    with pytest.raises(httpx.HTTPStatusError):
        congress_gov.ingest_amendments(_Client(broken=["1"]), "k", _voted("1"))


def test_a_response_without_an_amendment_fails_the_run_and_saves_nothing(raw):
    class Empty(_Client):
        def get(self, url, headers=None):
            return httpx.Response(200, json={"request": {}}, request=httpx.Request("GET", url))

    with pytest.raises(ValueError, match="no 'amendment'"):
        congress_gov.ingest_amendments(Empty(), "k", _voted("1"))
    assert not congress_gov.amendment_path(119, "1").exists()


def test_parse_amendment_takes_the_sponsor():
    assert parse_amendment(json.dumps(_amendment()).encode(), "119/amendments/samdt2963.json") == {
        "source_file": "119/amendments/samdt2963.json", "congress": "119", "amendment_number": "2963",
        "sponsor_bioguide_id": "M001244", "sponsor_full_name": "Sen. Moody, Ashley [R-FL]",
    }


def test_parse_amendment_without_a_sponsor_leaves_it_null():
    row = parse_amendment(json.dumps(_amendment(sponsors=[])).encode(), "x")
    assert row["sponsor_bioguide_id"] is None


@pytest.mark.parametrize("change, message", [
    ({"type": "HAMDT"}, "not SAMDT"),
    ({"number": "12/../x"}, "not one to six ASCII digits"),
    ({"congress": "next"}, "not one to three ASCII digits"),
])
def test_parse_amendment_refuses_another_kind_or_a_number_that_isnt_one(change, message):
    doc = _amendment()
    doc["amendment"].update(change)
    with pytest.raises(ValueError, match=message):
        parse_amendment(json.dumps(doc).encode(), "x")


def test_parse_amendments_dir(raw):
    congress_gov.ingest_amendments(_Client(), "k", _voted("2963"))
    [row] = parse_amendments_dir(raw / "congress_gov")
    assert (row["source_file"], row["amendment_number"]) == ("119/amendments/samdt2963.json", "2963")


def test_a_senate_amendment_vote_names_its_sponsor():
    votes = [{"vote_id": "s119-1-0073", "chamber": "senate", "congress": 119, "vote_date": dt.date(2025, 2, 20)},
             {"vote_id": "s119-1-0074", "chamber": "senate", "congress": 119, "vote_date": dt.date(2025, 2, 20)}]
    assert vote_movers(votes, [], ClerkNames([]), {"s119-1-0073": "W000779"}) == {
        "s119-1-0073": {"amendment_by": {"bioguide_id": "W000779"}},
    }
    # A House vote isn't looked up there, even with the same ID.
    house = [{"vote_id": "h119-1-0073", "chamber": "house", "congress": 119, "vote_date": dt.date(2025, 2, 20),
              "amendment_author": None}]
    assert vote_movers(house, [], ClerkNames([]), {"h119-1-0073": "W000779"}) == {}


def test_export_writes_a_senate_votes_amendment_sponsor(tmp_path):
    import duckdb

    from export_helpers import _warehouse
    from yan.export.json_export import run

    warehouse = tmp_path / "warehouse.duckdb"
    _warehouse(warehouse, [])
    con = duckdb.connect(str(warehouse))
    # The helper's one vote, made a Senate vote on an amendment.
    con.execute("update votes set vote_id = 's119-1-0001', chamber = 'senate'")
    con.execute("update positions set vote_id = 's119-1-0001', chamber = 'senate'")
    con.execute("insert into senate_amendment_sponsors values ('s119-1-0001', 'S.Amdt. 10', 'A000001')")
    con.close()
    out = tmp_path / "out"
    run(warehouse, out)
    assert json.loads((out / "votes" / "s119-1-0001.json").read_text())["amendment_by"] == {"bioguide_id": "A000001"}


def test_export_leaves_out_a_sponsor_the_roll_call_doesnt_list(tmp_path):
    # scripts/check_data_artifact.py fails a Senate amendment_by that isn't one of the vote's
    # positions, so export doesn't write one.
    import duckdb
    from export_helpers import _warehouse
    from yan.export.json_export import run

    warehouse = tmp_path / "warehouse.duckdb"
    _warehouse(warehouse, [])
    con = duckdb.connect(str(warehouse))
    con.execute("update votes set vote_id = 's119-1-0001', chamber = 'senate'")
    con.execute("update positions set vote_id = 's119-1-0001', chamber = 'senate'")
    con.execute("insert into senate_amendment_sponsors values ('s119-1-0001', 'S.Amdt. 10', 'Z000009')")
    con.close()
    out = tmp_path / "out"
    run(warehouse, out)
    assert "amendment_by" not in json.loads((out / "votes" / "s119-1-0001.json").read_text())


def test_ingest_parses_the_senate_roll_calls_once(raw, monkeypatch):
    from yan.stage import senate
    calls = []
    real = senate.parse_dir
    monkeypatch.setattr(senate, "parse_dir", lambda path: calls.append(path) or real(path))
    monkeypatch.setenv("CONGRESS_API_KEY", "k")
    monkeypatch.setattr(congress_gov, "members_by_congress", lambda: {})
    congress_gov.ingest(_Client(), dt.date(2026, 9, 28))
    assert [p for p in calls if p.name == "senate"] == [raw / "senate"]
