import datetime as dt
import json

import httpx
import pytest

from congress_pin import pin_congress
from yan.export.committees import closed_meetings_document, hearings_document
from yan.ingest import committee_meetings as cm
from yan.stage import committee_meetings as stage


@pytest.fixture(autouse=True)
def in_the_119th(monkeypatch):
    """The fixtures are 119th Congress meetings; 120 is the next Congress."""
    pin_congress(monkeypatch, 119)

NOW = dt.datetime(2026, 12, 1, 22, 0, tzinfo=dt.UTC)


def entry(chamber, event_id, update):
    return {"chamber": chamber, "congress": 119, "eventId": event_id, "updateDate": update}


def detail(chamber, event_id, update, **extra):
    return {"committeeMeeting": {"chamber": chamber, "eventId": event_id, "updateDate": update, **extra}}


class FakeClient:
    """Serves list pages per Congress and meeting details; records every URL."""

    def __init__(self, lists, details=None, fail=(), status=500):
        """`lists` maps a Congress to its entries, or to an HTTP status for a failing list;
        meetings in `fail` answer `status`."""
        self.lists, self.details, self.fail, self.status, self.urls = lists, details or {}, set(fail), status, []

    def get(self, url, headers=None):
        assert headers == {"X-Api-Key": "k"}
        self.urls.append(url)
        request = httpx.Request("GET", url)
        path = url.split("/v3/committee-meeting/")[1].split("?")[0]
        parts = path.split("/")
        if len(parts) == 1:
            congress = int(parts[0])
            if congress not in self.lists:
                return httpx.Response(404, request=request)
            if isinstance(self.lists[congress], int):
                return httpx.Response(self.lists[congress], request=request)
            offset = int(url.split("offset=")[1].split("&")[0])
            entries = self.lists[congress]
            page = entries[offset:offset + cm.PAGE_SIZE]
            more = offset + cm.PAGE_SIZE < len(entries)
            return httpx.Response(200, json={"committeeMeetings": page,
                                             "pagination": {"next": "https://next" if more else None}},
                                  request=request)
        _, chamber, event_id = parts
        if event_id in self.fail:
            return httpx.Response(self.status, request=request)
        doc = self.details.get(event_id) or detail(chamber.title(), event_id, "x")
        return httpx.Response(200, json=doc, request=request)

    def detail_urls(self):
        return [u for u in self.urls if u.split("?")[0].split("/v3/committee-meeting/")[1].count("/") == 2]


@pytest.fixture
def raw(monkeypatch, tmp_path):
    monkeypatch.setenv("CONGRESS_API_KEY", "k")
    monkeypatch.setattr(cm, "RAW_DIR", tmp_path)
    return tmp_path / "committee_meetings"


def test_first_run_fetches_the_backfill_window_and_sets_the_mark(raw):
    client = FakeClient({119: [
        entry("Senate", "338910", "2026-12-01T21:08:41Z"),
        entry("House", "119457", "2026-11-20T10:00:00Z"),
        entry("House", "118000", "2026-09-01T10:00:00Z"),  # before the 30-day backfill
    ]})
    cm.ingest(client, now=NOW)
    assert (raw / "119" / "senate" / "338910.json").exists()
    assert (raw / "119" / "house" / "119457.json").exists()
    assert not (raw / "119" / "house" / "118000.json").exists()
    state = json.loads((raw / "state.json").read_text())
    assert state["119"] == "2026-12-01T21:08:41Z"
    # The next Congress has no list yet: its mark starts at the backfill cutoff.
    assert state["120"] == "2026-11-01T22:00:00Z"


def test_later_runs_stop_at_the_mark_and_skip_unchanged_files(raw):
    raw.mkdir(parents=True)
    (raw / "state.json").write_text(json.dumps({"119": "2026-11-30T00:00:00Z"}))
    saved = raw / "119" / "house" / "119457.json"
    saved.parent.mkdir(parents=True)
    saved.write_text(json.dumps(detail("House", "119457", "2026-12-01T10:00:00Z")))
    client = FakeClient({119: [
        entry("Senate", "338910", "2026-12-01T21:08:41Z"),
        entry("House", "119457", "2026-12-01T10:00:00Z"),  # saved with this update time
        entry("House", "119001", "2026-11-29T10:00:00Z"),  # before the mark
    ]})
    cm.ingest(client, now=NOW)
    assert [u.split("?")[0].rsplit("/", 2)[1:] for u in client.detail_urls()] == [["senate", "338910"]]


