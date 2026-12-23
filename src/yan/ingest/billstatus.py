"""Download every bill and resolution's status from GovInfo's BILLSTATUS bulk data, for
the bill funnel (how many measures each Congress reached each step toward law), the
date each member signed on to the bills they cosponsored, and how many measures were
introduced in each policy area.

The Government Publishing Office publishes one XML file per measure, the same data as
Congress.gov, bundled into a zip per Congress and measure type, from the 108th Congress
(2003) on: https://www.govinfo.gov/bulkdata/BILLSTATUS. A zip is up to about 36 MB, and
a Congress's XML about 270 MB, too much to keep in the hourly run's raw cache. So this
step reads each zip as it arrives and keeps only what those need, gzipped, in
data/raw/billstatus/{congress}/{type}.json.gz: each measure's number, introduced date
and Library of Congress actions (source system 9, whose action codes mark milestones),
and, for the Congresses on the site, its cosponsors with the date each signed on and its
policy area (assigned by the Congressional Research Service; null until it is).

The Congress in session, and one that ended less than REFRESH_AFTER_END ago, is
refetched once its files are REFETCH_AFTER old, or right away if they were saved without
cosponsors or policy areas (before those were kept). Older Congresses don't change, so their
files are fetched once, newest Congress first, at most one Congress a run; the backfill
to FIRST_CONGRESS takes about a dozen runs. A Congress whose zip isn't published yet
(a new Congress, before its first measure of that type) is saved as empty, and checked
again daily (EMPTY_REFETCH_AFTER). A 404 for a zip that was saved with measures is a
failure, not an empty list. A run stops starting downloads after RUN_SECONDS; the rest
wait for the next run.

This data is secondary to votes, so a failed download or a zip that fails the checks
is logged as an error and leaves that file's saved copy in place; the other files are
still fetched. After any failure the step waits RETRY_AFTER (the time is kept in the
`failed` file) rather than downloading the zips every hour.
"""

import datetime as dt
import gzip
import io
import json
import logging
import re
import time
import zipfile
import zlib
from pathlib import Path

import defusedxml.ElementTree as ET
import httpx

from yan.config import CONGRESS, CONGRESSES, RAW_DIR, REFRESH_AFTER_END
from yan.http import Client, write_atomic
from yan.ingest.floor import ordinal

log = logging.getLogger(__name__)

ZIP_URL = "https://www.govinfo.gov/bulkdata/BILLSTATUS/{congress}/{bill_type}/BILLSTATUS-{congress}-{bill_type}.zip"
# GovInfo's BILLSTATUS collection starts with the 108th Congress.
FIRST_CONGRESS = 108
BILL_TYPES = ["hr", "s", "hjres", "sjres", "hconres", "sconres", "hres", "sres"]
REFETCH_AFTER = dt.timedelta(days=7)
EMPTY_REFETCH_AFTER = dt.timedelta(days=1)
RETRY_AFTER = dt.timedelta(days=1)
# The largest zip (118th Congress, H.R.) is about 170 MB unzipped in about 10,600 files,
# its largest file well under 1 MB; far past any of these is a fault at the source.
MAX_UNZIPPED_BYTES = 1024 * 1024 * 1024
MAX_FILE_BYTES = 16 * 1024 * 1024
MAX_FILES = 30_000
# GovInfo sends a bulk zip at about 1 MB/s, so the largest takes about 35 s, past the
# client's usual limit on reading a body.
ZIP_SECONDS = 300
# A run's first two Congresses take about 2 minutes; this keeps a slow host from
# holding the hourly job much longer.
RUN_SECONDS = 20 * 60
DIR = RAW_DIR / "billstatus"
# Errors a download or a damaged zip can raise; any other is a bug and stops the run.
FETCH_ERRORS = (httpx.HTTPError, ValueError, zipfile.BadZipFile, ET.ParseError)


