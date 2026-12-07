import gzip
from contextlib import contextmanager

import httpx
import pytest

from yan import http
from yan.http import MAX_REDIRECTS, Client, ResponseTooLarge, get_on_host, redirect_target


def redirecting_transport(seen):
    def handler(request):
        seen.append(request)
        if request.url.host == "api.congress.gov":
            return httpx.Response(302, headers={"Location": "https://elsewhere.example/page"})
        return httpx.Response(200, text="ok")

    return httpx.MockTransport(handler)


def test_keyed_request_does_not_follow_redirect():
    seen = []
    with Client(delay=0, transport=redirecting_transport(seen)) as client:
        with pytest.raises(httpx.HTTPStatusError, match="redirect"):
            client.get("https://api.congress.gov/v3/bill", headers={"X-Api-Key": "test-key"})
    assert [r.url.host for r in seen] == ["api.congress.gov"]


def test_unkeyed_request_follows_redirect():
    seen = []
    with Client(delay=0, transport=redirecting_transport(seen)) as client:
        resp = client.get("https://api.congress.gov/v3/bill")
    assert resp.text == "ok"
    assert [r.url.host for r in seen] == ["api.congress.gov", "elsewhere.example"]
    assert "x-api-key" not in seen[1].headers


def flaky_transport(failures, error=httpx.ReadTimeout):
    """Raises `error` for the first `failures` requests, then answers 200."""
    seen = []

    def handler(request):
        seen.append(request)
        if len(seen) <= failures:
            raise error("timed out", request=request)
        return httpx.Response(200, text="ok")

    return httpx.MockTransport(handler), seen


@pytest.mark.parametrize("error", [httpx.ReadTimeout, httpx.ConnectError, httpx.RemoteProtocolError])
def test_a_timeout_or_network_error_is_retried_with_backoff(monkeypatch, error):
    sleeps = []
    monkeypatch.setattr(http.time, "sleep", sleeps.append)
    transport, seen = flaky_transport(http.TRANSIENT_RETRIES, error)
    with Client(delay=0, transport=transport) as client:
        assert client.get("https://api.congress.gov/v3/bill").text == "ok"
    assert len(seen) == http.TRANSIENT_RETRIES + 1
    assert sleeps == http.RETRY_BACKOFF_SECONDS[:http.TRANSIENT_RETRIES]


def test_a_timeout_that_outlasts_its_retries_raises(monkeypatch):
    monkeypatch.setattr(http.time, "sleep", lambda s: None)
    transport, seen = flaky_transport(http.TRANSIENT_RETRIES + 1)
    with Client(delay=0, transport=transport) as client:
        with pytest.raises(httpx.ReadTimeout):
            client.get("https://api.congress.gov/v3/bill")
    assert len(seen) == http.TRANSIENT_RETRIES + 1


def fake_hops(monkeypatch, locations):
    """httpx.get answers a redirect to locations[url] when it has one, else 200.
    Returns the URLs requested."""
    seen = []

    def fake_get(url, **kwargs):
        assert kwargs["follow_redirects"] is False
        seen.append(url)
        location = locations.get(url)
        return httpx.Response(302 if location else 200, headers={"location": location} if location else {},
                              request=httpx.Request("GET", url))

    monkeypatch.setattr(httpx, "get", fake_get)
    return seen


def test_get_on_host_follows_same_host_redirects_one_hop_at_a_time(monkeypatch):
    seen = fake_hops(monkeypatch, {"http://a.test/old": "https://a.test/new", "https://a.test/new": "/newer"})
    resp = get_on_host("http://a.test/old")
    assert resp.status_code == 200
    assert seen == ["http://a.test/old", "https://a.test/new", "https://a.test/newer"]


def test_get_on_host_stops_at_a_redirect_off_the_host(monkeypatch):
    seen = fake_hops(monkeypatch, {"https://a.test/": "https://a.test/moved",
                                   "https://a.test/moved": "https://parked.test/lander"})
    resp = get_on_host("https://a.test/")
    assert resp.has_redirect_location and redirect_target(resp).host == "parked.test"
    assert seen == ["https://a.test/", "https://a.test/moved"]


def test_get_on_host_does_not_follow_https_to_http(monkeypatch):
    seen = fake_hops(monkeypatch, {"https://a.test/": "http://a.test/plain"})
    resp = get_on_host("https://a.test/")
    assert resp.has_redirect_location and redirect_target(resp).scheme == "http"
    assert seen == ["https://a.test/"]


def test_get_on_host_raises_an_http_error_on_a_malformed_location(monkeypatch):
    fake_hops(monkeypatch, {"https://a.test/": "https://a.test:abc/"})
    with pytest.raises(httpx.RemoteProtocolError, match="Malformed redirect"):
        get_on_host("https://a.test/")


def test_get_on_host_gives_up_on_a_redirect_loop(monkeypatch):
    seen = fake_hops(monkeypatch, {"https://a.test/1": "/2", "https://a.test/2": "/1"})
    with pytest.raises(httpx.TooManyRedirects):
        get_on_host("https://a.test/1")
    assert len(seen) == MAX_REDIRECTS + 1