def test_a_failed_meeting_keeps_the_mark_so_the_next_run_retries(raw):
    raw.mkdir(parents=True)
    (raw / "state.json").write_text(json.dumps({"119": "2026-11-30T00:00:00Z"}))
    client = FakeClient({119: [
        entry("Senate", "338910", "2026-12-01T21:08:41Z"),
        entry("House", "119457", "2026-12-01T10:00:00Z"),
    ]}, fail={"338910"})
    cm.ingest(client, now=NOW)
    assert (raw / "119" / "house" / "119457.json").exists()
    assert json.loads((raw / "state.json").read_text())["119"] == "2026-11-30T00:00:00Z"


def test_a_meeting_failing_every_run_is_given_up_after_max_tries(raw):
    raw.mkdir(parents=True)
    (raw / "state.json").write_text(json.dumps({"119": "2026-11-30T00:00:00Z", "120": "2026-11-30T00:00:00Z"}))
    entries = [entry("Senate", "338910", "2026-12-01T21:08:41Z"), entry("House", "1", "2026-12-01T10:00:00Z")]
    for run in range(1, cm.MAX_TRIES + 1):
        client = FakeClient({119: entries}, fail={"338910"}, status=404)
        cm.ingest(client, now=NOW)
        state = json.loads((raw / "state.json").read_text())
        if run < cm.MAX_TRIES:
            assert state["119"] == "2026-11-30T00:00:00Z"
            assert state["failures"] == {"119/senate/338910": {"update": "2026-12-01T21:08:41Z", "tries": run}}
    # The last try gives up: the mark moves past the meeting and its failure is dropped.
    assert state == {"119": "2026-12-01T21:08:41Z", "120": "2026-11-30T00:00:00Z"}


def test_a_given_up_meeting_isnt_fetched_again_until_it_is_updated(raw):
    raw.mkdir(parents=True)
    failure = {"119/senate/338910": {"update": "2026-12-01T21:08:41Z", "tries": cm.MAX_TRIES}}
    # The mark held back by something else, so the given-up meeting is still listed.
    (raw / "state.json").write_text(json.dumps({"119": "2026-11-30T00:00:00Z", "failures": failure}))
    client = FakeClient({119: [entry("Senate", "338910", "2026-12-01T21:08:41Z")]})
    cm.ingest(client, now=NOW)
    assert not client.detail_urls()
    client = FakeClient({119: [entry("Senate", "338910", "2026-12-01T23:00:00Z")]})
    (raw / "state.json").write_text(json.dumps({"119": "2026-11-30T00:00:00Z", "failures": failure}))
    cm.ingest(client, now=NOW)
    assert (raw / "119" / "senate" / "338910.json").exists()
    assert "failures" not in json.loads((raw / "state.json").read_text())


def test_server_errors_dont_count_as_tries(raw):
    # An outage over more runs than MAX_TRIES: the meeting is still fetched once the API is back.
    entries = [entry("House", "1", "2026-12-01T10:00:00Z"), entry("House", "2", "2026-12-01T09:00:00Z")]
    for _ in range(cm.MAX_TRIES + 1):
        cm.ingest(FakeClient({119: entries}, fail={"1"}, status=503), now=NOW)
        state = json.loads((raw / "state.json").read_text())
        assert "119" not in state and "failures" not in state
    cm.ingest(FakeClient({119: entries}), now=NOW)
    assert (raw / "119" / "house" / "1.json").exists()


def test_rate_limits_dont_count_as_tries(raw):
    for _ in range(cm.MAX_TRIES + 1):
        cm.ingest(FakeClient({119: [entry("House", "1", "2026-12-01T10:00:00Z")]}, fail={"1"}, status=429), now=NOW)
    state = json.loads((raw / "state.json").read_text())
    assert "119" not in state and "failures" not in state


def test_the_budget_stops_fetching_and_keeps_the_mark(monkeypatch, raw):
    monkeypatch.setattr(cm, "DETAIL_BUDGET", 1)
    client = FakeClient({119: [
        entry("Senate", "2", "2026-12-01T21:00:00Z"),
        entry("Senate", "1", "2026-12-01T20:00:00Z"),
    ]})
    cm.ingest(client, now=NOW)
    assert len(client.detail_urls()) == 1
    assert "119" not in json.loads((raw / "state.json").read_text())


def test_the_run_fails_when_every_meeting_fails(monkeypatch, raw):
    entries = [entry("House", str(n), f"2026-12-01T{20 - n:02d}:00:00Z") for n in range(6)]
    client = FakeClient({119: entries}, fail={str(n) for n in range(6)})
    with pytest.raises(RuntimeError):
        cm.ingest(client, now=NOW)
    assert len(client.detail_urls()) == cm.MAX_FAILURES_IN_A_ROW


