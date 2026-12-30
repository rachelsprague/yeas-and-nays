"""HTTP client shared by the ingesters: identifies itself and paces requests.
Also the bot's same-host fetch of our own pages."""

import logging
import time

import httpx

log = logging.getLogger(__name__)

USER_AGENT = "yeas-and-nays-data (+https://yeasandnaysdata.com)"
REQUEST_DELAY_SECONDS = 0.25
# senate.gov intermittently answers 403 when throttling; retry those along
# with the usual rate-limit and server errors, backing off each time.
RETRY_STATUSES = {403, 429, 500, 502, 503, 504}
RETRY_BACKOFF_SECONDS = [5, 15, 45, 120]
# A request that times out or loses its connection is retried too, but at most
# TRANSIENT_RETRIES times, since each attempt can take the full timeout. Both
# kinds of retry take the next step of the one backoff schedule, so a request
# gets at most len(RETRY_BACKOFF_SECONDS) retries in all.
TRANSIENT_ERRORS = (httpx.TimeoutException, httpx.NetworkError, httpx.RemoteProtocolError)
TRANSIENT_RETRIES = 2
# The largest file an ingester fetches (the legislators history) is about
# 9 MB; a body past this cap is a fault at the source, not data.
DEFAULT_MAX_BYTES = 64 * 1024 * 1024


class ResponseTooLarge(httpx.HTTPError):
    """A response body went over the caller's max_bytes; the rest was never read."""

    def __init__(self, message: str, *, request: httpx.Request):
        super().__init__(message)
        self.request = request


class Client:
    def __init__(self, delay: float = REQUEST_DELAY_SECONDS, transport: httpx.BaseTransport | None = None,
                 max_bytes: int = DEFAULT_MAX_BYTES):
        self._client = httpx.Client(
            headers={"User-Agent": USER_AGENT},
            timeout=30.0,
            follow_redirects=True,
            transport=transport or httpx.HTTPTransport(retries=3),
        )
        self._delay = delay
        self._max_bytes = max_bytes
        self._last_request = 0.0

    def get(self, url: str, headers: dict | None = None, body_seconds: float | None = None,
            no_retry_statuses: frozenset[int] = frozenset()) -> httpx.Response:
        """GET with pacing and retries.

        A status in no_retry_statuses is returned at once instead of backed
        off, for a probe whose caller handles it. Timeouts and network errors
        are still retried.

        Requests with extra headers (an API key) never follow redirects: httpx
        forwards custom headers to the redirect target, even on another host.
        A redirect on such a request raises instead. A timeout or network error
        that outlasts its retries raises (one of TRANSIENT_ERRORS).

        The body is capped at the client's max_bytes as _read_capped says
        (uncompressed, with a total time limit). Going over raises
        ResponseTooLarge, without a retry. Redirects are followed one hop at a
        time (see _get_once), so a redirect's body is never read at all.
        body_seconds replaces the time limit on reading the body
        (TIMEOUT_SECONDS), for a large file from a slow host.
        """
        transient = 0
        for backoff in [*RETRY_BACKOFF_SECONDS, None]:
            try:
                resp = self._get_once(url, headers, body_seconds)
            except TRANSIENT_ERRORS as e:
                if backoff is None or transient >= TRANSIENT_RETRIES:
                    raise
                transient += 1
                log.warning("%s for %s; retrying in %ds", type(e).__name__, url, backoff)
                time.sleep(backoff)
                continue
            if headers and resp.is_redirect:
                raise httpx.HTTPStatusError(
                    f"HTTP {resp.status_code} redirect for {url}; not following a request with credentials",
                    request=resp.request, response=resp,
                )
            if resp.status_code not in RETRY_STATUSES or backoff is None or resp.status_code in no_retry_statuses:
                return resp
            log.warning("HTTP %d for %s; retrying in %ds", resp.status_code, url, backoff)
            time.sleep(backoff)

    def _get_once(self, url: str, headers: dict | None = None, body_seconds: float | None = None) -> httpx.Response:
        """One paced GET, following redirects by hand (none with extra headers).

        httpx reads the body of each redirect it follows itself, uncapped and
        decoded, so each hop is sent with follow_redirects=False and its
        next_request (httpx's own redirect request) sent in turn. A redirect's
        body is never read; it stays in the history without one. Raises
        httpx.TooManyRedirects past the client's max_redirects, as httpx does.
        """
        wait = self._delay - (time.monotonic() - self._last_request)
        if wait > 0:
            time.sleep(wait)
        sent = {k: v for k, v in (headers or {}).items() if k.lower() != "accept-encoding"}
        sent["Accept-Encoding"] = "identity"
        request = self._client.build_request("GET", url, headers=sent)
        history = []
        try:
            while True:
                resp = self._client.send(request, stream=True, follow_redirects=False)
                try:
                    if not resp.has_redirect_location:
                        return _read_capped(resp, self._max_bytes, history, body_seconds or TIMEOUT_SECONDS)
                    if headers:
                        return _bodiless(resp, history)
                    history.append(_bodiless(resp))
                    request = resp.next_request
                finally:
                    resp.close()
                if len(history) > self._client.max_redirects:
                    raise httpx.TooManyRedirects("Exceeded maximum allowed redirects.", request=request)
        finally:
            self._last_request = time.monotonic()

    def close(self) -> None:
        self._client.close()

    def __enter__(self) -> "Client":
        return self

    def __exit__(self, *exc) -> None:
        self.close()


MAX_REDIRECTS = 5


