"""KeepScore's house-ad copy, read at build time (`yan house-ad`).

KeepScore publishes the copy for its house ad, which switches between an
in-season and an off-season version, at HOUSE_AD_URL. The site build runs this
before Jekyll: a file that passes every check replaces
site/_data/house_ad_keepscore.json for that build. On any failure the
committed file, the year-round copy, stays as it is and the build goes on.
"""

import json
import logging
import unicodedata
from pathlib import Path
from urllib.parse import urlsplit

import httpx

from yan.config import REPO_ROOT
from yan.http import get_on_host, write_atomic

log = logging.getLogger(__name__)

HOUSE_AD_URL = "https://keepscorebaseball.com/house-ad.json"
HREF_PREFIX = "https://keepscorebaseball.com/"
DATA_PATH = REPO_ROOT / "site" / "_data" / "house_ad_keepscore.json"
PHASES = {"in_season", "off_season"}
MAX_BYTES = 16_384
# Longest accepted text per field, in characters. The ad's layout fits the
# headline in two lines; the rest are short labels. In the committed file's
# key order, so writing the year-round copy back leaves the file unchanged.
MAX_LENGTHS = {
    "eyebrow": 40,
    "headline": 60,
    "short_headline": 40,
    "cta": 30,
    "href": 200,
    "aria_label": 160,
}


class InvalidCopy(ValueError):
    """The published copy failed a check; the year-round copy is kept."""


def validate(doc) -> dict:
    """The copy to write, with only the known keys, or InvalidCopy."""
    if not isinstance(doc, dict):
        raise InvalidCopy("not a JSON object")
    if not isinstance(doc.get("phase"), str) or doc["phase"] not in PHASES:
        raise InvalidCopy(f"phase is {doc.get('phase')!r}")
    copy = {"phase": doc["phase"]}
    for key, limit in MAX_LENGTHS.items():
        value = doc.get(key)
        if not isinstance(value, str) or not value.strip():
            raise InvalidCopy(f"{key} is missing or blank")
        if value != value.strip() or len(value) > limit:
            raise InvalidCopy(f"{key} has padding or is over {limit} characters")
        if any(unicodedata.category(ch).startswith("C") for ch in value):
            raise InvalidCopy(f"{key} has a control or format character")
        copy[key] = value
    check_href(copy["href"])
    return copy


def check_href(href: str) -> None:
    """The link must be a plain page on KeepScore's own https site: the
    include appends `?utm_...`, so no query or fragment either."""
    parts = urlsplit(href)
    if (
        not href.startswith(HREF_PREFIX)
        or parts.scheme != "https"
        or parts.netloc != "keepscorebaseball.com"
        or parts.query
        or parts.fragment
        or "?" in href
        or "#" in href
        or any(ch.isspace() for ch in href)
    ):
        raise InvalidCopy(f"href {href!r} is not a page on {HREF_PREFIX}")


def fetch() -> dict:
    """The published copy, checked. Raises InvalidCopy or an httpx error
    (ResponseTooLarge, before reading past MAX_BYTES, for a larger body;
    see get_on_host for the other limits)."""
    resp = get_on_host(HOUSE_AD_URL, max_bytes=MAX_BYTES)
    if resp.status_code != 200:
        raise InvalidCopy(f"HTTP {resp.status_code}")
    try:
        doc = json.loads(resp.content)
    except (ValueError, RecursionError) as exc:  # RecursionError: deeply nested arrays
        raise InvalidCopy(f"not JSON: {exc!r}") from exc
    return validate(doc)


def run(path: Path = DATA_PATH) -> bool:
    """Write the published copy to `path`. Whether it was written; on any
    failure, logs a warning and leaves `path` as it was."""
    try:
        copy = fetch()
    except (InvalidCopy, httpx.HTTPError) as exc:
        log.warning("KeepScore house ad: keeping the year-round copy (%s)", exc)
        return False
    except Exception as exc:  # anything unforeseen: the ad never stops the deploy
        log.warning("KeepScore house ad: keeping the year-round copy (unexpected %r)", exc)
        return False
    write_atomic(path, (json.dumps(copy, indent=2, ensure_ascii=False) + "\n").encode())
    log.info("KeepScore house ad: %s copy", copy["phase"])
    return True
