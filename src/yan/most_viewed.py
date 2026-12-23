"""The most viewed vote pages of the past week, read at build time (`yan most-viewed`).

The site counts page views with Umami Cloud (see /privacy/), and its dashboard
has a public share link, SHARE_URL. The site build runs this before Jekyll: it
reads the page views per address over the last WINDOW_DAYS days through the
share link, the same two requests the shared dashboard makes, adds up the views
of each vote page, and writes the vote pages with at least MIN_VIEWS views,
most viewed first, to site/_data/most_viewed.json. The home page lists them
(site/index.html). The file is never committed.

The share link's requests are the dashboard's own, not Umami's documented API,
so they may change without notice. On any failure the file is removed, the home
page leaves the list out, and the build goes on.
"""

import json
import logging
import re
import time
from pathlib import Path

import httpx

from yan.config import REPO_ROOT
from yan.http import get_on_host, write_atomic

log = logging.getLogger(__name__)

SHARE_ID = "1gKo8khw51hGTUy1"
SHARE_URL = f"https://cloud.umami.is/analytics/us/share/{SHARE_ID}"
GATEWAY = "https://gateway-us.umami.is/api"
DATA_PATH = REPO_ROOT / "site" / "_data" / "most_viewed.json"
WINDOW_DAYS = 7
MIN_VIEWS = 10
# Votes written to the file; the home page shows the first five that match the
# chamber tab, so a few more than five let each tab fill its list.
MAX_VOTES = 15
# Addresses asked for per request. A week has had a few hundred.
PATH_LIMIT = 5000
MAX_BYTES = 2 * 1024 * 1024

UUID = re.compile(r"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}")
# A share token is a JWT: three base64url parts.
TOKEN = re.compile(r"[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+")
MAX_TOKEN = 4096
# A vote page's address, as the site writes it (yan_data.rb: /votes/{congress}/
# {chamber}/{session}/{roll}/). Umami records some addresses with more after
# the roll number (a mail client's link tracking, say), and some without the
# final slash; both count toward the vote's own page.
VOTE_PATH = re.compile(r"/votes/(\d{2,3})/(house|senate)/([12])/(\d{1,4})(?:/|$)")


class InvalidData(ValueError):
    """A response failed a check; the list is left out."""


def _get_json(url: str, headers: dict | None = None):
    resp = get_on_host(url, max_bytes=MAX_BYTES, headers=headers)
    if resp.status_code != 200:
        raise InvalidData(f"HTTP {resp.status_code} from {httpx.URL(url).path}")
    try:
        return json.loads(resp.content)
    except (ValueError, RecursionError) as exc:  # RecursionError: deeply nested arrays
        raise InvalidData(f"not JSON: {exc!r}") from exc


def share_auth(doc) -> tuple[str, dict]:
    """The website ID and the headers for its data, from the share link's answer."""
    if not isinstance(doc, dict):
        raise InvalidData("share: not a JSON object")
    site, token = doc.get("websiteId"), doc.get("token")
    if not isinstance(site, str) or not UUID.fullmatch(site):
        raise InvalidData("share: websiteId is not a UUID")
    if not isinstance(token, str) or len(token) > MAX_TOKEN or not TOKEN.fullmatch(token):
        raise InvalidData("share: token is not a JWT")
    return site, {"x-umami-share-token": token, "x-umami-share-context": "1", "Accept": "application/json"}


def vote_views(rows) -> dict[str, int]:
    """Views per vote page ({ "/votes/119/house/2/379/" => 74 }) from the
    metrics answer, a list of { "x": address, "y": views }."""
    if not isinstance(rows, list):
        raise InvalidData("metrics: not a list")
    views: dict[str, int] = {}
    for row in rows:
        if not isinstance(row, dict):
            raise InvalidData("metrics: a row is not an object")
        path, n = row.get("x"), row.get("y")
        if not isinstance(path, str) or type(n) is not int or n < 0:
            raise InvalidData("metrics: a row has no address or view count")
        m = VOTE_PATH.match(path)
        if m:
            congress, chamber, session, roll = m.groups()
            key = f"/votes/{int(congress)}/{chamber}/{int(session)}/{int(roll)}/"
            views[key] = views.get(key, 0) + n
    return views


def ranked(views: dict[str, int]) -> list[dict]:
    """Vote pages with at least MIN_VIEWS views, most first (ties by address), at most MAX_VOTES."""
    rows = sorted(((n, p) for p, n in views.items() if n >= MIN_VIEWS), key=lambda r: (-r[0], r[1]))
    return [{"path": p, "views": n} for n, p in rows[:MAX_VOTES]]


def fetch(now_ms: int | None = None) -> list[dict]:
    """The ranked vote pages. Raises InvalidData or an httpx error."""
    site, headers = share_auth(_get_json(f"{GATEWAY}/share/{SHARE_ID}"))
    end = now_ms if now_ms is not None else int(time.time() * 1000)
    start = end - WINDOW_DAYS * 86_400_000
    url = f"{GATEWAY}/websites/{site}/metrics?startAt={start}&endAt={end}&type=path&limit={PATH_LIMIT}"
    return ranked(vote_views(_get_json(url, headers)))


def run(path: Path = DATA_PATH) -> bool:
    """Write the ranked vote pages to `path`. Whether it was written; on any
    failure, logs a warning and removes `path`, so the home page leaves the
    list out rather than show an old one."""
    try:
        votes = fetch()
    except (InvalidData, httpx.HTTPError) as exc:
        log.warning("Most viewed votes: leaving the list out (%s)", exc)
        path.unlink(missing_ok=True)
        return False
    except Exception as exc:  # anything unforeseen: the list never stops the deploy
        log.warning("Most viewed votes: leaving the list out (unexpected %r)", exc)
        path.unlink(missing_ok=True)
        return False
    doc = {"days": WINDOW_DAYS, "min_views": MIN_VIEWS, "votes": votes}
    write_atomic(path, (json.dumps(doc, indent=2) + "\n").encode())
    log.info("Most viewed votes: %d with %d or more views in %d days", len(votes), MIN_VIEWS, WINDOW_DAYS)
    return True