def get_on_host(url: str, max_bytes: int | None = None, headers: dict | None = None) -> httpx.Response:
    """GET url, following redirects only while each one stays on url's host.

    A redirect to another host, or from https to http, comes back unfollowed
    (its Location names where it pointed), so a lapsed domain's parking page is
    never requested. Checking only the final host would still fetch it, and any
    redirects it chains to. Raises httpx.TooManyRedirects after MAX_REDIRECTS
    hops, and httpx.RemoteProtocolError on a malformed Location, as httpx's own
    redirect handling does.

    With max_bytes, each response is streamed uncompressed and reading stops
    once its body passes max_bytes, raising ResponseTooLarge, as does a
    Content-Length over it before any body is read. A redirect's body is never
    read. See _get_hop for the encoding and time limits.

    `headers` go with every hop; since each hop stays on url's host and
    scheme, they never reach another site.
    """
    host = httpx.URL(url).host
    for _ in range(MAX_REDIRECTS + 1):
        resp = _get_hop(url, max_bytes, headers)
        if not resp.has_redirect_location:
            return resp
        try:
            target = redirect_target(resp)
        except httpx.InvalidURL as exc:
            raise httpx.RemoteProtocolError(f"Malformed redirect Location: {exc}", request=resp.request) from exc
        downgrade = resp.request.url.scheme == "https" and target.scheme != "https"
        if target.host != host or downgrade:
            return resp
        url = str(target)
    raise httpx.TooManyRedirects(f"More than {MAX_REDIRECTS} redirects", request=resp.request)


# Body-framing headers that no longer describe the body _read_capped returns,
# which is read in full (or empty, for a redirect _get_hop returns).
_BODY_HEADERS = {"content-encoding", "content-length", "transfer-encoding"}
TIMEOUT_SECONDS = 30.0


def _get_hop(url: str, max_bytes: int | None, extra: dict | None = None) -> httpx.Response:
    """One request of get_on_host, never following a redirect.
    With max_bytes, the body is read as _read_capped says."""
    headers = {**(extra or {}), "User-Agent": USER_AGENT}
    kwargs = {"timeout": TIMEOUT_SECONDS, "follow_redirects": False}
    if max_bytes is None:
        return httpx.get(url, headers=headers, **kwargs)
    with httpx.stream("GET", url, headers={**headers, "Accept-Encoding": "identity"}, **kwargs) as resp:
        if resp.has_redirect_location:
            return _bodiless(resp)
        return _read_capped(resp, max_bytes)


def _bodiless(resp: httpx.Response, history: list | None = None) -> httpx.Response:
    """A plain copy of a streamed response with an empty body, never read."""
    kept = [(k, v) for k, v in resp.headers.multi_items() if k.lower() not in _BODY_HEADERS]
    return httpx.Response(resp.status_code, headers=kept, content=b"", request=resp.request,
                          history=history or [])


def _read_capped(resp: httpx.Response, max_bytes: int, history: list | None = None,
                 seconds: float = TIMEOUT_SECONDS) -> httpx.Response:
    """Read a streamed response, asked for with Accept-Encoding: identity, into
    a plain response, with at most max_bytes of body read (memory peaks at
    about twice that while the pieces are joined).

    The body is counted as it arrives, undecoded: a compressed body could
    expand far past max_bytes in a single decoded chunk, so one is refused
    (httpx.DecodingError) rather than decoded. A Content-Length over
    max_bytes raises ResponseTooLarge before any body is read, and so does
    a body that passes it. Reading the body also stops after `seconds`
    (TIMEOUT_SECONDS unless the caller says) in all (httpx's own timeout is
    per read, so a slow drip would otherwise never end); the wait for the
    response headers is not counted. history is the redirects that led here.
    """
    deadline = time.monotonic() + seconds
    status = f"HTTP {resp.status_code}"
    encoding = resp.headers.get("content-encoding", "").strip().lower() or "identity"
    if encoding != "identity":
        raise httpx.DecodingError(f"{status} body is {encoding}-encoded; asked for identity", request=resp.request)
    declared = resp.headers.get("content-length", "")
    if declared.isascii() and declared.isdigit() and int(declared) > max_bytes:
        raise ResponseTooLarge(f"{status} Content-Length {declared} is over {max_bytes} bytes", request=resp.request)
    chunks, size = [], 0
    # Identity by the check above, so iter_bytes decodes nothing; unlike
    # iter_raw, it also serves a body a mock transport already loaded.
    for chunk in resp.iter_bytes():
        chunks.append(chunk)
        size += len(chunk)
        if size > max_bytes:
            raise ResponseTooLarge(f"{status} response is over {max_bytes} bytes", request=resp.request)
        if time.monotonic() > deadline:
            raise httpx.ReadTimeout(f"{status} response took over {seconds:g} s", request=resp.request)
    kept = [(k, v) for k, v in resp.headers.multi_items() if k.lower() not in _BODY_HEADERS]
    return httpx.Response(resp.status_code, headers=kept, content=b"".join(chunks),
                          request=resp.request, history=history or [])


def redirect_target(resp: httpx.Response) -> httpx.URL:
    """Where a redirect response points, with a relative Location resolved.
    Safe on a redirect get_on_host returned: it already parsed the Location."""
    return resp.request.url.join(resp.headers["location"])


def write_atomic(path, content: bytes) -> None:
    """Write via a temp file so an interrupted run never leaves a partial file."""
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(path.suffix + ".tmp")
    tmp.write_bytes(content)
    tmp.replace(path)