def test_a_list_out_of_order_isnt_trusted_and_fails_the_run(raw):
    client = FakeClient({119: [
        entry("House", "1", "2026-11-20T00:00:00Z"),
        entry("House", "2", "2026-12-01T00:00:00Z"),
    ]})
    with pytest.raises(RuntimeError, match="lists failed"):
        cm.ingest(client, now=NOW)
    assert not client.detail_urls()
    assert "119" not in json.loads((raw / "state.json").read_text())


def test_a_failed_list_fails_the_run_when_nothing_was_fetched(raw):
    with pytest.raises(RuntimeError, match="1 lists failed"):
        cm.ingest(FakeClient({119: 403}), now=NOW)


def test_a_failed_list_doesnt_fail_a_run_that_fetched_meetings(raw):
    cm.ingest(FakeClient({119: [entry("House", "1", "2026-12-01T00:00:00Z")], 120: 500}), now=NOW)
    assert (raw / "119" / "house" / "1.json").exists()


def test_a_rate_limited_list_doesnt_fail_the_run(raw):
    cm.ingest(FakeClient({119: 429}), now=NOW)


def test_a_rate_limit_stops_the_run_even_after_another_failure(raw):
    entries = [entry("House", str(n), f"2026-12-01T{20 - n:02d}:00:00Z") for n in range(4)]
    client = FakeClient({119: entries}, fail={"0"}, status=429)
    cm.ingest(client, now=NOW)
    assert len(client.detail_urls()) == 1


def test_saved_meetings_are_compared_by_time_not_text(raw):
    saved = raw / "119" / "house" / "1.json"
    saved.parent.mkdir(parents=True)
    saved.write_text(json.dumps(detail("House", "1", "2026-12-01T10:00:00.000+00:00")))
    client = FakeClient({119: [entry("House", "1", "2026-12-01T10:00:00Z")]})
    cm.ingest(client, now=NOW)
    assert not client.detail_urls()


def test_the_list_is_read_page_by_page_until_there_is_no_next(monkeypatch, raw):
    monkeypatch.setattr(cm, "PAGE_SIZE", 2)
    entries = [entry("House", str(n), f"2026-12-01T{20 - n:02d}:00:00Z") for n in range(5)]
    client = FakeClient({119: entries})
    cm.ingest(client, now=NOW)
    assert len(client.detail_urls()) == 5
    assert json.loads((raw / "state.json").read_text())["119"] == "2026-12-01T20:00:00Z"


def test_a_list_longer_than_the_page_limit_keeps_the_mark(monkeypatch, raw):
    monkeypatch.setattr(cm, "PAGE_SIZE", 1)
    monkeypatch.setattr(cm, "MAX_LIST_PAGES", 2)
    entries = [entry("House", str(n), f"2026-12-01T{20 - n:02d}:00:00Z") for n in range(3)]
    client = FakeClient({119: entries})
    cm.ingest(client, now=NOW)
    assert len(client.detail_urls()) == 2
    assert "119" not in json.loads((raw / "state.json").read_text())


def test_malformed_list_entries_are_skipped(raw):
    client = FakeClient({119: [
        entry("House", "../x", "2026-12-01T00:00:00Z"),
        entry("Joint", "5", "2026-12-01T00:00:00Z"),
        entry("House", "6", "not a time"),
        "not an entry",
    ]})
    cm.ingest(client, now=NOW)
    assert not client.detail_urls()


def test_no_key_skips(monkeypatch, raw):
    monkeypatch.delenv("CONGRESS_API_KEY")
    client = FakeClient({})
    cm.ingest(client, now=NOW)
    assert client.urls == []


def test_stage_parses_a_meeting_and_its_committees(tmp_path):
    path = tmp_path / "119" / "senate" / "338910.json"
    path.parent.mkdir(parents=True)
    path.write_text(json.dumps(detail(
        "Senate", "338910", "2026-12-01T21:08:41Z", congress=119, date="2026-12-01T19:15:00Z",
        type="Closed Hearing", meetingStatus="Scheduled", title="To receive a closed briefing.",
        location={"building": "Hart", "room": "219"},
        committees=[{"systemCode": "sslin00", "name": "Senate Intelligence (Select)"}, {"url": "no code"}],
    )))
    meetings, committees, witnesses, videos = stage.parse_dir(tmp_path)
    assert witnesses == []
    assert videos == []
    assert meetings == [{
        "source_file": "119/senate/338910.json", "congress": "119", "chamber": "Senate", "event_id": "338910",
        "meeting_date": "2026-12-01T19:15:00Z", "meeting_type": "Closed Hearing", "meeting_status": "Scheduled",
        "title": "To receive a closed briefing.", "building": "Hart", "room": "219",
        "update_date": "2026-12-01T21:08:41Z",
    }]
    assert committees == [
        {"chamber": "Senate", "event_id": "338910", "system_code": "sslin00", "name": "Senate Intelligence (Select)"},
        {"chamber": "Senate", "event_id": "338910", "system_code": None, "name": None},
    ]


