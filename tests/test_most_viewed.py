import json
from contextlib import contextmanager
from pathlib import Path

import httpx
import pytest
import yaml

from yan import most_viewed

SITE_WORKFLOW = Path(__file__).resolve().parent.parent / ".github" / "workflows" / "site.yml"
GITIGNORE = Path(__file__).resolve().parent.parent / ".gitignore"
SITE_ID = "44cd1970-0a63-4dc1-bcb2-3ee6b458d843"
TOKEN = "eyJhbGciOiJIUzI1NiJ9.eyJ3ZWJzaXRlSWQiOiJ4In0.c2lnbmF0dXJl"
SHARE = {"shareId": most_viewed.SHARE_ID, "shareType": 1, "websiteId": SITE_ID, "token": TOKEN, "parameters": {}}
METRICS = [
    {"x": "/votes/119/house/2/379/", "y": 74},
    {"x": "/", "y": 54},
    {"x": "/votes/119/house/2/382/", "y": 27},
    # A mail client's tracked link and an address without the final slash count
    # toward the vote's own page.
    {"x": "/votes/119/house/2/382/1/0100abc/xyz=452", "y": 14},
    {"x": "/votes/119/senate/2/340", "y": 9},
    {"x": "/votes/119/senate/2/340/", "y": 3},
    {"x": "/votes/119/house/2/83/", "y": 9},  # under MIN_VIEWS
    {"x": "/votes/", "y": 32},
    {"x": "/votes/laws/", "y": 40},
    {"x": "/members/M001234/", "y": 80},
]


@pytest.fixture
def data_path(tmp_path):
    return tmp_path / "most_viewed.json"


def serve(monkeypatch, share=SHARE, metrics=METRICS, status=200, error=None):
    """Answer the share and metrics URLs via httpx.stream (get_on_host's
    request for each hop with max_bytes). Returns the (url, headers) asked for."""
    calls = []

    @contextmanager
    def fake_stream(method, url, **kwargs):
        assert (method, kwargs["follow_redirects"]) == ("GET", False)
        calls.append((url, kwargs["headers"]))
        if error:
            raise error
        body = share if "/share/" in url else metrics
        content = body if isinstance(body, bytes) else json.dumps(body).encode()
        yield httpx.Response(status, content=iter([content]), request=httpx.Request("GET", url))

    monkeypatch.setattr(httpx, "stream", fake_stream)
    return calls


def test_writes_vote_pages_with_enough_views_most_first(monkeypatch, data_path):
    calls = serve(monkeypatch)
    assert most_viewed.run(data_path)
    doc = json.loads(data_path.read_text())
    assert doc == {"days": 7, "min_views": 10, "votes": [
        {"path": "/votes/119/house/2/379/", "views": 74},
        {"path": "/votes/119/house/2/382/", "views": 41},
        {"path": "/votes/119/senate/2/340/", "views": 12},
    ]}
    (share_url, share_headers), (metrics_url, metrics_headers) = calls
    assert share_url == f"{most_viewed.GATEWAY}/share/{most_viewed.SHARE_ID}"
    assert "x-umami-share-token" not in share_headers
    assert metrics_url.startswith(f"{most_viewed.GATEWAY}/websites/{SITE_ID}/metrics?startAt=")
    assert "&type=path&limit=" in metrics_url
    assert metrics_headers["x-umami-share-token"] == TOKEN
    assert metrics_headers["User-Agent"].startswith("yeas-and-nays-data")


def test_window_is_the_past_seven_days(monkeypatch):
    calls = serve(monkeypatch)
    most_viewed.fetch(now_ms=1_800_000_000_000)
    url = httpx.URL(calls[1][0])
    assert url.params["endAt"] == "1800000000000"
    assert int(url.params["endAt"]) - int(url.params["startAt"]) == 7 * 86_400_000