def ingest(client: Client, today: dt.date | None = None) -> None:
    today = today or dt.date.today()
    failed = DIR / "failed"
    if newer_than(failed, RETRY_AFTER):
        return
    deadline = time.monotonic() + RUN_SECONDS
    any_failed = False
    for congress, bill_type in to_fetch(today):
        if time.monotonic() > deadline:
            log.info("billstatus: out of time for this run; the rest wait for the next")
            break
        try:
            fetch(client, congress, bill_type, current=is_current(congress, today))
        except FETCH_ERRORS as e:
            log.error("billstatus: %s %s: %s; keeping the saved file", ordinal(congress), bill_type, e)
            any_failed = True
    if any_failed:
        log.error("billstatus: trying the failed files again in a day")
        write_atomic(failed, b"")
    else:
        failed.unlink(missing_ok=True)


def path_for(congress: int, bill_type: str) -> Path:
    return DIR / str(congress) / f"{bill_type}.json.gz"


def newer_than(path: Path, age: dt.timedelta) -> bool:
    return path.exists() and time.time() - path.stat().st_mtime < age.total_seconds()


def is_current(congress: int, today: dt.date) -> bool:
    """Whether a Congress is in session, or ended less than REFRESH_AFTER_END before today.
    A Congress ends on Jan. 3 of the year 1789 + 2 * congress (the 119th, in 2027)."""
    return congress >= CONGRESS or today < dt.date(1789 + 2 * congress, 1, 3) + REFRESH_AFTER_END


def saved_empty(path: Path) -> bool:
    """Whether a file is missing or was saved with no measures (a zip not published yet)."""
    if not path.exists():
        return True
    try:
        return not json.loads(gzip.decompress(path.read_bytes()))["bills"]
    except (OSError, EOFError, ValueError, KeyError, TypeError):
        return True


# What parse_bill keeps only for a Congress on the site.
SITE_FIELDS = ("cosponsors", "policy_area")


def lacks_site_fields(path: Path) -> bool:
    """Whether a saved file has measures but was written before one of SITE_FIELDS was kept."""
    if saved_empty(path):
        return False
    first = json.loads(gzip.decompress(path.read_bytes()))["bills"][0]
    return any(f not in first for f in SITE_FIELDS)


def to_fetch(today: dt.date) -> list[tuple[int, str]]:
    """The (congress, bill_type) files to fetch this run: a current Congress's files once
    they're REFETCH_AFTER old (EMPTY_REFETCH_AFTER if saved empty) or, on the site,
    were saved without cosponsors or policy areas, then the missing files of the newest
    past Congress that has any."""
    current = [c for c in range(FIRST_CONGRESS, CONGRESS + 1) if is_current(c, today)]
    stale = [(c, t) for c in current for t in BILL_TYPES
             if not newer_than(path_for(c, t), EMPTY_REFETCH_AFTER if saved_empty(path_for(c, t)) else REFETCH_AFTER)
             or (c in CONGRESSES and lacks_site_fields(path_for(c, t)))]
    for congress in range(CONGRESS, FIRST_CONGRESS - 1, -1):
        if congress in current:
            continue
        missing = [(congress, t) for t in BILL_TYPES if not path_for(congress, t).exists()]
        if missing:
            return stale + missing
    return stale


def fetch(client: Client, congress: int, bill_type: str, current: bool) -> None:
    url = ZIP_URL.format(congress=congress, bill_type=bill_type)
    resp = client.get(url, body_seconds=ZIP_SECONDS)
    if resp.status_code == 404 and current and saved_empty(path_for(congress, bill_type)):
        # No measure of this type yet in a new Congress. Once one was saved, a 404 is a
        # fault at the source and fails below, keeping the saved file.
        bills = []
    else:
        resp.raise_for_status()
        bills = parse_zip(resp.content, congress, bill_type)
        if not bills:
            raise ValueError(f"{url} has no measures")
    doc = {"congress": congress, "bill_type": bill_type, "bills": bills}
    # mtime=0 keeps the file the same when the data is, as the other raw files are.
    write_atomic(path_for(congress, bill_type), gzip.compress(json.dumps(doc, sort_keys=True).encode(), mtime=0))
    log.info("billstatus: saved %d %s measures of the %s Congress", len(bills), bill_type, ordinal(congress))