def test_stage_skips_files_that_arent_their_meeting(tmp_path):
    folder = tmp_path / "119" / "house"
    folder.mkdir(parents=True)
    (folder / "1.json").write_text("not json")
    (folder / "2.json").write_text(json.dumps(detail("House", "3", "x")))
    (folder / "4.json").write_text(json.dumps({"error": "x"}))
    assert stage.parse_dir(tmp_path) == ([], [], [], [])


def test_stage_numbers_a_meetings_witnesses_in_order(tmp_path):
    path = tmp_path / "119" / "house" / "119620.json"
    path.parent.mkdir(parents=True)
    path.write_text(json.dumps(detail("House", "119620", "x", witnesses=[
        {"name": "Ms. A ", "organization": "Org A", "position": "Director"},
        "not a witness",
        {"name": "Mr. B", "organization": None, "position": 7},
    ])))
    _, _, witnesses, _ = stage.parse_dir(tmp_path)
    assert witnesses == [
        {"chamber": "House", "event_id": "119620", "ordinal": 1, "name": "Ms. A", "organization": "Org A",
         "position": "Director"},
        {"chamber": "House", "event_id": "119620", "ordinal": 2, "name": "Mr. B", "organization": None,
         "position": "7"},
    ]


def test_stage_numbers_a_meetings_video_links_in_order(tmp_path):
    path = tmp_path / "119" / "senate" / "338822.json"
    path.parent.mkdir(parents=True)
    path.write_text(json.dumps(detail("Senate", "338822", "x", videos=[
        {"name": "Hearings", "url": "https://www.congress.gov/event/119th-Congress/senate-event/338822"},
        "not a video",
        {"name": "Hearings", "url": " https://www.senate.gov/isvp/?comm=armed&filename=armedA111926 "},
        {"name": "Hearings", "url": ["not text"]},
    ])))
    _, _, _, videos = stage.parse_dir(tmp_path)
    assert videos == [
        {"chamber": "Senate", "event_id": "338822", "ordinal": 1,
         "url": "https://www.congress.gov/event/119th-Congress/senate-event/338822"},
        {"chamber": "Senate", "event_id": "338822", "ordinal": 2,
         "url": "https://www.senate.gov/isvp/?comm=armed&filename=armedA111926"},
        {"chamber": "Senate", "event_id": "338822", "ordinal": 3, "url": None},
    ]


def test_closed_meetings_document_nests_committees():
    meetings = [{"meeting_id": "s-1", "title": "A"}, {"meeting_id": "h-2", "title": "B"}]
    committees = [{"meeting_id": "s-1", "committee_id": "SLIN", "name": "Intelligence"}]
    assert closed_meetings_document(meetings, committees) == [
        {"meeting_id": "s-1", "title": "A", "committees": [{"committee_id": "SLIN", "name": "Intelligence"}]},
        {"meeting_id": "h-2", "title": "B", "committees": []},
    ]


def test_hearings_document_nests_committees_and_witnesses_in_order():
    hearings = [{"meeting_id": "h-1", "title": "A"}, {"meeting_id": "s-2", "title": "B"}]
    committees = [{"meeting_id": "h-1", "committee_id": "HSBA", "name": "Financial Services"}]
    witnesses = [
        {"meeting_id": "h-1", "name": "Ms. A", "organization": "Org", "position": None},
        {"meeting_id": "h-1", "name": "Mr. B", "organization": None, "position": "Chair"},
    ]
    assert hearings_document(hearings, committees, witnesses) == [
        {"meeting_id": "h-1", "title": "A", "committees": [{"committee_id": "HSBA", "name": "Financial Services"}],
         "witnesses": [{"name": "Ms. A", "organization": "Org", "position": None},
                       {"name": "Mr. B", "organization": None, "position": "Chair"}]},
        {"meeting_id": "s-2", "title": "B", "committees": [], "witnesses": []},
    ]


def test_the_missing_list_message_uses_the_right_ordinal(caplog):
    with caplog.at_level("INFO"):
        cm.changed_meetings(FakeClient({}), "k", 121, NOW)
    assert "no list for the 121st Congress yet" in caplog.text