def test_ties_go_by_address_and_the_list_is_capped():
    views = {f"/votes/119/house/2/{n}/": 20 for n in range(1, 30)}
    rows = most_viewed.ranked(views)
    assert len(rows) == most_viewed.MAX_VOTES
    assert [r["path"] for r in rows[:3]] == ["/votes/119/house/2/1/", "/votes/119/house/2/10/", "/votes/119/house/2/11/"]


def test_a_week_with_no_vote_page_over_the_minimum_writes_an_empty_list(monkeypatch, data_path):
    serve(monkeypatch, metrics=[{"x": "/votes/119/house/2/1/", "y": 9}, {"x": "/", "y": 500}])
    assert most_viewed.run(data_path)
    assert json.loads(data_path.read_text())["votes"] == []


@pytest.mark.parametrize("share", [
    [],
    {**SHARE, "websiteId": "../../users"},
    {**SHARE, "websiteId": None},
    {**SHARE, "token": "not a jwt"},
    {**SHARE, "token": "a.b.c\r\nX-Other: 1"},
    {**SHARE, "token": "a.b." + "c" * most_viewed.MAX_TOKEN},
    {k: v for k, v in SHARE.items() if k != "token"},
])
def test_a_bad_share_answer_leaves_the_list_out(monkeypatch, data_path, share):
    data_path.write_text("{}")  # an older list is removed, never shown as this week's
    calls = serve(monkeypatch, share=share)
    assert not most_viewed.run(data_path)
    assert not data_path.exists()
    assert len(calls) == 1  # the metrics are never asked for


@pytest.mark.parametrize("metrics", [
    {"data": []},
    [["/votes/119/house/2/1/", 20]],
    [{"x": "/votes/119/house/2/1/", "y": "20"}],
    [{"x": "/votes/119/house/2/1/", "y": True}],
    [{"x": "/votes/119/house/2/1/", "y": -1}],
    [{"x": None, "y": 20}],
    b"<html>",
    b"[" * 100_000,
])
def test_a_bad_metrics_answer_leaves_the_list_out(monkeypatch, data_path, metrics):
    data_path.write_text("{}")
    serve(monkeypatch, metrics=metrics)
    assert not most_viewed.run(data_path)
    assert not data_path.exists()


@pytest.mark.parametrize("kwargs", [
    {"status": 401},
    {"status": 500},
    {"error": httpx.ConnectError("down")},
    {"error": httpx.ReadTimeout("slow")},
    {"error": RuntimeError("unforeseen")},
])
def test_a_failed_request_leaves_the_list_out_and_never_raises(monkeypatch, data_path, kwargs):
    serve(monkeypatch, **kwargs)
    assert not most_viewed.run(data_path)
    assert not data_path.exists()


def test_vote_paths_are_written_as_the_site_writes_them():
    views = most_viewed.vote_views([
        {"x": "/votes/119/house/2/0379/", "y": 5},
        {"x": "/votes/119/house/2/379", "y": 5},
        {"x": "/votes/119/house/2/3790/", "y": 30},
        {"x": "/votes/119/house/2/37901/", "y": 30},  # no such roll number
        {"x": "/votes/119/house/3/1/", "y": 30},  # no third session
        {"x": "/votes/119/joint/2/1/", "y": 30},
        {"x": "/x/votes/119/house/2/1/", "y": 30},
        {"x": "/votes/119/house/2/1x/", "y": 30},
    ])
    assert views == {"/votes/119/house/2/379/": 10, "/votes/119/house/2/3790/": 30}


def test_the_site_build_runs_it_before_jekyll_and_never_commits_the_file():
    steps = yaml.safe_load(SITE_WORKFLOW.read_text())["jobs"]["build"]["steps"]
    names = [s.get("name") for s in steps]
    step = steps[names.index("Most viewed votes")]
    assert step["run"] == "uv run yan most-viewed"
    assert names.index("Most viewed votes") < names.index("Build")
    assert "continue-on-error" not in step  # run() itself never fails
    assert "site/_data/most_viewed.json" in GITIGNORE.read_text().splitlines()