def fake_streams(monkeypatch, responses):
    """httpx.stream answers each URL with responses[url]: (status, headers,
    chunks). Returns the URLs requested and the chunks read so far."""
    seen, read = [], []

    def chunks_of(url):
        for chunk in responses[url][2]:
            read.append(chunk)
            yield chunk

    @contextmanager
    def fake_stream(method, url, **kwargs):
        assert (method, kwargs["follow_redirects"]) == ("GET", False)
        seen.append(url)
        status, headers, _ = responses[url]
        yield httpx.Response(status, headers=headers, content=chunks_of(url), request=httpx.Request("GET", url))

    monkeypatch.setattr(httpx, "stream", fake_stream)
    return seen, read


def test_capped_get_on_host_returns_a_body_within_the_cap(monkeypatch):
    fake_streams(monkeypatch, {"https://a.test/": (200, {"content-type": "application/json"}, [b"{}", b"[]"])})
    resp = get_on_host("https://a.test/", max_bytes=4)
    assert (resp.status_code, resp.content, resp.headers["content-type"]) == (200, b"{}[]", "application/json")


def test_capped_get_on_host_stops_reading_once_past_the_cap(monkeypatch):
    _, read = fake_streams(monkeypatch, {"https://a.test/": (200, {}, [b"x" * 3, b"x" * 3, b"x" * 3, b"x" * 3])})
    with pytest.raises(ResponseTooLarge, match="over 5 bytes"):
        get_on_host("https://a.test/", max_bytes=5)
    assert len(read) == 2  # the chunk that passed the cap is the last one read


def test_capped_get_on_host_refuses_a_large_content_length_before_reading(monkeypatch):
    _, read = fake_streams(monkeypatch, {"https://a.test/": (200, {"content-length": "6"}, [b"x" * 6])})
    with pytest.raises(ResponseTooLarge, match="Content-Length 6"):
        get_on_host("https://a.test/", max_bytes=5)
    assert read == []


# b"\xb2" reads as "²", which isdigit() accepts but int() doesn't.
@pytest.mark.parametrize("declared", ["abc", b"\xb2", "-1", ""])
def test_capped_get_on_host_ignores_a_content_length_that_is_not_a_number(monkeypatch, declared):
    fake_streams(monkeypatch, {"https://a.test/": (200, {"content-length": declared}, [b"x" * 6])})
    with pytest.raises(ResponseTooLarge, match="response is over 5 bytes"):
        get_on_host("https://a.test/", max_bytes=5)


def test_capped_get_on_host_names_the_status_of_an_oversized_error_page(monkeypatch):
    fake_streams(monkeypatch, {"https://a.test/": (503, {}, [b"x" * 6])})
    with pytest.raises(ResponseTooLarge, match="HTTP 503"):
        get_on_host("https://a.test/", max_bytes=5)


def test_capped_get_on_host_asks_for_an_uncompressed_body(monkeypatch):
    sent = []
    real = fake_streams(monkeypatch, {"https://a.test/": (200, {}, [b"{}"])}) and httpx.stream

    def spy(method, url, **kwargs):
        sent.append(kwargs["headers"])
        return real(method, url, **kwargs)

    monkeypatch.setattr(httpx, "stream", spy)
    get_on_host("https://a.test/", max_bytes=5)
    assert sent[0]["Accept-Encoding"] == "identity"


@pytest.mark.parametrize("encoding", ["gzip", "zstd", "br", "deflate"])
def test_capped_get_on_host_refuses_a_compressed_body_without_decoding_it(monkeypatch, encoding):
    # One small compressed chunk can decode to many megabytes at once, past
    # any cap checked after decoding, so a compressed body is never decoded.
    bomb = gzip.compress(b"\0" * 10_000_000)
    _, read = fake_streams(monkeypatch, {"https://a.test/": (200, {"content-encoding": encoding}, [bomb])})
    with pytest.raises(httpx.DecodingError, match=f"{encoding}-encoded"):
        get_on_host("https://a.test/", max_bytes=16_384)
    assert read == []


def test_capped_get_on_host_stops_a_slow_body_after_the_total_timeout(monkeypatch):
    clock = iter(range(0, 1_000, 10))  # each reading of the clock is 10 s later
    monkeypatch.setattr(http.time, "monotonic", lambda: next(clock))
    _, read = fake_streams(monkeypatch, {"https://a.test/": (200, {}, [b"x"] * 10)})
    with pytest.raises(httpx.ReadTimeout, match="over 30 s"):
        get_on_host("https://a.test/", max_bytes=100)
    assert len(read) == 4  # read at 10, 20, 30 s; the one read at 40 s is the last


def test_capped_get_on_host_follows_a_same_host_redirect_to_the_capped_page(monkeypatch):
    seen, _ = fake_streams(monkeypatch, {
        "https://a.test/": (302, {"location": "/new"}, [b"x" * 1_000]),
        "https://a.test/new": (200, {}, [b"{}"]),
    })
    resp = get_on_host("https://a.test/", max_bytes=10)
    assert (resp.status_code, resp.content) == (200, b"{}")
    assert seen == ["https://a.test/", "https://a.test/new"]


def test_capped_get_on_host_never_reads_a_redirects_body(monkeypatch):
    seen, read = fake_streams(monkeypatch, {
        "https://a.test/": (302, {"location": "/new"}, [b"x" * 1_000]),
        "https://a.test/new": (301, {"location": "https://parked.test/", "content-length": "1000"}, [b"x" * 1_000]),
    })
    resp = get_on_host("https://a.test/", max_bytes=10)
    assert resp.status_code == 301 and redirect_target(resp).host == "parked.test"
    assert resp.content == b""
    assert seen == ["https://a.test/", "https://a.test/new"]
    assert read == []
