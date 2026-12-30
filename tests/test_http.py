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


def _status_transport(status):
    seen = []

    def handler(request):
        seen.append(request)
        return httpx.Response(status)

    return httpx.MockTransport(handler), seen


def test_a_status_in_no_retry_statuses_is_returned_without_backing_off(monkeypatch):
    monkeypatch.setattr(http.time, "sleep", lambda s: pytest.fail("must not back off"))
    transport, seen = _status_transport(500)
    with Client(delay=0, transport=transport) as client:
        resp = client.get("https://clerk.house.gov/evs/2025/roll999.xml", no_retry_statuses=frozenset({500}))
    assert resp.status_code == 500
    assert len(seen) == 1


@pytest.mark.parametrize("status", [429, 403, 503])
def test_other_retryable_statuses_still_back_off_when_only_500_is_exempt(monkeypatch, status):
    sleeps = []
    monkeypatch.setattr(http.time, "sleep", sleeps.append)
    transport, seen = _status_transport(status)
    with Client(delay=0, transport=transport) as client:
        resp = client.get("https://clerk.house.gov/evs/2025/roll999.xml", no_retry_statuses=frozenset({500}))
    assert resp.status_code == status
    assert sleeps == http.RETRY_BACKOFF_SECONDS
    assert len(seen) == len(http.RETRY_BACKOFF_SECONDS) + 1


def test_a_server_error_backs_off_by_default(monkeypatch):
    sleeps = []
    monkeypatch.setattr(http.time, "sleep", sleeps.append)
    transport, _ = _status_transport(500)
    with Client(delay=0, transport=transport) as client:
        assert client.get("https://clerk.house.gov/evs/2025/roll999.xml").status_code == 500
    assert sleeps == http.RETRY_BACKOFF_SECONDS


def test_a_timeout_that_outlasts_its_retries_raises(monkeypatch):
    monkeypatch.setattr(http.time, "sleep", lambda s: None)
    transport, seen = flaky_transport(http.TRANSIENT_RETRIES + 1)
    with Client(delay=0, transport=transport) as client:
        with pytest.raises(httpx.ReadTimeout):
            client.get("https://api.congress.gov/v3/bill")
    assert len(seen) == http.TRANSIENT_RETRIES + 1


def chunked_transport(chunks, headers=None, status=200):
    """Answers every request with a body streamed in `chunks`; returns the
    transport, the requests seen, and the chunks read so far."""
    seen, read = [], []

    def body():
        for chunk in chunks:
            read.append(chunk)
            yield chunk

    def handler(request):
        seen.append(request)
        return httpx.Response(status, headers=headers or {}, content=body())

    return httpx.MockTransport(handler), seen, read


def test_client_returns_a_body_within_its_cap():
    transport, _, _ = chunked_transport([b"<a/>", b"<b/>"], {"content-type": "text/xml; charset=utf-8"})
    with Client(delay=0, transport=transport, max_bytes=8) as client:
        resp = client.get("https://clerk.house.gov/evs/2026/roll001.xml")
    assert resp.status_code == 200
    assert resp.text == "<a/><b/>"
    assert resp.headers["content-type"] == "text/xml; charset=utf-8"
    assert str(resp.url) == "https://clerk.house.gov/evs/2026/roll001.xml"


def test_client_stops_reading_once_past_its_cap_and_does_not_retry(monkeypatch):
    monkeypatch.setattr(http.time, "sleep", lambda s: pytest.fail("retried an oversized response"))
    transport, seen, read = chunked_transport([b"12345", b"67890", b"never read"])
    with Client(delay=0, transport=transport, max_bytes=8) as client:
        with pytest.raises(ResponseTooLarge, match="HTTP 200 response is over 8 bytes"):
            client.get("https://clerk.house.gov/big")
    assert read == [b"12345", b"67890"]
    assert len(seen) == 1


def test_client_refuses_a_large_content_length_before_reading():
    transport, _, read = chunked_transport([b"x"], {"content-length": "9"})
    with Client(delay=0, transport=transport, max_bytes=8) as client:
        with pytest.raises(ResponseTooLarge, match="Content-Length 9"):
            client.get("https://clerk.house.gov/big")
    assert read == []


def test_client_accepts_a_body_of_exactly_its_cap():
    transport, _, _ = chunked_transport([b"1234", b"5678"], {"content-length": "8"})
    with Client(delay=0, transport=transport, max_bytes=8) as client:
        assert client.get("https://clerk.house.gov/roll").content == b"12345678"


@pytest.mark.parametrize("declared", ["", "abc", "-1"])
def test_client_ignores_a_content_length_that_is_not_a_number(declared):
    transport, _, _ = chunked_transport([b"ok"], {"content-length": declared} if declared else {})
    with Client(delay=0, transport=transport, max_bytes=8) as client:
        assert client.get("https://clerk.house.gov/roll").content == b"ok"


