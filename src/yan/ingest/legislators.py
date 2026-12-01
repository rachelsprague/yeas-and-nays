"""Download member and committee data from unitedstates/congress-legislators.

Both member files are needed: members who left during the 119th Congress
(resignations, deaths, appointments) move to the historical file. The
social media file lists current members' official accounts. The committee
files list current committees and subcommittees, and each one's members
(only current assignments are published).

Read from the YAML on the project's main branch, where its data is kept, and
saved as JSON. The JSON copies it publishes on GitHub Pages can fall weeks
behind.
"""

import datetime as dt
import json
import logging

import httpx
import yaml

from yan.config import RAW_DIR
from yan.http import Client, write_atomic

log = logging.getLogger(__name__)

BASE_URL = "https://raw.githubusercontent.com/unitedstates/congress-legislators/main"
FILES = [
    "legislators-current", "legislators-historical", "legislators-social-media",
    "committees-current", "committee-membership-current",
]
# Keyed by committee ID rather than a list of entries.
MAPPING_FILES = {"committee-membership-current"}
# Secondary to votes: a failed download or a bad file is logged and the last saved copy
# kept, so it can't stop the rest of the hourly ingest (legislators runs first).
OPTIONAL_FILES = {"committees-current", "committee-membership-current"}


def ingest(client: Client) -> None:
    for name in FILES:
        try:
            resp = client.get(f"{BASE_URL}/{name}.yaml")
            resp.raise_for_status()
            content = to_json(resp.content, name)
        except (httpx.HTTPError, ValueError) as e:
            if name not in OPTIONAL_FILES:
                raise
            log.warning("legislators: %s not saved, keeping the last copy (%s)", name, e)
            continue
        write_atomic(RAW_DIR / "legislators" / f"{name}.json", content)
        log.info("legislators: saved %s (%d bytes)", name, len(content))


def to_json(content: bytes, name: str) -> bytes:
    """A YAML file's entries as JSON; raises when it isn't a list with entries (for the
    files in MAPPING_FILES, a mapping with entries whose values are all lists: an error
    page such as `404: Not Found` reads as a mapping too)."""
    try:
        # The C loader: the Python one takes far longer on the historical file.
        entries = yaml.load(content, Loader=yaml.CSafeLoader)
    except yaml.YAMLError as e:
        raise ValueError(f"legislators: {name} is not valid YAML") from e
    if name in MAPPING_FILES:
        if not isinstance(entries, dict) or not entries or not all(isinstance(v, list) for v in entries.values()):
            raise ValueError(f"legislators: {name} is not a mapping of lists")
    elif not isinstance(entries, list) or not entries:
        raise ValueError(f"legislators: {name} is not a list of entries")
    return json.dumps(entries, ensure_ascii=False, default=_date).encode()


def _date(value) -> str:
    """An unquoted date, which YAML reads as a date rather than text."""
    if isinstance(value, dt.date):
        return value.isoformat()
    raise TypeError(f"legislators: unexpected {type(value).__name__} value")
