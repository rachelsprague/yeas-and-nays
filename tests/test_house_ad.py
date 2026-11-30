import json
from contextlib import contextmanager
from pathlib import Path

import httpx
import pytest
import yaml

from yan import house_ad

YEAR_ROUND = house_ad.DATA_PATH.read_text()
SITE_WORKFLOW = Path(__file__).resolve().parent.parent / ".github" / "workflows" / "site.yml"

IN_SEASON = {
    "phase": "in_season",
    "eyebrow": "WPBL · LIVE",
    "headline": "WPBL games, scored live, pitch by pitch.",
    "short_headline": "Every WPBL game, pitch by pitch.",
    "cta": "See today's games →",
    "href": "https://keepscorebaseball.com/schedule",
    "aria_label": "KeepScore: WPBL games, scored live, pitch by pitch. See today's games.",
}


@pytest.fixture
def data_path(tmp_path):
    path = tmp_path / "house_ad_keepscore.json"
    path.write_text(YEAR_ROUND)
    return path


def serve(monkeypatch, status=200, body=None, headers=None, error=None):
    """Answer the house-ad URL with this response (or raise `error`), via
    httpx.stream, which get_on_host calls for each hop when given max_bytes."""
    calls = []

    @contextmanager
    def fake_stream(method, url, **kwargs):
        assert (method, kwargs["follow_redirects"]) == ("GET", False)
        calls.append(url)
        if error:
            raise error
        content = body if isinstance(body, bytes) else json.dumps(body).encode()
        yield httpx.Response(status, content=iter([content]), headers=headers or {},
                             request=httpx.Request("GET", url))

    monkeypatch.setattr(httpx, "stream", fake_stream)
    return calls


def test_committed_copy_is_the_year_round_copy_and_passes_the_checks():
    copy = json.loads(YEAR_ROUND)
    assert copy["phase"] == "off_season"
    assert house_ad.validate(copy) == copy


def test_published_copy_replaces_the_year_round_copy(monkeypatch, data_path):
    calls = serve(monkeypatch, body={**IN_SEASON, "extra": "<script>"})
    assert house_ad.run(data_path)
    assert calls == [house_ad.HOUSE_AD_URL]
    # Only the known keys, in the committed file's format.
    assert json.loads(data_path.read_text()) == IN_SEASON
    text = data_path.read_text()
    assert '\n  "cta": "See today\'s games →",\n' in text
    assert text.endswith("\n}\n")


def test_publishing_the_year_round_copy_leaves_the_committed_file_unchanged(monkeypatch, data_path):
    serve(monkeypatch, body=json.loads(YEAR_ROUND))
    assert house_ad.run(data_path)
    assert data_path.read_text() == YEAR_ROUND


@pytest.mark.parametrize("href", [
    "https://keepscorebaseball.com.example.test/schedule",
    "https://example.test/https://keepscorebaseball.com/",
    "http://keepscorebaseball.com/schedule",
    "https://keepscorebaseball.com:8443/schedule",
    "https://user@keepscorebaseball.com/schedule",
    "https://keepscorebaseball.com/schedule?utm_source=x",
    "https://keepscorebaseball.com/schedule#today",
    "https://keepscorebaseball.com/sched ule",
    "javascript:alert(1)//https://keepscorebaseball.com/",
    "//keepscorebaseball.com/schedule",
])
def test_a_link_off_keepscores_own_pages_keeps_the_year_round_copy(monkeypatch, data_path, href):
    serve(monkeypatch, body={**IN_SEASON, "href": href})
    assert not house_ad.run(data_path)
    assert data_path.read_text() == YEAR_ROUND


@pytest.mark.parametrize("change", [
    {"phase": "preseason"},
    {"phase": None},
    {"phase": []},
    {"phase": {}},
    {"headline": None},
    {"headline": ""},
    {"headline": "   "},
    {"headline": 7},
    {"cta": ["See"]},
    {"eyebrow": " WPBL"},
    {"headline": "x" * 61},
    {"aria_label": "x" * 161},
    {"cta": "See‮today"},
    {"headline": "Line\nbreak"},
])
def test_bad_copy_keeps_the_year_round_copy(monkeypatch, data_path, change):
    serve(monkeypatch, body={**IN_SEASON, **change})
    assert not house_ad.run(data_path)
    assert data_path.read_text() == YEAR_ROUND


@pytest.mark.parametrize("key", sorted(house_ad.MAX_LENGTHS))
def test_a_missing_field_keeps_the_year_round_copy(monkeypatch, data_path, key):
    serve(monkeypatch, body={k: v for k, v in IN_SEASON.items() if k != key})
    assert not house_ad.run(data_path)
    assert data_path.read_text() == YEAR_ROUND


@pytest.mark.parametrize("response", [
    {"body": b"<html>Not found</html>", "status": 404},
    {"body": IN_SEASON, "status": 500},
    {"body": b"<html>maintenance</html>"},
    {"body": b""},
    {"body": [IN_SEASON]},
    {"body": b"[" * 10_000 + b"]" * 10_000},
    {"body": b"{" + b" " * house_ad.MAX_BYTES + b"}"},
    {"body": b"", "status": 302, "headers": {"location": "https://parked.example.test/"}},
    {"body": b"", "status": 301, "headers": {"location": "http://keepscorebaseball.com/house-ad.json"}},
    {"error": httpx.ConnectError("down")},
    {"error": httpx.ReadTimeout("slow")},
])
def test_a_failed_fetch_keeps_the_year_round_copy(monkeypatch, data_path, caplog, response):
    calls = serve(monkeypatch, **response)
    assert not house_ad.run(data_path)
    assert data_path.read_text() == YEAR_ROUND
    assert "keeping the year-round copy" in caplog.text
    # A redirect off the host (or to http) is never followed.
    assert calls == [house_ad.HOUSE_AD_URL]


def test_an_unexpected_error_keeps_the_year_round_copy(monkeypatch, data_path, caplog):
    def broken():
        raise RuntimeError("surprise")

    monkeypatch.setattr(house_ad, "fetch", broken)
    assert not house_ad.run(data_path)
    assert data_path.read_text() == YEAR_ROUND
    assert "unexpected RuntimeError('surprise')" in caplog.text


def test_cli_runs_the_house_ad_fetch(monkeypatch):
    from yan import cli

    calls = []
    monkeypatch.setattr(house_ad, "run", lambda: calls.append(True))
    cli.main(["house-ad"])
    assert calls == [True]


def test_site_build_reads_the_copy_before_jekyll_and_never_stops_for_it():
    steps = yaml.safe_load(SITE_WORKFLOW.read_text())["jobs"]["build"]["steps"]
    names = [s.get("name") for s in steps]
    step = steps[names.index("House ad copy")]
    assert step["run"] == "uv run yan house-ad"
    assert names.index("House ad copy") < names.index("Build")
    assert "continue-on-error" not in step  # run() itself never fails