def test_client_asks_for_an_uncompressed_body_and_keeps_the_callers_headers():
    transport, seen, _ = chunked_transport([b"{}"])
    with Client(delay=0, transport=transport) as client:
        client.get("https://api.congress.gov/v3/bill", headers={"X-Api-Key": "test-key", "accept-encoding": "gzip"})
    assert seen[0].headers.get_list("accept-encoding") == ["identity"]
    assert seen[0].headers["x-api-key"] == "test-key"


@pytest.mark.parametrize("encoding", ["", " ", "Identity"])
def test_client_reads_an_empty_or_identity_content_encoding_as_uncompressed(encoding):
    transport, _, _ = chunked_transport([b"ok"], {"content-encoding": encoding})
    with Client(delay=0, transport=transport) as client:
        assert client.get("https://clerk.house.gov/roll").content == b"ok"


@pytest.mark.parametrize("encoding", ["gzip", "zstd", "deflate"])
def test_client_refuses_a_compressed_body_without_decoding_it(encoding):
    transport, _, _ = chunked_transport([gzip.compress(b"x" * 100)], {"content-encoding": encoding})
    with Client(delay=0, transport=transport) as client:
        with pytest.raises(httpx.DecodingError, match=f"{encoding}-encoded"):
            client.get("https://clerk.house.gov/packed")


def test_client_stops_a_slow_body_after_the_total_timeout_not_counting_the_header_wait(monkeypatch):
    # Clock readings: pacing check, body starts (headers took 25 s), after
    # each chunk, then the finally. The limit runs 30 s from 25 s, to 55 s.
    clock = iter([0.0, 25.0, 50.0, 56.0, 56.0])
    monkeypatch.setattr(http.time, "monotonic", lambda: next(clock))
    transport, _, read = chunked_transport([b"a", b"b", b"never read"])
    with Client(delay=0, transport=transport) as client:
        with pytest.raises(httpx.ReadTimeout, match="over 30 s"):
            client._get_once("https://clerk.house.gov/slow")
    assert read == [b"a", b"b"]


def test_client_body_seconds_replaces_the_total_timeout_for_one_request(monkeypatch):
    # As above, but with 300 s: the chunks at 50 s and 56 s are within it, one at 326 s isn't.
    clock = iter([0.0, 25.0, 50.0, 56.0, 326.0, 326.0])
    monkeypatch.setattr(http.time, "monotonic", lambda: next(clock))
    transport, _, read = chunked_transport([b"a", b"b", b"c", b"never read"])
    with Client(delay=0, transport=transport) as client:
        with pytest.raises(httpx.ReadTimeout, match="over 300 s"):
            client._get_once("https://www.govinfo.gov/bulk.zip", body_seconds=300)
    assert read == [b"a", b"b", b"c"]


def test_client_get_passes_body_seconds_on(monkeypatch):
    clock = iter([0.0, 0.0, 100.0, 100.0])
    monkeypatch.setattr(http.time, "monotonic", lambda: next(clock))
    transport, _, _ = chunked_transport([b"zip"])
    with Client(delay=0, transport=transport) as client:
        assert client.get("https://www.govinfo.gov/bulk.zip", body_seconds=300).content == b"zip"


def test_client_attaches_the_request_to_an_oversized_error():
    transport, _, _ = chunked_transport([b"x" * 9])
    with Client(delay=0, transport=transport, max_bytes=8) as client:
        with pytest.raises(ResponseTooLarge) as caught:
            client.get("https://clerk.house.gov/big")
    assert str(caught.value.request.url) == "https://clerk.house.gov/big"


def test_client_keeps_redirect_history_and_raise_for_status():
    def handler(request):
        if request.url.path == "/old":
            return httpx.Response(301, headers={"Location": "/new"})
        return httpx.Response(404, content=b"gone")

    with Client(delay=0, transport=httpx.MockTransport(handler)) as client:
        resp = client.get("https://clerk.house.gov/old")
    assert str(resp.url) == "https://clerk.house.gov/new"
    assert [r.status_code for r in resp.history] == [301]
    with pytest.raises(httpx.HTTPStatusError):
        resp.raise_for_status()


def test_client_never_reads_the_body_of_a_redirect_it_follows():
    # Over the cap and compressed: either would raise if the body were read.
    read = []

    def body():
        read.append("redirect body")
        yield gzip.compress(b"x" * 100)

    def handler(request):
        if request.url.path == "/old":
            return httpx.Response(302, headers={"Location": "/new", "Content-Encoding": "gzip"}, content=body())
        return httpx.Response(200, content=b"ok")

    with Client(delay=0, transport=httpx.MockTransport(handler), max_bytes=8) as client:
        resp = client.get("https://clerk.house.gov/old")
    assert resp.content == b"ok" and read == []
    assert resp.history[0].content == b"" and "content-encoding" not in resp.history[0].headers