def parse_zip(content: bytes, congress: int, bill_type: str) -> list[dict]:
    """Each measure in a BILLSTATUS zip, by number. Raises ValueError if the zip has a
    file not named for a measure of this Congress and type, is over the size or file
    caps (counting the bytes actually read, not the sizes the zip declares), can't be
    unzipped, or holds a measure of another Congress or type."""
    try:
        return _parse_zip(content, congress, bill_type)
    except (zipfile.BadZipFile, zlib.error, EOFError, NotImplementedError, RuntimeError, zipfile.LargeZipFile) as e:
        # Not a zip, a damaged stream or checksum, an unsupported compression method, or
        # an encrypted file.
        raise ValueError(f"{congress} {bill_type} zip can't be unzipped: {e}") from e


def _parse_zip(content: bytes, congress: int, bill_type: str) -> list[dict]:
    name = re.compile(rf"BILLSTATUS-{congress}{bill_type}(\d+)\.xml")
    with zipfile.ZipFile(io.BytesIO(content)) as z:
        infos = [i for i in z.infolist() if not i.is_dir()]
        if len(infos) > MAX_FILES:
            raise ValueError(f"{congress} {bill_type} zip has {len(infos)} files (at most {MAX_FILES})")
        bills, numbers, total = [], set(), 0
        for info in infos:
            match = name.fullmatch(info.filename)
            if not match:
                raise ValueError(f"{congress} {bill_type} zip has an unexpected file {info.filename!r}")
            with z.open(info) as f:
                data = f.read(MAX_FILE_BYTES + 1)
            if len(data) > MAX_FILE_BYTES:
                raise ValueError(f"{info.filename} is over {MAX_FILE_BYTES} bytes")
            total += len(data)
            if total > MAX_UNZIPPED_BYTES:
                raise ValueError(f"{congress} {bill_type} zip is over {MAX_UNZIPPED_BYTES} bytes unzipped")
            try:
                bill = parse_bill(data, congress, bill_type)
            except ValueError as e:
                raise ValueError(f"{info.filename}: {e}") from e
            if bill["number"] != match.group(1) or int(bill["number"]) in numbers:
                raise ValueError(f"{info.filename} holds measure number {bill['number']!r}, or it's listed twice")
            numbers.add(int(bill["number"]))
            bills.append(bill)
    return sorted(bills, key=lambda b: int(b["number"]))


def parse_bill(data: bytes, congress: int, bill_type: str) -> dict:
    """One BILLSTATUS file: the measure's number, introduced date (null for a number
    reserved but never introduced, which has no actions either) and its Library of
    Congress actions as [date, code, type, text], in the file's order. For a Congress on
    the site, also its cosponsors as [bioguide ID, date signed on]; one who withdrew is
    left out, as Congress.gov's lists of a member's cosponsored bills do. And its policy
    area, null if CRS hasn't assigned one yet."""
    bill = ET.fromstring(data).find("bill")
    if bill is None:
        raise ValueError("BILLSTATUS file has no <bill>")
    got = ((bill.findtext("congress") or "").strip(), field(bill, "type", "billType").lower())
    if got != (str(congress), bill_type):
        raise ValueError(f"BILLSTATUS file is for {got}, not {(str(congress), bill_type)}")
    number = field(bill, "number", "billNumber")
    if not number.isascii() or not number.isdigit() or len(number) > 6:
        raise ValueError(f"BILLSTATUS file has measure number {number!r}")
    actions = []
    for item in bill.findall("actions/item"):
        if (item.findtext("sourceSystem/code") or "").strip() != "9":
            continue
        actions.append([(item.findtext(f) or "").strip() or None for f in ("actionDate", "actionCode", "type", "text")])
    doc = {
        "number": number,
        "introduced_date": (bill.findtext("introducedDate") or "").strip() or None,
        "actions": actions,
    }
    if congress in CONGRESSES:
        doc["cosponsors"] = [
            [(item.findtext(f) or "").strip() or None for f in ("bioguideId", "sponsorshipDate")]
            for item in bill.findall("cosponsors/item")
            if not (item.findtext("sponsorshipWithdrawnDate") or "").strip()
        ]
        doc["policy_area"] = (bill.findtext("policyArea/name") or "").strip() or None
    return doc


def field(bill, name: str, old_name: str) -> str:
    """A field of <bill>, stripped. Files not reissued in schema 3.0 (a few in the 117th
    Congress) name the number and type billNumber and billType."""
    value = bill.findtext(name)
    return (value if value is not None else bill.findtext(old_name) or "").strip()