def test_keyed_request_raises_on_a_redirect_without_reading_its_body():
    read = []

    def body():
        read.append("redirect body")
        yield b"x" * 100

    def handler(request):
        return httpx.Response(302, headers={"Location": "https://elsewhere.example/"}, content=body())

    with Client(delay=0, transport=httpx.MockTransport(handler), max_bytes=8) as client:
        with pytest.raises(httpx.HTTPStatusError, match="not following"):
            client.get("https://api.congress.gov/v3/bill", headers={"X-Api-Key": "test-key"})
    assert read == []


def test_client_follows_a_redirect_chain_and_keeps_every_hop():
    seen = []

    def handler(request):
        seen.append(request)
        hops = {"/a": "/b", "/b": "https://www.clerk.house.gov/c"}
        if request.url.path in hops:
            return httpx.Response(301, headers={"Location": hops[request.url.path]})
        return httpx.Response(200, content=b"ok")

    with Client(delay=0, transport=httpx.MockTransport(handler)) as client:
        resp = client.get("https://clerk.house.gov/a")
    assert str(resp.url) == "https://www.clerk.house.gov/c"
    assert [str(r.url) for r in resp.history] == ["https://clerk.house.gov/a", "https://clerk.house.gov/b"]
    # Every hop, the cross-host one too, keeps the client's identity and an
    # uncompressed body, which the size cap relies on.
    for request in seen:
        assert request.headers["user-agent"] == http.USER_AGENT
        assert request.headers.get_list("accept-encoding") == ["identity"]


def test_client_retries_a_redirect_chain_that_ends_in_a_retryable_status(monkeypatch):
    sleeps = []
    monkeypatch.setattr(http.time, "sleep", sleeps.append)
    seen = []

    def handler(request):
        seen.append(request.url.path)
        if request.url.path == "/old":
            return httpx.Response(302, headers={"Location": "/new"})
        return httpx.Response(503 if seen.count("/new") == 1 else 200, content=b"ok")

    with Client(delay=0, transport=httpx.MockTransport(handler)) as client:
        resp = client.get("https://clerk.house.gov/old")
    assert resp.status_code == 200 and [r.status_code for r in resp.history] == [302]
    assert seen == ["/old", "/new", "/old", "/new"]
    assert sleeps == http.RETRY_BACKOFF_SECONDS[:1]


def test_client_gives_up_on_a_redirect_loop():
    seen = []

    def handler(request):
        seen.append(request)
        return httpx.Response(302, headers={"Location": "/loop"})

    with Client(delay=0, transport=httpx.MockTransport(handler)) as client:
        with pytest.raises(httpx.TooManyRedirects):
            client.get("https://clerk.house.gov/loop")
    assert len(seen) == client._client.max_redirects + 1


def test_client_cap_defaults_to_default_max_bytes():
    transport, _, _ = chunked_transport([b""], {"content-length": str(http.DEFAULT_MAX_BYTES + 1)})
    with Client(delay=0, transport=transport) as client:
        with pytest.raises(ResponseTooLarge):
            client.get("https://clerk.house.gov/big")


def test_client_names_the_status_of_an_oversized_error_page(monkeypatch):
    monkeypatch.setattr(http.time, "sleep", lambda s: None)
    transport, _, _ = chunked_transport([b"x" * 9], status=503)
    with Client(delay=0, transport=transport, max_bytes=8) as client:
        with pytest.raises(ResponseTooLarge, match="HTTP 503"):
            client.get("https://clerk.house.gov/down")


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


def test_get_on_host_sends_extra_headers_on_same_host_hops_only(monkeypatch):
    sent = []

    def fake_get(url, **kwargs):
        sent.append((url, kwargs["headers"].get("x-token"), kwargs["headers"]["User-Agent"]))
        location = {"https://a.test/": "/moved", "https://a.test/moved": "https://b.test/elsewhere"}.get(url)
        return httpx.Response(302 if location else 200, headers={"location": location} if location else {},
                              request=httpx.Request("GET", url))

    monkeypatch.setattr(httpx, "get", fake_get)
    resp = get_on_host("https://a.test/", headers={"x-token": "t", "User-Agent": "other"})
    # The redirect to b.test comes back unfollowed, so the token never goes there.
    assert redirect_target(resp).host == "b.test"
    assert sent == [("https://a.test/", "t", http.USER_AGENT), ("https://a.test/moved", "t", http.USER_AGENT)]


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
