"""Check the update job's data artifact before the bot posts from it and main takes it.

The update job runs third-party code (ingest, dbt); the post job runs the bot, and its
dependencies, with the Bluesky credentials; the commit job holds the only write token.
The verify job runs this check on the update job's data, with main's bot state, before
the post job may use it. The commit job runs it again with --offline, on the same data
(downloaded by artifact ID, so digest-checked) and the post job's new bot state. So
a compromised or broken update or post job can't push arbitrary files to main, empty
the site, move the bot's state backwards (which would repost old votes, or a
law, correction or note it handled) or past every vote still to come (which
would stop posts), or rewrite the
history of corrections (or log one whose values the vote files don't hold, which
the bot would reply with, or break the site build with a malformed one, or a
malformed log of Senate actions without a roll call, or one that drops old
entries, or links a law or action to another measure's vote), or break the site build
with a malformed session-day log, voice-vote confirmations log or bill funnel, or link a bill
file's text to another site or put markup in its summaries beyond a few bare tags, or
lock in a session date out of range, or drop one or an old day of confirmations, or
break or rewrite the log of House floor motions (which says who made the motion a vote
decided), or put a malformed or unsupported motion_by or amendment_by in a vote file, or a
Senate amendment_by naming a member the roll call doesn't list (mover_problems).
A new correction to a vote's result or counts must also match the vote's official roll call
file, fetched from the House Clerk or senate.gov (check_official), and so must a vote's
result or counts that changed from main's committed vote file without a correction
(changed_tallies), and a new vote's result and counts (new_tallies); and a new or changed
motion_by must name the member that roll call file lists by the name on the motion line
(changed_movers; for a surname two members share, the one an earlier roll call that day
lists by it), and that motion line must be the one the Clerk's floor proceedings pair with
the vote (confirm_motion_lines), and a new or changed House amendment_by the one member its amendment
author names: the only network requests the check makes, and only on a run that adds a vote or
changes a vote's result, counts, motion_by or amendment_by. --offline skips those requests, and
only those checks.
It uses only the standard library and runs from a fresh checkout of main:

    python3 -I scripts/check_data_artifact.py [--offline] <artifact dir>

The artifact holds out/ (data/out) and bot/state.json. Run from the repo
root, so data/bot/state.json is main's committed state, and
data/out/corrections.json, senate_floor_actions.json, senate_voice_confirmations.json,
session_days.json and house_floor_motions.json its committed logs, and data/out/votes its committed vote files. Exits 1 and lists every problem if anything is wrong. Names from the artifact are printed with
repr(), so a file name can't start a log line with a workflow command.
"""

import http.client
import json
import os
import random
import re
import stat
import sys
import time
import unicodedata
import urllib.error
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ET
from datetime import date, datetime, timedelta, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
COMMITTED_STATE = ROOT / "data" / "bot" / "state.json"
COMMITTED_CORRECTIONS = ROOT / "data" / "out" / "corrections.json"
COMMITTED_VOTES = ROOT / "data" / "out" / "votes"
COMMITTED_SENATE_ACTIONS = ROOT / "data" / "out" / "senate_floor_actions.json"
COMMITTED_SESSION_DAYS = ROOT / "data" / "out" / "session_days.json"
COMMITTED_CONFIRMATIONS = ROOT / "data" / "out" / "senate_voice_confirmations.json"
COMMITTED_MOTIONS = ROOT / "data" / "out" / "house_floor_motions.json"

# What export writes (src/yan/export/json_export.py): a few top-level files, a
# file per vote, a file per member and a file per bill whose chambers had
# differences to resolve (e.g. out/bills/119-hr-1.json), and a file per bill
# that lobbying reports name (out/lobbying/119-hr-1.json). A new kind of file
# needs a pattern here. ASCII only: \d alone would also match other scripts' digits.
ALLOWED = [
    re.compile(r"out/[a-z0-9_]+\.json", re.ASCII),
    re.compile(r"out/votes/[hs]\d{1,3}-\d-\d{1,5}\.json", re.ASCII),
    re.compile(r"out/members/[A-Z]\d{6}\.json", re.ASCII),
    re.compile(r"out/bills/[1-9]\d{0,2}-[a-z]{1,8}-[1-9]\d{0,5}\.json", re.ASCII),
    re.compile(r"out/lobbying/[1-9]\d{0,2}-[a-z]{1,8}-[1-9]\d{0,5}\.json", re.ASCII),
    re.compile(r"bot/state\.json", re.ASCII),
]
ALLOWED_DIRS = {"out", "out/votes", "out/members", "out/bills", "out/lobbying", "bot"}
# Export writes these on every run; without them, replacing data/out would
# empty the site, or drop the history of corrections (out/corrections.json) or
# of the Senate's actions without a roll call (out/senate_floor_actions.json).
REQUIRED = ["out/bill_funnel.json", "out/closed_meetings.json", "out/committees.json", "out/corrections.json",
            "out/floor_schedule.json", "out/hearings.json", "out/house_floor_motions.json",
            "out/laws_and_vetoes.json", "out/members.json", "out/meta.json",
            "out/open_meetings.json", "out/senate_floor_actions.json", "out/senate_voice_confirmations.json",
            "out/session_days.json", "out/supreme_court_arguments.json", "out/trends.json",
            "out/votes.json", "bot/state.json"]

# Today: largest file about 2 MB, about 120 MB and 2,200 files in all. The caps
# leave room for growth and stay under GitHub's 50 MB per-file warning.
MAX_FILE_BYTES = 25 * 1024 * 1024
MAX_TOTAL_BYTES = 500 * 1024 * 1024
MAX_FILES = 50_000

CHAMBERS = ("house", "senate")
LAWS = "laws"
# Digits are bounded (congress up to 3, session 1, roll up to 5): an unbounded run reaches int()
# in official_url and vote_order, which refuse more than 4,300 digits, and prints whole in logs.
VOTE_ID = re.compile(r"([hs])(\d{1,3})-(\d)-(\d{1,5})", re.ASCII)
# A laws_and_vetoes.json outcome ID, e.g. 119-hr-185:became_law (bill_milestones' milestone_id).
OUTCOME_ID = re.compile(r"\d+-[a-z]+-\d+:(became_law|vetoed|pocket_vetoed)", re.ASCII)
# A correction the bot handled, e.g. s119-1-0201:2026-11-28, or s119-1-0201:2026-11-28:2 for
# the vote's second correction seen that day (yan.bot.corrections.correction_ids).
CORRECTION_ID = re.compile(r"[hs]\d{1,3}-\d-\d{1,5}:\d{4}-\d{2}-\d{2}(:[2-9]|:[1-9]\d+)?", re.ASCII)
# A note the bot handled, e.g. 2026-12-21:house:https://... (yan.bot.notes.note_id). The URL is
# the note's as written, which the site accepts with any characters after the host (notes.rb),
# so only control characters are refused: the ID is compared, never fetched.
NOTE_ID = re.compile(r"\d{4}-\d{2}-\d{2}:(house|senate|both):https://[^\x00-\x20\x7f][^\x00-\x1f\x7f]*", re.ASCII)
# The kinds of post the bot tracks by the IDs handled (yan.bot.state.HANDLED): each one's ID
# pattern, what its IDs are called, and the file they come from.
HANDLED = {
    LAWS: (OUTCOME_ID, "outcome IDs", "out/laws_and_vetoes.json"),
    "corrections": (CORRECTION_ID, "correction IDs", "out/corrections.json"),
    "notes": (NOTE_ID, "note IDs", "site/_data/notes.yml"),
}
MEMBER_ID = re.compile(r"[A-Z]\d{6}", re.ASCII)
DATE = re.compile(r"\d{4}-\d{2}-\d{2}", re.ASCII)
# A correction's keys, and the vote fields it can change with their types (yan.export.corrections).
CORRECTION_KEYS = {"vote_id", "seen_on", "fields", "positions"}
CORRECTION_FIELDS = {"result": str, "yea_count": int, "nay_count": int, "present_count": int,
                     "not_voting_count": int}


def vote_order(vote_id: str) -> tuple[int, int, int]:
    """(congress, session, roll) for a vote ID like h119-2-0317, as in yan.bot.state."""
    _, congress, session, roll = VOTE_ID.fullmatch(vote_id).groups()
    return int(congress), int(session), int(roll)


def check_files(root: Path) -> tuple[list[str], list[Path]]:
    """Problems with the artifact's layout and sizes, and its files within the
    size cap (the ones worth parsing)."""
    problems, files, count, total = [], [], 0, 0
    for path in sorted(root.rglob("*")):
        rel = path.relative_to(root).as_posix()
        mode = path.lstat().st_mode
        if stat.S_ISDIR(mode):
            if rel not in ALLOWED_DIRS:
                problems.append(f"{rel!r}: unexpected directory")
        elif not stat.S_ISREG(mode):
            problems.append(f"{rel!r}: not a regular file")
        elif not any(p.fullmatch(rel) for p in ALLOWED):
            problems.append(f"{rel!r}: unexpected file")
        else:
            size = path.lstat().st_size
            count += 1
            total += size
            # cp -R keeps the mode, so git would commit an executable bit.
            if mode & 0o111:
                problems.append(f"{rel!r}: executable")
            if size > MAX_FILE_BYTES:
                problems.append(f"{rel!r}: {size} bytes, over the {MAX_FILE_BYTES} limit")
            else:
                files.append(path)
    if total > MAX_TOTAL_BYTES:
        problems.append(f"{total} bytes in all, over the {MAX_TOTAL_BYTES} limit")
    if count > MAX_FILES:
        problems.append(f"{count} files, over the {MAX_FILES} limit")
    for required in REQUIRED:
        if not os.path.lexists(root / required):
            problems.append(f"{required}: missing")
    return problems, files


def _reject_constant(name: str):
    raise ValueError(f"{name} isn't JSON")


def load_json(path: Path):
    """Strict JSON: no NaN or Infinity, which Python accepts and the site's Ruby parser doesn't."""
    return json.loads(path.read_bytes(), parse_constant=_reject_constant)


def check_json(root: Path, files: list[Path]) -> list[str]:
    problems = []
    for path in files:
        rel = path.relative_to(root).as_posix()
        try:
            load_json(path)
        except (UnicodeDecodeError, ValueError) as e:
            problems.append(f"{rel!r}: not valid JSON ({e})")
        except RecursionError:
            problems.append(f"{rel!r}: not valid JSON (nested too deeply)")
    return problems


def read_state(path: Path) -> tuple[dict | None, list[str]]:
    """The last vote ID per chamber and the IDs handled of each kind in HANDLED (None
    when the file has no key for it), or None and the problems if the file isn't exactly
    the shape yan.bot.state.save writes."""
    try:
        doc = load_json(path)
    except (OSError, UnicodeDecodeError, ValueError, RecursionError) as e:
        return None, [f"{path.name}: can't be read ({type(e).__name__})"]
    if not isinstance(doc, dict) or set(doc) - set(HANDLED) != set(CHAMBERS):
        return None, [f"{path.name}: keys must be exactly {', '.join(CHAMBERS)}, and optionally "
                      f"{', '.join(HANDLED)}"]
    state, problems = {kind: None for kind in HANDLED}, []
    for kind, (pattern, called, _) in HANDLED.items():
        if kind not in doc:
            continue
        entry = doc[kind]
        handled = entry.get("handled") if isinstance(entry, dict) and set(entry) == {"handled"} else None
        if not (isinstance(handled, list) and all(isinstance(i, str) and pattern.fullmatch(i) for i in handled)
                and handled == sorted(set(handled))):
            problems.append(f'{path.name}: {kind} must be {{"handled": [...]}}, sorted {called}')
        else:
            state[kind] = handled
    for chamber in CHAMBERS:
        entry = doc[chamber]
        if not isinstance(entry, dict) or set(entry) != {"last_vote_id"}:
            problems.append(f"{path.name}: {chamber} must be {{\"last_vote_id\": ...}}")
            continue
        vote_id = entry["last_vote_id"]
        if vote_id is not None and not (
            isinstance(vote_id, str) and VOTE_ID.fullmatch(vote_id) and vote_id[0] == chamber[0]
        ):
            problems.append(f"{path.name}: {chamber} last_vote_id {show(vote_id)} isn't a {chamber} vote ID")
            continue
        state[chamber] = vote_id
    return (state if not problems else None), problems


def check_state(new_path: Path, committed_path: Path, vote_ids: set[str], outcome_ids: set[str] | None = None,
                correction_ids: set[str] | None = None) -> list[str]:
    """The new state is well formed, no chamber's last vote moves backwards, and
    a last vote that moved is one of the exported votes (`vote_ids`), so it
    can't jump past every vote still to come. Likewise the IDs handled of each other
    kind keep every committed one (dropping one would post it again), and for laws and
    vetoes (`outcome_ids`) and corrections (`correction_ids`), each one added is in its
    file, so none can be marked handled before it happens. Notes come from the repo's
    site/_data/notes.yml, which this check doesn't read (it has no YAML parser), so only
    their shape and that none is dropped are checked."""
    new, problems = read_state(new_path)
    if new is None:
        return problems
    old = {**{chamber: None for chamber in CHAMBERS}, **{kind: None for kind in HANDLED}}
    if committed_path.exists():
        old, old_problems = read_state(committed_path)
        if old is None:
            return [f"committed {p}" for p in old_problems]
    for chamber in CHAMBERS:
        before, after = old[chamber], new[chamber]
        if before is not None and (after is None or vote_order(after) < vote_order(before)):
            problems.append(f"state.json: {chamber} last_vote_id goes back from {before} to {after}")
        elif after is not None and after != before and after not in vote_ids:
            problems.append(f"state.json: {chamber} last_vote_id {after} has no out/votes/{after}.json")
    on_file = {LAWS: outcome_ids or set(), "corrections": correction_ids or set(), "notes": None}
    for kind, (_, _, source) in HANDLED.items():
        known = on_file[kind]
        before, after = set(old[kind] or []), new[kind]
        if old[kind] is not None and after is None:
            problems.append(f"state.json: {kind} dropped")
        elif old[kind] is None and after is not None:
            # The bot's first run with a kind marks exactly those on file handled; any other
            # list would post (or silence) items already on file.
            if known is not None and set(after) != known:
                problems.append(f"state.json: {kind} first set must be every one in {source}")
        elif after is not None:
            if dropped := sorted(before - set(after)):
                problems.append(f"state.json: {kind} drops {len(dropped)} handled (e.g. {dropped[0]})")
            if known is not None and (unknown := sorted(set(after) - before - known)):
                problems.append(f"state.json: {kind} adds {len(unknown)} not in {source} (e.g. {unknown[0]})")
    return problems


def _is_pair(value, kind: type) -> bool:
    """An [old, new] list of two values, each None or a `kind` (bools aren't counts)."""
    return (isinstance(value, list) and len(value) == 2
            and all(v is None or (isinstance(v, kind) and not isinstance(v, bool)) for v in value))


def _is_date(value) -> bool:
    if not (isinstance(value, str) and DATE.fullmatch(value)):
        return False
    try:
        date.fromisoformat(value)
    except ValueError:
        return False
    return True


def correction_problems(entry) -> list[str]:
    """What's wrong with one entry, against the shape yan.export.corrections writes
    (the site's vote pages read every field of it)."""
    if not isinstance(entry, dict) or set(entry) != CORRECTION_KEYS:
        return [f"keys must be exactly {', '.join(sorted(CORRECTION_KEYS))}"]
    problems = []
    vote_id, fields, positions = entry["vote_id"], entry["fields"], entry["positions"]
    if not (isinstance(vote_id, str) and VOTE_ID.fullmatch(vote_id)):
        problems.append(f"vote_id {show(vote_id)} isn't a vote ID")
    if not _is_date(entry["seen_on"]):
        problems.append(f"seen_on {entry['seen_on']!r} isn't a YYYY-MM-DD date")
    if not (isinstance(fields, dict) and set(fields) <= set(CORRECTION_FIELDS)
            and all(_is_pair(v, CORRECTION_FIELDS[k]) for k, v in fields.items())):
        problems.append(f"fields must map {', '.join(sorted(CORRECTION_FIELDS))} to [old, new]")
    if not (isinstance(positions, dict) and all(MEMBER_ID.fullmatch(k) for k in positions)
            and all(_is_pair(v, str) for v in positions.values())):
        problems.append("positions must map member IDs to [old, new] positions")
    return problems


# The official roll call files (yan.ingest.house.URL, yan.ingest.senate.VOTE_URL), which a new
# correction to a vote's result or counts is checked against: the artifact's vote files, its
# corrections log and the bot's reply all come from the job that runs third-party code, so
# nothing in it can vouch for a correction's new values.
HOUSE_URL = "https://clerk.house.gov/evs/{year}/roll{roll:03d}.xml"
SENATE_URL = ("https://www.senate.gov/legislative/LIS/roll_call_votes/"
              "vote{congress}{session}/vote_{congress}_{session}_{roll:05d}.xml")
# The Clerk's floor proceedings for a legislative day (yan.ingest.floor.HOUSE_DAY_URL), which the
# House floor motions log's lines come from: a motion_by's motion line is checked against it.
HOUSE_DAY_URL = "https://clerk.house.gov/floor/{day:%Y%m%d}.xml"
USER_AGENT = "yeas-and-nays-data (+https://yeasandnaysdata.com)"  # yan.http.USER_AGENT
OFFICIAL_TIMEOUT_SECONDS = 30
# A roll call file is about 100 KB; anything much larger isn't one.
OFFICIAL_MAX_BYTES = 5 * 1024 * 1024
# senate.gov intermittently answers 403 when throttling (yan.http); ingest fetched the same
# file minutes ago, so a failure here is most likely brief. Seconds to wait before each retry.
OFFICIAL_RETRY_WAITS = (5, 15, 45)
# All the official files a run checks must be read within this, well inside the verify job's
# 10 minutes, so a slow or failing site ends in a problem line, not a killed job.
OFFICIAL_BUDGET_SECONDS = 240
# Where each correction field is in each chamber's file (yan.stage.house, yan.stage.senate).
HOUSE_PATHS = {"result": "vote-metadata/vote-result",
               "yea_count": "vote-metadata/vote-totals/totals-by-vote/yea-total",
               "nay_count": "vote-metadata/vote-totals/totals-by-vote/nay-total",
               "present_count": "vote-metadata/vote-totals/totals-by-vote/present-total",
               "not_voting_count": "vote-metadata/vote-totals/totals-by-vote/not-voting-total"}
SENATE_PATHS = {"result": "vote_result", "yea_count": "count/yeas", "nay_count": "count/nays",
                "present_count": "count/present", "not_voting_count": "count/absent"}


def official_url(vote_id: str) -> str:
    """The official file for a vote, built from its ID alone: never from the vote file's
    source_url, which comes from the artifact."""
    chamber, congress, session, roll = VOTE_ID.fullmatch(vote_id).groups()
    congress, session, roll = int(congress), int(session), int(roll)
    if chamber == "h":
        # The Clerk files votes by their session's year (a second-session vote cast in early
        # January is under the year before): a Congress's first session is the odd year.
        return HOUSE_URL.format(year=1787 + 2 * congress + session - 1, roll=roll)
    return SENATE_URL.format(congress=congress, session=session, roll=roll)


class _SameHostRedirects(urllib.request.HTTPRedirectHandler):
    """Follows a redirect only on the same https host, so the check reads only the official site."""

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        old, new = urllib.parse.urlsplit(req.full_url), urllib.parse.urlsplit(newurl)
        if new.scheme != "https" or new.hostname != old.hostname:
            raise urllib.error.HTTPError(req.full_url, code, f"redirect off {old.hostname}", headers, fp)
        return super().redirect_request(req, fp, code, msg, headers, newurl)


def _passing(error: Exception) -> bool:
    """Whether a failed fetch may succeed if tried again: a network error, or an HTTP answer
    that senate.gov gives when throttling (403, 429) or a server error. Not a missing file,
    a refused redirect or an oversized file."""
    if isinstance(error, urllib.error.HTTPError):
        return error.code in (403, 429) or error.code >= 500
    return isinstance(error, (OSError, http.client.HTTPException))


def fetch_official(url: str, deadline: float) -> bytes:
    """The file at an official URL, retried after a failure that may pass
    (OFFICIAL_RETRY_WAITS), until time.monotonic() reaches `deadline`. Raises OSError
    (urllib's errors are OSErrors), http.client.HTTPException or ValueError if it can't."""
    opener = urllib.request.build_opener(_SameHostRedirects)
    request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    for wait in (*OFFICIAL_RETRY_WAITS, None):
        try:
            if (left := deadline - time.monotonic()) <= 0:
                raise TimeoutError("out of time for official files")
            content = b""
            with opener.open(request, timeout=min(OFFICIAL_TIMEOUT_SECONDS, left)) as resp:
                # In pieces, so a slow answer can't outlast the deadline.
                while chunk := resp.read(64 * 1024):
                    content += chunk
                    if len(content) > OFFICIAL_MAX_BYTES:
                        raise ValueError(f"larger than {OFFICIAL_MAX_BYTES} bytes")
                    if time.monotonic() > deadline:
                        raise TimeoutError("out of time for official files")
            return content
        except (OSError, http.client.HTTPException) as e:
            if wait is None or not _passing(e) or time.monotonic() + wait >= deadline:
                raise
            time.sleep(wait)
    raise AssertionError("unreachable")


def _text(root, path: str) -> str | None:
    """An element's text with runs of whitespace made one space, or None if it's missing or
    empty, as yan.stage reads it."""
    value = root.findtext(path)
    value = " ".join(value.split()) if value is not None else ""
    return value or None


def parse_xml(content: bytes) -> ET.Element:
    """An official XML file, parsed. A file declaring entities is refused unparsed (as
    defusedxml refuses it at ingest), so none can expand: the file must be UTF-8, and the text
    that's searched is the text that's parsed (given text, the parser ignores the encoding the
    file declares), so no other encoding can hide a declaration. Raises ValueError."""
    try:
        text = content.decode("utf-8").removeprefix("\ufeff")
    except UnicodeDecodeError:
        raise ValueError("isn't UTF-8") from None
    # XML never holds NUL, and without it no UTF-16 or UTF-32 text (which the parser would
    # detect from the NULs around ASCII characters) is also valid UTF-8.
    if "\x00" in text:
        raise ValueError("has NUL characters")
    if "<!ENTITY" in text:
        raise ValueError("declares entities")
    try:
        return ET.fromstring(text)
    except ET.ParseError as e:
        raise ValueError(f"isn't XML ({e})") from None


def read_official(vote_id: str, content: bytes) -> ET.Element:
    """A vote's official file, parsed (parse_xml). Raises ValueError for a file that isn't that
    vote's roll call, or that parse_xml refuses."""
    root = parse_xml(content)
    chamber, congress, session, roll = VOTE_ID.fullmatch(vote_id).groups()
    house = chamber == "h"
    number = _text(root, "vote-metadata/rollcall-num" if house else "vote_number")
    found = (_text(root, "vote-metadata/congress" if house else "congress"),
             _text(root, "vote-metadata/session" if house else "session"), number)
    # The House file writes its session as "1st", the Senate file its vote number padded.
    digits = tuple(re.sub(r"\D", "", v or "", flags=re.ASCII) for v in found)
    if tuple(int(d) if d else None for d in digits) != (int(congress), int(session), int(roll)):
        raise ValueError(f"is for congress, session and roll {found!r}, not {vote_id}'s")
    return root


def parse_official(vote_id: str, content: bytes) -> dict:
    """The correction fields as a vote's official file gives them, read as yan.stage and the
    staging models read them: the result as text, counts as ints (a count the file leaves
    out, as the House file does on a Speaker election, is None, except the Senate file's
    present and absent, which are 0 when empty). Raises ValueError as read_official does."""
    return official_fields_from(vote_id, read_official(vote_id, content))


def official_fields_from(vote_id: str, root: ET.Element) -> dict:
    """The correction fields in a parsed official file (parse_official)."""
    house = vote_id.startswith("h")
    fields = {}
    for field, path in (HOUSE_PATHS if house else SENATE_PATHS).items():
        value = _text(root, path)
        if field != "result" and value is not None:
            if not re.fullmatch(r"\d+", value, re.ASCII):
                raise ValueError(f"{field} {value!r} isn't a count")
            value = int(value)
        elif field in ("present_count", "not_voting_count") and not house:
            value = 0  # stg_senate__votes
        fields[field] = value
    return fields


def plain(name: str) -> str:
    """`name` without accents and with single spaces, as yan.export.movers.plain gives it (the
    Clerk's floor proceedings write "Velazquez", its roll calls "Velázquez")."""
    decomposed = unicodedata.normalize("NFKD", name)
    return " ".join("".join(c for c in decomposed if not unicodedata.combining(c)).split())


def same_clerk_name(listed: str | None, mover: str) -> bool:
    """Whether the roll call's name for a member (`listed`, from official_names) is the motion
    line's `mover`: the same name, or that name plus the state suffix the Clerk adds once
    two members share a surname ("Carter" and "Carter (GA)")."""
    mover = plain(mover)
    return listed == mover or (listed is not None and re.fullmatch(re.escape(mover) + r" \([A-Z]{2}\)", listed) is not None)


# State and territory names as a House roll call's amendment author writes them, and their
# codes: yan.stage.directory.STATES (this script doesn't import yan).
STATES = {
    "ALABAMA": "AL", "ALASKA": "AK", "ARIZONA": "AZ", "ARKANSAS": "AR", "CALIFORNIA": "CA",
    "COLORADO": "CO", "CONNECTICUT": "CT", "DELAWARE": "DE", "FLORIDA": "FL", "GEORGIA": "GA",
    "HAWAII": "HI", "IDAHO": "ID", "ILLINOIS": "IL", "INDIANA": "IN", "IOWA": "IA", "KANSAS": "KS",
    "KENTUCKY": "KY", "LOUISIANA": "LA", "MAINE": "ME", "MARYLAND": "MD", "MASSACHUSETTS": "MA",
    "MICHIGAN": "MI", "MINNESOTA": "MN", "MISSISSIPPI": "MS", "MISSOURI": "MO", "MONTANA": "MT",
    "NEBRASKA": "NE", "NEVADA": "NV", "NEW HAMPSHIRE": "NH", "NEW JERSEY": "NJ", "NEW MEXICO": "NM",
    "NEW YORK": "NY", "NORTH CAROLINA": "NC", "NORTH DAKOTA": "ND", "OHIO": "OH", "OKLAHOMA": "OK",
    "OREGON": "OR", "PENNSYLVANIA": "PA", "RHODE ISLAND": "RI", "SOUTH CAROLINA": "SC",
    "SOUTH DAKOTA": "SD", "TENNESSEE": "TN", "TEXAS": "TX", "UTAH": "UT", "VERMONT": "VT",
    "VIRGINIA": "VA", "WASHINGTON": "WA", "WEST VIRGINIA": "WV", "WISCONSIN": "WI", "WYOMING": "WY",
    "AMERICAN SAMOA": "AS", "DISTRICT OF COLUMBIA": "DC", "GUAM": "GU",
    "NORTHERN MARIANA ISLANDS": "MP", "PUERTO RICO": "PR", "VIRGIN ISLANDS": "VI",
}
# "Roy of Texas Amendment No. 6", "Austin Scott of Georgia Amendment": yan.export.movers._AUTHOR.
AMENDMENT_AUTHOR = re.compile(r"^(.+?) of ([A-Za-z .]+?) (?:Part [A-Z] )?Amendment\b", re.IGNORECASE)


def amendment_author(author: str | None) -> tuple[str, str] | None:
    """(name, state code) from a House roll call's amendment author, or None if it doesn't
    read as one, as yan.export.movers.amendment_author gives them."""
    match = AMENDMENT_AUTHOR.match(" ".join((author or "").split()))
    if not match:
        return None
    state = STATES.get(match.group(2).upper())
    return (match.group(1), state) if state else None


def authored_by(root: ET.Element) -> tuple[str | None, set[str] | None]:
    """A House roll call file's amendment author ("Roy of Texas Amendment No. 6") and the
    members it can name: those the file lists from that state whose name, less any state
    suffix, has that surname ("Roy") or first name and surname ("Austin Scott" for "Scott,
    Austin"), as yan.export.movers.ClerkNames.member_from matches them. None for the members
    if the author doesn't read as a name and state."""
    author = _text(root, "vote-metadata/amendment-author")
    found = amendment_author(author)
    if found is None:
        return author, None
    words, state = plain(found[0]), found[1]
    members = set()
    for legislator in root.iterfind("vote-data/recorded-vote/legislator"):
        if legislator.get("name-id") and legislator.text and legislator.get("state") == state:
            surname, _, first = re.sub(r" \([A-Z]{2}\)$", "", plain(legislator.text)).partition(", ")
            if words in (surname, f"{first} {surname}" if first else surname):
                members.add(legislator.get("name-id"))
    return author, members


def official_names(root: ET.Element) -> dict[str, str]:
    """Bioguide ID -> the name a House roll call file lists the member by ("Carter (GA)"), without
    accents: the names house_clerk_names keeps, from which export finds the member who made a
    motion (yan.stage.house, yan.export.movers.ClerkNames). Every member of the House is listed,
    including those not voting."""
    names = {}
    for legislator in root.iterfind("vote-data/recorded-vote/legislator"):
        if legislator.get("name-id") and legislator.text:
            names[legislator.get("name-id")] = plain(legislator.text)
    return names


# Parsed roll call files read during one check_official run, by vote ID, so a vote read as
# a lookback target (name_holder_problem) or as a vote to check is fetched once. Only files
# that were read are kept; a failure is tried again.
_official_roots: dict[str, ET.Element] = {}


def official_root(vote_id: str, deadline: float) -> ET.Element:
    """The vote's parsed official file, fetched at most once per check_official run."""
    if vote_id not in _official_roots:
        _official_roots[vote_id] = read_official(vote_id, fetch_official(official_url(vote_id), deadline))
    return _official_roots[vote_id]


def official_record(vote_id: str, deadline: float) -> tuple[dict, dict, tuple, str | None] | str:
    """The vote's correction fields and, for a House vote, its members' names (official_names),
    its amendment author and the members it can name (authored_by), and its date as the file
    writes it ("14-Dec-2026"), from its official file, or why they can't be read."""
    url = official_url(vote_id)
    try:
        root = official_root(vote_id, deadline)
        house = vote_id.startswith("h")
        names = official_names(root) if house else {}
        return (official_fields_from(vote_id, root), names, authored_by(root) if house else (None, None),
                _text(root, "vote-metadata/action-date") if house else None)
    except (OSError, http.client.HTTPException, ValueError) as e:
        return f"official file {url} can't be read ({show(str(e) or type(e).__name__)})"


def check_official(entries: dict[str, dict[str, dict]], movers: dict[str, dict] | None = None,
                   authors: dict[str, dict] | None = None,
                   motion_log: tuple[list, list | None] | None = None) -> list[str]:
    """Each vote's new values (vote_id -> {file they're in: {field: new value}}) are what its
    official file says now, each motion_by in `movers` (vote_id -> {"bioguide_id", "mover":
    the Clerk's name on the motion line, and the "motion" and "result" lines}, from
    changed_movers) names the member the vote's roll call lists by that name (and, if that name
    is a bare surname two members share with a state suffix, the one an earlier roll call that
    day lists by it: name_holder_problem), and its motion line is the one the Clerk's floor
    proceedings pair with the vote, given `motion_log` (the artifact's motions log lines and
    main's, or None if main's can't be read: confirm_motion_lines), and each House
    amendment_by in `authors` (vote_id -> {"bioguide_id"}, from changed_movers) names the one
    member the roll call's amendment
    author can name (authored_by); each vote's file is fetched once. Positions aren't checked:
    the Senate file names members by LIS ID, not member ID, and the bot replies only to
    corrections to the result or counts. A Senate amendment_by comes from Congress.gov by
    member ID, and the Senate file names no amendment sponsor, so it isn't checked here; only
    that it's a senator the vote file lists (mover_problems)."""
    problems = []
    _official_roots.clear()
    movers, authors = movers or {}, authors or {}
    deadline = time.monotonic() + OFFICIAL_BUDGET_SECONDS
    for vote_id in list(dict.fromkeys([*entries, *movers, *authors])):
        sources = entries.get(vote_id, {})
        official = official_record(vote_id, deadline)
        if isinstance(official, str):
            problems.append(f"{next(iter(sources), f'out/votes/{vote_id}.json')}: {vote_id}: {official}")
            continue
        fields_found, names, (author, authored), vote_date = official
        for name, fields in sources.items():
            for field, value in sorted(fields.items()):
                if not same(fields_found[field], value):
                    problems.append(f"{name}: {vote_id} {field} new value {show(value)} isn't the "
                                    f"official record's {show(fields_found[field])}")
        # Export matches the mover's name over each name's dates (ClerkNames.member); this
        # takes the name this roll call lists the member by. They differ only if the member's
        # name changed between the motion and the roll call on one day (another member of the
        # same surname sworn in between, so "Carter" became "Carter (GA)"): same_clerk_name
        # accepts that suffix, and when the roll call lists more than one member with it
        # ("Carter (TX)" too), name_holder_problem finds which one the bare name stood for. A
        # name that changed in another way (a mover sworn in after an earlier roll call that
        # day, with a different form of the name) still fails here on export's correct motion_by.
        if vote_id in movers:
            claimed = movers[vote_id]
            if not same_clerk_name(names.get(claimed["bioguide_id"]), claimed["mover"]):
                problems.append(f"out/votes/{vote_id}.json: motion_by: the official roll call doesn't list "
                                f"{claimed['bioguide_id']} as {show(claimed['mover'])}, the motion line's mover")
            elif problem := name_holder_problem(vote_id, claimed, names, vote_date, deadline):
                problems.append(f"out/votes/{vote_id}.json: motion_by: {problem}")
        # Export matches the author over house_clerk_names' dates (ClerkNames.member_from) and
        # writes amendment_by only when exactly one member matches on the vote's date; every
        # member then serving is on this roll call, so the same one member matches here.
        if vote_id in authors:
            claimed = authors[vote_id]["bioguide_id"]
            if authored != {claimed}:
                problems.append(f"out/votes/{vote_id}.json: amendment_by: {claimed} isn't the one member the "
                                f"official roll call's amendment author {show(author)} names")
    if motion_log is not None:
        lines, committed = motion_log
        problems += confirm_motion_lines(movers, lines, committed, deadline)
    return problems


# At most this many earlier roll calls on a vote's date are read by name_holder_problem. A long
# day has 30 to 40; a day with more fails the run rather than fetching without end.
MAX_NAME_LOOKBACK = 50


def name_holder_problem(vote_id: str, claimed: dict, names: dict[str, str], vote_date: str | None,
                        deadline: float) -> str | None:
    """Why a motion_by whose roll call lists its member only with a state suffix the motion
    line's mover lacks ("Carter (GA)" for "Carter") isn't confirmed, if another member the roll
    call lists has that name plus a suffix too ("Carter (TX)"); None if it is, or there's no
    such member. Export matches the mover to the member the name stood for on the vote's date
    (ClerkNames.member, from house_clerk_names' first and last dates for each name), so only if
    a roll call that day listed a member by it: the second Carter was sworn in that day, after
    it. So the earlier roll calls on the vote's date (`vote_date`, as its file writes it) are
    read, newest first, up to MAX_NAME_LOOKBACK, and the newest that lists the plain name must
    list the claimed member by it; with none, export would have written no motion_by."""
    mover = plain(claimed["mover"])
    if names.get(claimed["bioguide_id"]) == mover or not any(
            member != claimed["bioguide_id"] and same_clerk_name(name, mover) for member, name in names.items()):
        return None
    if vote_date is None:
        return "the official roll call gives no date"
    chamber, congress, session, roll = VOTE_ID.fullmatch(vote_id).groups()
    for earlier in range(int(roll) - 1, 0, -1):
        if int(roll) - 1 - earlier == MAX_NAME_LOOKBACK:
            return (f"more than {MAX_NAME_LOOKBACK} roll calls on {show(vote_date)} came before this one, more "
                    f"than the check reads to find whom {show(claimed['mover'])} stood for")
        earlier_id = f"{chamber}{congress}-{session}-{earlier:04d}"
        url = official_url(earlier_id)
        try:
            root = official_root(earlier_id, deadline)
        except (OSError, http.client.HTTPException, ValueError) as e:
            return f"official file {url} can't be read ({show(str(e) or type(e).__name__)})"
        if _text(root, "vote-metadata/action-date") != vote_date:
            break
        holders = {member for member, name in official_names(root).items() if name == mover}
        if holders:
            if holders == {claimed["bioguide_id"]}:
                return None
            return (f"{claimed['bioguide_id']} isn't the member official roll call {earlier_id} lists as "
                    f"{show(claimed['mover'])}, the motion line's mover")
    return (f"the official roll call lists more than one member as {show(claimed['mover'])} with a state "
            f"suffix, and no earlier roll call on {show(vote_date)} lists one by that name alone")


# At most this many votes whose result or counts changed without a correction are checked
# against their official files, chosen at random. Export logs no corrections when more than
# yan.export.corrections.MAX_VOTES votes change in one run (a change in this site's code), and
# the official check must stay within OFFICIAL_BUDGET_SECONDS. A sample still catches a forged
# batch: a vote's values change legitimately only when the committed ones were wrong, so a
# forged vote can't hide among real changes unless the committed data was wrong too. Then
# it's a matter of chance: one forged vote among N changed ones escapes with probability
# 1 - MAX_UNLOGGED_CHECKS / N, and a rerun draws again.
MAX_UNLOGGED_CHECKS = 20
# Every new vote (no committed vote file) after main's committed last_vote_id for its chamber,
# which the bot may post, is checked against its official file: those are only the votes held
# since the last commit (a busy day adds about 30 in an hour), and an artifact can't add more
# without an official file to match. Of the other new votes, which the artifact could pad with
# real older ones to dilute a sample, at most this many are checked, chosen at random.
MAX_NEW_CHECKS = 40
# A new or changed motion_by or House amendment_by is checked against its vote's official
# file, which lists the member by the Clerk's name for them and names the amendment's author
# (check_official). Those on votes whose file is fetched anyway cost nothing. Every one that
# names a member main's committed vote file doesn't (a new vote's, one found later for an older
# vote, or a different member) is checked: a sample could be diluted, since dropping motion_by
# or amendment_by isn't checked (one run drops a batch, the next restores it with one forged
# member among them), and nor is motion_by's motion or day beyond the artifact's own motions log
# (a run changes those on many votes beside one forged member). More than
# MAX_NEW_MEMBER_CHECKS such votes in one run fails without fetching them, which keeps the
# check's fetches within reach of OFFICIAL_BUDGET_SECONDS, though slow answers can still run past
# it and fail the run (a normal run adds a few; a change to export that adds them to many older
# votes needs its output to land in smaller batches). Of the votes whose value changed but names
# the same member, at most MAX_MOVER_CHECKS are checked, chosen at random.
MAX_NEW_MEMBER_CHECKS = 150
MAX_MOVER_CHECKS = 20


def _tally_sources(vote_id: str, vote_files: dict[str, Path], rows: dict | None) -> dict[str, dict]:
    """A vote's result and counts in its exported file and its votes.json row: {file: {field:
    value}}, empty for one it isn't in or can't be read."""
    return {f"out/votes/{vote_id}.json": vote_fields(vote_files[vote_id]) if vote_id in vote_files else {},
            "votes.json": {f: rows[vote_id].get(f) for f in CORRECTION_FIELDS} if vote_id in (rows or {}) else {}}


def new_tallies(vote_files: dict[str, Path], rows: dict | None, committed_votes: Path) -> dict[str, dict]:
    """The result and counts of each vote with no committed file in main's data/out/votes (a
    vote this run exports for the first time, which the bot may post), in its exported file
    and votes.json row: vote_id -> {file: {field: value}}."""
    new = {}
    for vote_id in sorted(vote_files.keys() | (rows or {}).keys()):
        if not (committed_votes / f"{vote_id}.json").exists():
            if sources := {name: fields for name, fields in _tally_sources(vote_id, vote_files, rows).items() if fields}:
                new[vote_id] = sources
    return new


def after_last_posted(vote_id: str, last: dict | None) -> bool:
    """Whether a vote comes after its chamber's last_vote_id in main's committed state (`last`,
    from read_state), so the bot may post it: every vote does when there's none."""
    last_id = (last or {}).get(CHAMBERS[0] if vote_id[0] == "h" else CHAMBERS[1])
    return last_id is None or vote_order(vote_id) > vote_order(last_id)


def _sample(vote_ids, limit: int) -> list[str]:
    """The votes in order, or `limit` of them chosen at random."""
    chosen = sorted(vote_ids)
    return chosen if len(chosen) <= limit else sorted(random.SystemRandom().sample(chosen, limit))


def changed_tallies(vote_files: dict[str, Path], rows: dict | None, committed_votes: Path) -> dict[str, dict]:
    """The result and counts in each exported vote file, and in its votes.json row (`rows`, by
    vote ID), that differ from main's committed vote file: vote_id -> {file: {field: new
    value}}. A vote with no committed file is new, not changed. Unreadable files are reported
    by other checks."""
    changed = {}
    for vote_id in sorted(vote_files.keys() | (rows or {}).keys()):
        committed_path = committed_votes / f"{vote_id}.json"
        if not committed_path.exists() or (committed := vote_values(committed_path)) is None:
            continue
        before = committed["fields"]
        for name, fields in _tally_sources(vote_id, vote_files, rows).items():
            if diff := {f: v for f, v in fields.items() if not same(v, before[f])}:
                changed.setdefault(vote_id, {})[name] = diff
    return changed


def confirm_official(corrected: dict[str, dict], changed: dict[str, dict],
                     new: dict[str, dict] | None = None, last: dict | None = None,
                     movers: dict[str, dict] | None = None, authors: dict[str, dict] | None = None,
                     named: set[str] | None = None,
                     motion_log: tuple[list, list | None] | None = None) -> list[str]:
    """Checks against the official files each new correction's new values (`corrected`: vote_id
    -> {field: value}), each result or count that changed in a vote file or votes.json row
    (`changed`, from changed_tallies) and isn't one of those, up to MAX_UNLOGGED_CHECKS of the
    votes with such changes, the result and counts of new votes (`new`, from new_tallies):
    each one after main's committed last vote in its chamber (`last`, from read_state), and up
    to MAX_NEW_CHECKS of the others; and each new or changed motion_by and House amendment_by
    (`movers` and `authors`, from changed_movers) on a vote whose file is fetched for those or
    that names a member main's vote file doesn't (`named`, vote IDs, from new_members), and
    those on up to MAX_MOVER_CHECKS of the other votes. More than MAX_NEW_MEMBER_CHECKS votes in
    `named` that aren't fetched anyway is a problem, and those aren't fetched. `motion_log` goes
    to check_official, for the motion lines of the motion_bys checked."""
    entries = {vote_id: {"corrections.json": fields} for vote_id, fields in corrected.items()}
    unlogged = {}
    for vote_id, sources in changed.items():
        confirmed = corrected.get(vote_id, {})
        for name, fields in sources.items():
            if rest := {f: v for f, v in fields.items() if not (f in confirmed and same(confirmed[f], v))}:
                unlogged.setdefault(vote_id, {})[name] = rest
    for vote_id in _sample(unlogged, MAX_UNLOGGED_CHECKS):
        entries.setdefault(vote_id, {}).update(unlogged[vote_id])
    new = new or {}
    later = [v for v in sorted(new) if after_last_posted(v, last)]
    for vote_id in later + _sample(new.keys() - set(later), MAX_NEW_CHECKS):
        entries.setdefault(vote_id, {}).update(new[vote_id])
    movers, authors = movers or {}, authors or {}
    claimed = movers.keys() | authors.keys()
    fetched = claimed & entries.keys()
    named = (claimed & (named or set())) - fetched
    problems = []
    if len(named) > MAX_NEW_MEMBER_CHECKS:
        problems.append(f"motion_by and amendment_by: {len(named)} votes name a member main's vote file doesn't, "
                        f"more than the {MAX_NEW_MEMBER_CHECKS} the official check confirms in one run")
        chosen = set(fetched)
    else:
        chosen = fetched | named
    chosen |= set(_sample(claimed - fetched - named, MAX_MOVER_CHECKS))
    return problems + check_official(entries, {v: movers[v] for v in sorted(chosen & movers.keys())},
                                     {v: authors[v] for v in sorted(chosen & authors.keys())}, motion_log)


def correction_ids(corrections: list) -> list[str]:
    """Each logged correction's ID, as yan.bot.corrections.correction_ids gives it (this
    script doesn't import yan): vote_id:seen_on, then :2, :3, ... for the same vote's later
    corrections seen that day."""
    seen: dict[str, int] = {}
    ids = []
    for c in corrections:
        base = f"{c['vote_id']}:{c['seen_on']}"
        seen[base] = seen.get(base, 0) + 1
        ids.append(base if seen[base] == 1 else f"{base}:{seen[base]}")
    return ids


def read_corrections(path: Path) -> tuple[list | None, list[str]]:
    """The corrections list, or None and the problems if the file or any entry
    isn't the shape export writes."""
    try:
        doc = load_json(path)
    except (OSError, UnicodeDecodeError, ValueError, RecursionError) as e:
        return None, [f"{path.name}: can't be read ({type(e).__name__})"]
    if not isinstance(doc, dict) or set(doc) != {"corrections"} or not isinstance(doc["corrections"], list):
        return None, [f'{path.name}: must be {{"corrections": [...]}}']
    problems = [f"{path.name}: entry {i}: {p}"
                for i, entry in enumerate(doc["corrections"]) for p in correction_problems(entry)]
    return (doc["corrections"] if not problems else None), problems


def vote_values(path: Path) -> dict | None:
    """A vote file's values a correction can change: each of CORRECTION_FIELDS under
    "vote" by name, and each member's position by member ID (None for one not listed,
    as yan.export.corrections.compare reads them). None if the file can't be read or
    isn't an object with an object "vote" and, if any, object "positions"."""
    try:
        doc = load_json(path)
    except (OSError, UnicodeDecodeError, ValueError, RecursionError):
        return None
    if not isinstance(doc, dict):
        return None
    vote, positions = doc.get("vote"), doc.get("positions") or {}
    if not isinstance(vote, dict) or not isinstance(positions, dict):
        return None
    return {"fields": {f: vote.get(f) for f in CORRECTION_FIELDS}, "positions": positions}


def vote_fields(path: Path) -> dict:
    """An exported vote file's result and counts, which its page shows: each of CORRECTION_FIELDS
    under "vote", whatever else the file holds, so a malformed "positions" can't keep a forged
    tally from being checked. Empty if the file can't be read or "vote" isn't an object."""
    try:
        doc = load_json(path)
    except (OSError, UnicodeDecodeError, ValueError, RecursionError):
        return {}
    vote = doc.get("vote") if isinstance(doc, dict) else None
    return {f: vote.get(f) for f in CORRECTION_FIELDS} if isinstance(vote, dict) else {}


def same(a, b) -> bool:
    """Equal and of the same type, so 51.0 or True isn't taken for a count of 51 or 1."""
    return type(a) is type(b) and a == b


def show(value) -> str:
    """A value from a vote file or correction for a problem line: repr(), so it stays on
    one line, and cut short, so a huge one can't flood the log."""
    text = repr(value)
    return text if len(text) <= 80 else text[:77] + "..."


def check_correction_values(new: list[tuple[int, dict]], vote_files: dict[str, Path],
                            committed_votes: Path) -> tuple[list[str], dict[str, dict]]:
    """Each new entry (index, entry) records a change export could have seen: its old
    values are the vote's in main's committed vote file, as updated by the vote's earlier
    new entries in order, and after its last new entry every value they changed is the
    exported vote file's. So an artifact can't log a correction, which the bot replies
    with under the vote's post, with tallies or positions the vote files don't hold. A
    consistent edit of the exported vote file and the log would still pass that, so a
    vote's new result and counts must also be what its official roll call file says now:
    returned with the problems, as vote_id -> {field: new value}, for confirm_official.
    Entries on a vote with no exported file are reported by check_corrections."""
    to_confirm: dict[str, dict] = {}
    by_vote: dict[str, list[tuple[int, dict]]] = {}
    for i, entry in new:
        if entry["vote_id"] in vote_files:
            by_vote.setdefault(entry["vote_id"], []).append((i, entry))
    problems = []
    for vote_id, entries in by_vote.items():
        committed_path = committed_votes / f"{vote_id}.json"
        # Export logs a correction only on a vote it had already written (corrections.find).
        if not committed_path.exists():
            problems.append(f"corrections.json: entry {entries[0][0]}: {vote_id} has no committed "
                            f"data/out/votes/{vote_id}.json to correct")
            continue
        current = vote_values(committed_path)
        if current is None:
            problems.append(f"corrections.json: entry {entries[0][0]}: committed data/out/votes/{vote_id}.json "
                            "isn't a vote file that can be read")
            continue
        changed = set()
        for i, entry in entries:
            for kind in ("fields", "positions"):
                for key, (before, after) in sorted(entry[kind].items()):
                    # compare() logs only what changed.
                    if same(before, after):
                        problems.append(f"corrections.json: entry {i}: {vote_id} {key} old and new values "
                                        "are the same")
                    elif not same(current[kind].get(key), before):
                        problems.append(f"corrections.json: entry {i}: {vote_id} {key} old value {show(before)} "
                                        f"isn't the committed vote's {show(current[kind].get(key))}")
                    current[kind][key] = after
                    changed.add((kind, key))
        exported = vote_values(vote_files[vote_id])
        if exported is None:
            problems.append(f"corrections.json: out/votes/{vote_id}.json isn't a vote file the corrections "
                            "can be checked against")
            continue
        for kind, key in sorted(changed):
            if not same(exported[kind].get(key), current[kind][key]):
                problems.append(f"corrections.json: {vote_id} {key} new value {show(current[kind][key])} isn't "
                                f"out/votes/{vote_id}.json's {show(exported[kind].get(key))}")
        if fields := {key: current["fields"][key] for kind, key in changed if kind == "fields"}:
            to_confirm[vote_id] = fields
    return problems, to_confirm


def check_corrections(new_path: Path, committed_path: Path, vote_files: dict[str, Path],
                      committed_votes: Path) -> tuple[list[str], dict[str, dict]]:
    """Every entry is well formed; every committed entry is still there, unchanged
    and in order, ahead of any new ones, as export only appends (merge_corrections);
    each new one is on an exported vote (`vote_files`, by vote ID), as export only
    finds corrections on the votes it writes, and isn't seen after today; and the
    new ones' values agree with the vote files (check_correction_values). Returns the
    problems and the new result and counts to confirm against the official files.

    Both pipeline jobs check out main's tip, so a run starts from the
    corrections and vote files the run before it committed. This still guards the
    artifact, which comes from the job that runs third-party code, and any run whose
    data is older than main's tip when it commits; the next run starts from the
    committed data and passes."""
    new, problems = read_corrections(new_path)
    if new is None:
        return problems, {}
    old = []
    if committed_path.exists():
        old, old_problems = read_corrections(committed_path)
        if old is None:
            return [f"committed {p}" for p in old_problems], {}
    for i, entry in enumerate(old):
        if i >= len(new):
            return [f"corrections.json: {len(old) - i} of the {len(old)} committed entries dropped"], {}
        if new[i] != entry:
            return [f"corrections.json: committed entry {i} ({entry['vote_id']}) changed or removed"], {}
    added = list(enumerate(new))[len(old):]
    # seen_on is an Eastern date, never later than the UTC date.
    today = datetime.now(timezone.utc).date().isoformat()
    for i, entry in added:
        if entry["vote_id"] not in vote_files:
            problems.append(f"corrections.json: entry {i}: {entry['vote_id']} has no "
                            f"out/votes/{entry['vote_id']}.json")
        if entry["seen_on"] > today:
            problems.append(f"corrections.json: entry {i}: seen_on {entry['seen_on']} is later than today")
    value_problems, to_confirm = check_correction_values(added, vote_files, committed_votes)
    return problems + value_problems, to_confirm


# A Senate action's keys and their types (yan.export.senate_log.senate_action_entry).
SENATE_ACTION_FIELDS = {
    "action_id": str, "action_date": str, "congress": int, "bill_type": str, "bill_number": str,
    "measure_label": str, "title": (str, type(None)), "kind": str, "method": str, "action_text": str,
    "congress_gov_url": (str, type(None)), "floor_log_url": str, "vote_id": (str, type(None)),
}
SENATE_ACTION_KINDS = {"passed", "agreed_to", "concurred"}
SENATE_ACTION_METHODS = {"unanimous_consent", "voice_vote"}


def senate_action_problems(entry) -> list[str]:
    """What's wrong with one entry, against the shape export writes."""
    if not isinstance(entry, dict) or set(entry) != set(SENATE_ACTION_FIELDS):
        return [f"keys must be exactly {', '.join(sorted(SENATE_ACTION_FIELDS))}"]
    problems = [f"{k} has the wrong type" for k, kind in SENATE_ACTION_FIELDS.items()
                if not isinstance(entry[k], kind) or isinstance(entry[k], bool)]
    if problems:
        return problems
    if not _is_date(entry["action_date"]):
        problems.append("action_date isn't a date")
    elif date.fromisoformat(entry["action_date"]) > datetime.now(timezone.utc).date() + timedelta(days=1):
        # Tomorrow (UTC) at most, so any time zone's today passes. A far-future entry would
        # move the kept-entries window (check_senate_actions_kept) past every committed one.
        # The committed file is read with this shape check too, so a committed entry past
        # tomorrow fails every run until it is fixed by hand.
        problems.append("action_date is after tomorrow")
    if entry["kind"] not in SENATE_ACTION_KINDS:
        problems.append(f"kind must be one of {', '.join(sorted(SENATE_ACTION_KINDS))}")
    if entry["method"] not in SENATE_ACTION_METHODS:
        problems.append(f"method must be one of {', '.join(sorted(SENATE_ACTION_METHODS))}")
    if entry["vote_id"] is not None and not VOTE_ID.fullmatch(entry["vote_id"]):
        problems.append("vote_id isn't a vote ID")
    # The site and the next export read these back: each string is one short line, and the ID is
    # built from the entry's own measure, day and kind (senate_log.senate_action_entry).
    if not problems:
        expected = f"{entry['congress']}-{entry['bill_type']}-{entry['bill_number']}:{entry['action_date']}:{entry['kind']}"
        if entry["action_id"] != expected:
            problems.append("action_id doesn't match its congress, bill_type, bill_number, action_date and kind")
        for field, value in entry.items():
            if isinstance(value, str) and (not one_line(value) or len(value) > MAX_TITLE):
                problems.append(f"{field} must be one line of printable text, at most {MAX_TITLE} characters")
    return problems


def read_senate_actions(path: Path) -> tuple[list | None, list[str]]:
    """The Senate actions log's entries, or None and the problems if the file or any entry
    isn't the shape export writes."""
    try:
        doc = load_json(path)
    except (OSError, UnicodeDecodeError, ValueError, RecursionError):
        return None, []  # check_json reports it
    if not isinstance(doc, dict) or set(doc) != {"actions"} or not isinstance(doc["actions"], list):
        return None, [f'{path.name}: must be {{"actions": [...]}}']
    problems = [f"{path.name}: entry {i}: {p}"
                for i, entry in enumerate(doc["actions"]) for p in senate_action_problems(entry)]
    return (doc["actions"] if not problems else None), problems


# Export drops a logged entry only on a day the senate.gov floor log on hand still covers
# (merge_senate_actions): every day since the 10th most recent full session day ingest
# fetches (SENATE_RECENT_DAYS), which a recess can stretch past a month. The artifact doesn't
# say which days those are, so an entry older than this many days before the newest one is
# one export must keep. Generous on purpose: the aim is to catch wholesale drops.
SENATE_CORRECTION_WINDOW_DAYS = 90


def check_senate_actions_kept(new: list, committed_path: Path) -> list[str]:
    """Every committed entry is still in the log, except one on a recent day: export
    replaces those with what the floor log says now, so the Senate's correction can drop
    one. Older entries are kept as logged (bar vote_id, which export refreshes), and
    dropping or rewriting one would hide or change it on the site.
    "Recent" is within SENATE_CORRECTION_WINDOW_DAYS of the newest entry."""
    if not committed_path.exists():
        return []
    old, old_problems = read_senate_actions(committed_path)
    if old is None:
        return [f"committed {p}" for p in old_problems] or [f"committed {committed_path.name}: can't be read"]
    if not old:
        return []
    kept = {e["action_id"]: e for e in new}
    newest = max(date.fromisoformat(e["action_date"]) for e in old + new)
    cutoff = newest - timedelta(days=SENATE_CORRECTION_WINDOW_DAYS)
    older = [e for e in old if date.fromisoformat(e["action_date"]) < cutoff]
    dropped = [e for e in older if e["action_id"] not in kept]
    # Only vote_id changes on a kept entry: export relinks it to the measure's latest roll call.
    changed = [e for e in older if e["action_id"] in kept
               and {k: v for k, v in kept[e["action_id"]].items() if k != "vote_id"}
               != {k: v for k, v in e.items() if k != "vote_id"}]
    problems = []
    for entries, what in ((dropped, "dropped"), (changed, "changed")):
        if entries:
            problems.append(f"senate_floor_actions.json: {len(entries)} committed "
                            f"{'entry' if len(entries) == 1 else 'entries'} from more than "
                            f"{SENATE_CORRECTION_WINDOW_DAYS} days before the newest one {what} "
                            f"(e.g. {entries[0]['action_id']!r})")
    return problems


# A House floor motions log line's keys and their types (yan.export.movers.motion_entry).
MOTION_LINE_FIELDS = {
    "action_id": str, "congress": (int, type(None)), "day": str, "time": str, "measure": (str, type(None)),
    "line": str, "motion": str, "mover": (str, type(None)), "vote_id": (str, type(None)),
}
MOTION_KINDS = {"suspend", "adjourn", "recommit", "commit", "rise", "table", "refer", "reconsider", "discharge",
                "instruct", "concur"}
# The Clerk's IDs are counters; a time is Eastern wall-clock, to the second, as export writes it.
MOTION_ACTION_ID = re.compile(r"[1-9]\d{0,9}", re.ASCII)
MOTION_TIME = re.compile(r"\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}", re.ASCII)
# The Clerk's name for a member: "Guest", "Carter (GA)", "Scott, Austin", "Velazquez".
MAX_MOVER = 60


def motion_line_problems(entry) -> list[str]:
    """What's wrong with one line of the House floor motions log, against the shape export writes."""
    if not isinstance(entry, dict) or set(entry) != set(MOTION_LINE_FIELDS):
        return [f"keys must be exactly {', '.join(sorted(MOTION_LINE_FIELDS))}"]
    problems = [f"{k} has the wrong type" for k, kind in MOTION_LINE_FIELDS.items()
                if not isinstance(entry[k], kind) or isinstance(entry[k], bool)]
    if problems:
        return problems
    if not MOTION_ACTION_ID.fullmatch(entry["action_id"]):
        problems.append("action_id isn't the Clerk's number")
    # Never later than tomorrow (UTC, so any time zone's today passes): a line dated far ahead
    # would move check_motion_lines' window past every committed line.
    latest = datetime.now(timezone.utc).date() + timedelta(days=1)
    if not _is_date(entry["day"]) or not FIRST_SESSION_DAY <= date.fromisoformat(entry["day"]) <= latest:
        problems.append(f"day isn't a date from {FIRST_SESSION_DAY} to tomorrow")
    if not MOTION_TIME.fullmatch(entry["time"]):
        problems.append("time isn't a date and time")
    if entry["motion"] not in MOTION_KINDS:
        problems.append(f"motion must be one of {', '.join(sorted(MOTION_KINDS))}")
    if entry["line"] not in ("motion", "result"):
        problems.append("line must be motion or result")
    elif (entry["line"] == "motion") != (entry["mover"] is not None):
        problems.append("mover must be given on a motion line, and only there")
    if entry["vote_id"] is not None and (entry["line"] != "result" or not VOTE_ID.fullmatch(entry["vote_id"])
                                         or not entry["vote_id"].startswith("h")):
        problems.append("vote_id must be a House vote ID, on a result line")
    for field in ("measure", "mover"):
        value = entry[field]
        if value is not None and (not one_line(value) or len(value) > MAX_MOVER):
            problems.append(f"{field} must be one line of printable text, at most {MAX_MOVER} characters")
    return problems


def read_motion_lines(path: Path) -> tuple[list | None, list[str]]:
    """The House floor motions log's lines, or None and the problems if the file or any
    line isn't the shape export writes."""
    try:
        doc = load_json(path)
    except (OSError, UnicodeDecodeError, ValueError, RecursionError):
        return None, []  # check_json reports it
    if not isinstance(doc, dict) or set(doc) != {"lines"} or not isinstance(doc["lines"], list):
        return None, [f'{path.name}: must be {{"lines": [...]}}']
    problems = [f"{path.name}: line {i}: {p}"
                for i, entry in enumerate(doc["lines"]) for p in motion_line_problems(entry)]
    # By day as well: the Clerk's counter may start again in a new Congress.
    ids = [(e["day"], e["action_id"]) for e in doc["lines"]] if not problems else []
    if len(ids) != len(set(ids)):
        problems.append(f"{path.name}: an action_id is listed twice on one day")
    return (doc["lines"] if not problems else None), problems


# Export replaces a logged line only on a day the Clerk's files on hand cover (merge_motions):
# this week's, and the newest however old, so within a week of the newest line. Generous on
# purpose, as for Senate actions: the aim is to catch wholesale drops.
MOTION_CORRECTION_WINDOW_DAYS = 30


def check_motion_lines(path: Path, committed_path: Path | None = None) -> list[str]:
    """The House floor motions log is the shape export writes, and keeps every committed
    line from more than MOTION_CORRECTION_WINDOW_DAYS before the newest one as logged:
    dropping or rewriting one would drop or change who a vote page says made a motion."""
    lines, problems = read_motion_lines(path)
    if lines is None or not committed_path or not committed_path.exists():
        return problems
    old, old_problems = read_motion_lines(committed_path)
    if old is None:
        return [f"committed {p}" for p in old_problems] or [f"committed {committed_path.name}: can't be read"]
    if not old:
        return []
    kept = {(e["day"], e["action_id"]): e for e in lines}
    newest = max(date.fromisoformat(e["day"]) for e in old + lines)
    cutoff = newest - timedelta(days=MOTION_CORRECTION_WINDOW_DAYS)
    older = [e for e in old if date.fromisoformat(e["day"]) < cutoff]
    for entries, what in (([e for e in older if (e["day"], e["action_id"]) not in kept], "dropped"),
                          ([e for e in older if (e["day"], e["action_id"]) in kept
                            and kept[(e["day"], e["action_id"])] != e], "changed")):
        if entries:
            problems.append(f"house_floor_motions.json: {len(entries)} committed "
                            f"{'line' if len(entries) == 1 else 'lines'} from more than "
                            f"{MOTION_CORRECTION_WINDOW_DAYS} days before the newest one {what} "
                            f"(e.g. {entries[0]['action_id']!r})")
    return problems


def paired_motion_lines(lines: list) -> dict[str, dict]:
    """vote_id -> the motion line of the motions log that each roll call decided, paired as
    yan.export.movers.paired_motions pairs them (this script doesn't import yan; a test keeps
    the two the same): a result goes with the latest motion of its kind on the same measure in
    the same Congress that no earlier result decided. Lines are taken oldest first, in export's
    order (yan.export.movers._order: time, then the Clerk's number), whatever the file's order."""
    return {vote_id: motion for vote_id, (motion, _) in paired_lines(lines).items()}


def motion_key(entry: dict) -> tuple:
    """What pairs a result with a motion: the Congress, the measure and the kind of motion."""
    return entry["congress"], entry["measure"], entry["motion"]


def paired_lines(lines: list) -> dict[str, tuple[dict, dict]]:
    """vote_id -> (motion line, result line), paired as paired_motion_lines pairs them."""
    open_motions, pairs = {}, {}
    for entry in sorted(lines, key=lambda e: (e["time"], int(e["action_id"]), e["action_id"])):
        if entry["line"] == "motion":
            open_motions[motion_key(entry)] = entry
            continue
        motion = open_motions.pop(motion_key(entry), None)
        if motion and entry["vote_id"]:
            pairs[entry["vote_id"]] = (motion, entry)
    return pairs


# The Clerk's floor proceedings, read as yan.stage.floor.parse_house_motions reads them and
# yan.ingest.house_motions_backfill.mart_rows and yan.export.movers.motion_entry make log lines
# of them (this script doesn't import yan; a test keeps the two the same).
CLERK_MOVER = re.compile(
    r"\b(?:Mr|Mrs|Ms|Miss)\. ([^.;]{1,60}?) (?:moved|called up motion No\. \d+,) (.+)$", re.IGNORECASE)
CLERK_MOTIONS = [
    ("suspend", r"to suspend the rules", r"that the House suspend the rules"),
    ("adjourn", r"that the House do now adjourn", r"to adjourn"),
    ("recommit", r"to recommit"),
    ("commit", r"to commit"),
    ("rise", r"that the Committee rise", r"that the Committee do now rise"),
    ("table", r"to (?:lay .+ on the )?table", r"to table"),
    ("refer", r"to refer"),
    ("reconsider", r"to reconsider"),
    ("discharge", r"to discharge", r"that the Committee .+ be discharged"),
    ("instruct", r"(?:that the House )?(?:to )?instruct"),
    ("concur", r"(?:that the House )?(?:to )?(?:agree|concur) (?:to|in) the Senate amendment"),
]
CLERK_ROLL_NUMBER = re.compile(r"\(Roll no\. (\d{1,5})\)")
# The Clerk's action code for "The House convened" (yan.stage.floor.HOUSE_CONVENED).
HOUSE_CONVENED = "H20100"


def clerk_motion_kind(words: str) -> str | None:
    """The kind of motion `words` make, as yan.stage.floor.motion_kind gives it."""
    for kind, *patterns in CLERK_MOTIONS:
        if any(re.match(p, words, re.IGNORECASE) for p in patterns):
            return kind
    return None


def _action_text(action) -> str:
    description = action.find("action_description")
    return " ".join("".join(description.itertext()).split()) if description is not None else ""


def _action_time(action) -> str | None:
    time = action.find("action_time")
    return time.get("for-search") if time is not None else None


def _day_starts(root) -> list[str | None]:
    """When each legislative day in a floor file began (yan.stage.floor._day_starts)."""
    actions = list(root.iterfind("floor_actions/floor_action"))
    starts = sorted(_action_time(a) for a in actions
                    if a.get("act-id") == HOUSE_CONVENED and _action_time(a)
                    and "starting a new legislative day" in _action_text(a).lower())
    if starts:
        return starts
    convened = sorted(_action_time(a) for a in actions if a.get("act-id") == HOUSE_CONVENED and _action_time(a))
    return [convened[0] if convened else None]


def _day_congresses(root, count: int) -> list[str | None]:
    """The Congress of each of a floor file's legislative days (yan.stage.floor._day_congresses)."""
    element = root.find("legislative_congress")
    value = element.get("congress") if element is not None else None
    if not value or ":" not in value:
        return [value] * count
    parts = value.split(":")
    ordered = sorted(parts, key=int) if all(p.isdecimal() for p in parts) else parts[::-1]
    return [ordered[0]] * (count - 1) + [ordered[-1]]


def _decimal(value: str | None) -> int | None:
    # isdecimal, not isdigit: "²" is a digit int() refuses.
    return int(value) if value and value.isdecimal() else None


def clerk_motion_lines(day: date, content: bytes) -> list[dict]:
    """The House floor motions log lines that the Clerk's floor proceedings for `day` give, as
    export logs them. Raises ValueError for a file parse_xml refuses or that isn't that day's."""
    root = parse_xml(content)
    # Ingest and staging date a file by its name; the Clerk's own date in it is the same, so a
    # file that says otherwise isn't the day's, and is refused rather than read as it.
    element = root.find("legislative_day")
    if element is None or element.get("date") != f"{day:%Y%m%d}":
        raise ValueError(f"isn't the floor proceedings for {day}")
    starts = _day_starts(root)
    congresses = _day_congresses(root, len(starts))
    lines = []
    for action in root.iterfind("floor_actions/floor_action"):
        text, at = _action_text(action), _action_time(action)
        mover = CLERK_MOVER.search(text)
        result = re.match(r"(?:On motion (.+)|Table (motion .+))$", text, re.IGNORECASE) if not mover else None
        if mover:
            kind = clerk_motion_kind(mover.group(2))
        elif result:
            kind = clerk_motion_kind(result.group(1)) if result.group(1) else "table"
        else:
            kind = None
        try:
            time = datetime.strptime(at, "%Y%m%dT%H:%M:%S") if at else None
        except ValueError:
            time = None
        # An ID that isn't the Clerk's number can't be in a log that passes motion_line_problems.
        if (kind is None or not MOTION_ACTION_ID.fullmatch(action.get("unique-id") or "") or time is None
                or (mover and not mover.group(1).strip())):
            continue
        congress = _decimal(congresses[max([0] + [n for n, s in enumerate(starts) if s and at >= s])])
        roll = CLERK_ROLL_NUMBER.search(text) if result else None
        vote_id = None
        if roll and congress is not None:
            session = min(day.year - (1787 + 2 * congress) + 1, 2)
            vote_id = f"h{congress}-{session}-{int(roll.group(1)):04d}"
        lines.append({
            "action_id": action.get("unique-id"), "congress": congress, "day": day.isoformat(),
            "time": time.isoformat(), "measure": _text(action, "action_item"),
            "line": "motion" if mover else "result", "motion": kind,
            "mover": mover.group(1).strip() if mover else None, "vote_id": vote_id,
        })
    return lines


def motion_days_to_confirm(movers: dict[str, dict], lines: list, committed: list | None) -> set[str]:
    """The days whose floor proceedings decide the pairing of each motion_by in `movers` (from
    check_vote_movers) and aren't settled by main's committed log (`committed`; None if there's
    none to read): those of its motion and result lines if either isn't in main's log as it is
    there, and those of every line of its motion's kind on its measure, timed from the motion on,
    that's new, changed or dropped since main's log, since a line added there or taken away could
    change which motion the result is paired with. No line before the motion can (a later motion
    of the kind replaces an open one), but any line after it can: the result line's time is the
    artifact's, so it bounds nothing (a result moved before a dropped motion would hide the
    drop, and a second result line for the vote pair it again). Lines unchanged from main's
    log are trusted as committed: they were checked when they landed, if their vote's motion_by
    was, and from MOTION_CORRECTION_WINDOW_DAYS on can't change (check_motion_lines)."""
    old = {(e["day"], e["action_id"]): e for e in committed or []}
    new = {(e["day"], e["action_id"]): e for e in lines}
    days = set()
    for claim in movers.values():
        motion, result = claim["motion"], claim["result"]
        for entry in (motion, result):
            if old.get((entry["day"], entry["action_id"])) != entry:
                days.add(entry["day"])
        key, start = motion_key(motion), motion["time"]
        for entries, other in ((new, old), (old, new)):
            for at, entry in entries.items():
                if motion_key(entry) == key and start <= entry["time"] and other.get(at) != entry:
                    days.add(entry["day"])
    return days


def confirm_motion_lines(movers: dict[str, dict], lines: list, committed: list | None,
                         deadline: float) -> list[str]:
    """Each motion_by in `movers` (from check_vote_movers) is paired with the same motion line
    when the log's lines of the days that decide it (motion_days_to_confirm) are replaced with
    those the Clerk's floor proceedings for those days give now, as export replaces the days of
    the files on hand (yan.export.movers.merge_motions): so the motion line's mover, the result
    line's roll call, and the lines after the motion that decide the pairing are the Clerk's, not
    only the artifact's. A line the Clerk added since the update job read the file comes after
    the lines export logged, so it can't change the pairing of a vote that job saw."""
    days = motion_days_to_confirm(movers, lines, committed)
    if not days:
        return []
    problems, official = [], []
    for day in sorted(days):
        url = HOUSE_DAY_URL.format(day=date.fromisoformat(day))
        try:
            official += clerk_motion_lines(date.fromisoformat(day), fetch_official(url, deadline))
        except (OSError, http.client.HTTPException, ValueError) as e:
            problems.append(f"house_floor_motions.json: official floor proceedings {url} can't be read "
                            f"({show(str(e) or type(e).__name__)})")
    if problems:
        return problems
    pairs = paired_motion_lines([e for e in lines if e["day"] not in days] + official)
    for vote_id, claim in sorted(movers.items()):
        found, motion = pairs.get(vote_id), claim["motion"]
        if found != motion:
            clerk = (f"a {found['motion']} motion by {show(found['mover'])} on {found['day']}" if found
                     else "no motion line")
            problems.append(f"out/votes/{vote_id}.json: motion_by: the motions log pairs this vote with a "
                            f"{motion['motion']} motion by {show(motion['mover'])} on {motion['day']}, the "
                            f"Clerk's floor proceedings with {clerk}")
    return problems


def mover_problems(vote_id: str, doc, pairs: dict[str, dict] | None) -> list[str]:
    """What's wrong with a vote file's `motion_by` and `amendment_by` (yan.export.movers), which
    name the member a vote page says made the motion or offered the amendment. Each has only the
    keys export writes, a Bioguide ID, and for motion_by a motion kind and day; `motion_by` is
    on a House vote, with the kind and day of the motion line the motions log pairs with the
    vote (`pairs`, from paired_motion_lines; None if the log can't be read). That the ID is the
    member the motion line names is checked against the vote's official file (check_official).
    A Senate vote's `amendment_by` (from Congress.gov; the Senate file names no sponsor) must be
    one of the vote's `positions`, as export writes it: that catches an ID that isn't a senator
    on the roll call, though not a wrong senator, nor a forged ID added to positions too."""
    if not isinstance(doc, dict):
        return []
    problems = []
    for field, keys in (("motion_by", {"bioguide_id", "motion", "day"}), ("amendment_by", {"bioguide_id"})):
        if field not in doc:
            continue
        found = doc[field]
        if not isinstance(found, dict) or set(found) != keys:
            problems.append(f"{field}: keys must be exactly {', '.join(sorted(keys))}")
            continue
        if not isinstance(found["bioguide_id"], str) or not MEMBER_ID.fullmatch(found["bioguide_id"]):
            problems.append(f"{field}: bioguide_id isn't a Bioguide ID")
        elif field == "amendment_by" and vote_id.startswith("s") and (
                not isinstance(doc.get("positions"), dict) or found["bioguide_id"] not in doc["positions"]):
            problems.append("amendment_by: the roll call doesn't list that member")
        if field == "motion_by" and not vote_id.startswith("h"):
            problems.append("motion_by: only a House vote has one")
    found = doc.get("motion_by")
    if problems or not isinstance(found, dict):
        return problems
    if not isinstance(found["motion"], str) or found["motion"] not in MOTION_KINDS:
        problems.append(f"motion_by: motion must be one of {', '.join(sorted(MOTION_KINDS))}")
    if not _is_date(found["day"]):
        problems.append("motion_by: day isn't a date")
    if problems or pairs is None:
        return problems
    motion = pairs.get(vote_id)
    if motion is None:
        return ["motion_by: the motions log pairs no motion line with this vote"]
    if (found["motion"], found["day"]) != (motion["motion"], motion["day"]):
        problems.append(f"motion_by: the motion line the motions log pairs with this vote is a "
                        f"{motion['motion']} motion on {motion['day']}")
    return problems


def check_vote_movers(vote_files: list[Path], motions_path: Path | None
                      ) -> tuple[list[str], dict[str, dict], dict[str, dict]]:
    """Every vote file's motion_by and amendment_by are the shape export writes and agree with
    the House floor motions log (mover_problems); each motion_by that does, with the Clerk's
    name on its motion line and the motion and result lines the log pairs with the vote:
    vote_id -> {"motion_by", "bioguide_id", "mover", "motion", "result"}; and each House
    amendment_by in a file that does: vote_id -> {"amendment_by", "bioguide_id"}."""
    lines = read_motion_lines(motions_path)[0] if motions_path and motions_path.exists() else None
    both = paired_lines(lines) if lines is not None else None
    pairs = {vote_id: motion for vote_id, (motion, _) in both.items()} if both is not None else None
    problems, claims, authors = [], {}, {}
    for path in sorted(vote_files):
        try:
            doc = load_json(path)
        except (OSError, UnicodeDecodeError, ValueError, RecursionError):
            continue  # check_json reports it
        found = mover_problems(path.stem, doc, pairs)
        problems += [f"{path.name}: {p}" for p in found]
        if not found and pairs is not None and isinstance(doc, dict) and "motion_by" in doc:
            motion, result = both[path.stem]
            claims[path.stem] = {"motion_by": doc["motion_by"], "bioguide_id": doc["motion_by"]["bioguide_id"],
                                 "mover": motion["mover"], "motion": motion, "result": result}
        if not found and path.stem.startswith("h") and isinstance(doc, dict) and "amendment_by" in doc:
            authors[path.stem] = {"amendment_by": doc["amendment_by"],
                                  "bioguide_id": doc["amendment_by"]["bioguide_id"]}
    return problems, claims, authors


def changed_movers(claims: dict[str, dict], committed_votes: Path, field: str = "motion_by") -> dict[str, dict]:
    """The claims (from check_vote_movers) whose `field` (motion_by or amendment_by) isn't the
    one in main's committed vote file, or that main has no file for."""
    return {vote_id: claim for vote_id, claim in claims.items()
            if _committed_claim(vote_id, committed_votes, field) != claim[field]}


def new_members(claims: dict[str, dict], committed_votes: Path, field: str = "motion_by") -> set[str]:
    """The votes of the claims (from changed_movers) whose `field` names a member that main's
    committed vote file doesn't: it has no `field`, or one without that bioguide_id, or main
    has no file for the vote, or one that can't be read."""
    def committed_member(vote_id):
        committed = _committed_claim(vote_id, committed_votes, field)
        return committed.get("bioguide_id") if isinstance(committed, dict) else None
    return {vote_id for vote_id, claim in claims.items() if committed_member(vote_id) != claim["bioguide_id"]}


def _committed_claim(vote_id: str, committed_votes: Path, field: str):
    """A vote's `field` in main's committed vote file: None if it has none, or main has no
    file for the vote, or it can't be read."""
    committed_path = committed_votes / f"{vote_id}.json"
    try:
        committed = load_json(committed_path) if committed_path.exists() else None
    except (OSError, UnicodeDecodeError, ValueError, RecursionError):
        committed = None
    return committed.get(field) if isinstance(committed, dict) else None


def check_senate_actions(path: Path, committed_path: Path | None = None) -> list[str]:
    """The log of Senate actions without a roll call is the shape export writes, so the
    site build, and the next export, which reads it back, can use it; and it keeps the
    committed entries export keeps (check_senate_actions_kept)."""
    actions, problems = read_senate_actions(path)
    if actions is None:
        return problems
    return check_senate_actions_kept(actions, committed_path) if committed_path else []


# A sitting's keys and their types (yan.export.floor.session_days_document).
# congress is null when a floor file's value doesn't parse (try_cast in staging).
SESSION_DAY_FIELDS = {
    "date": str, "congress": (int, type(None)), "convened_at": str, "adjourned_at": (str, type(None)),
    "pro_forma": (bool, type(None)),
}
# The first day of the earliest Congress the pipeline ingests, the 119th
# (yan.config.CONGRESSES): no logged sitting can be older.
FIRST_SESSION_DAY = date(2025, 1, 3)


def _is_datetime(value) -> bool:
    """An ISO date and time with a UTC offset, as export writes (Eastern offset)."""
    if not (isinstance(value, str) and re.fullmatch(r"[0-9T:+.\-]+", value)):
        return False
    try:
        return datetime.fromisoformat(value).utcoffset() is not None
    except ValueError:
        return False


def session_day_problems(entry) -> list[str]:
    """What's wrong with one sitting, against the shape export writes."""
    if not isinstance(entry, dict) or set(entry) != set(SESSION_DAY_FIELDS):
        return [f"keys must be exactly {', '.join(sorted(SESSION_DAY_FIELDS))}"]
    problems = [f"{k} has the wrong type" for k, kind in SESSION_DAY_FIELDS.items()
                if not isinstance(entry[k], kind) or (k == "congress" and isinstance(entry[k], bool))]
    if problems:
        return problems
    if not _is_date(entry["date"]):
        problems.append("date isn't a date")
    for field in ("convened_at", "adjourned_at"):
        if entry[field] is not None and not _is_datetime(entry[field]):
            problems.append(f"{field} isn't a date and time with an offset")
    return problems


def read_session_days(path: Path) -> tuple[dict | None, list[str]]:
    """The session-day log by chamber, or None and the problems if the file or any
    sitting isn't the shape export writes."""
    try:
        doc = load_json(path)
    except (OSError, UnicodeDecodeError, ValueError, RecursionError):
        return None, []  # check_json reports it
    if (not isinstance(doc, dict) or set(doc) != set(CHAMBERS)
            or not all(isinstance(doc[c], list) for c in CHAMBERS)):
        return None, [f'{path.name}: must be {{"house": [...], "senate": [...]}}']
    problems = [f"{path.name}: {chamber} entry {i}: {p}"
                for chamber in CHAMBERS for i, entry in enumerate(doc[chamber])
                for p in session_day_problems(entry)]
    return (doc if not problems else None), problems


def session_days_out_of_range(log: dict) -> list[str]:
    """Sittings dated before FIRST_SESSION_DAY or after tomorrow (UTC, so any time zone's
    today passes). A date once committed must be kept, so a bogus one let in would be
    locked in; this stops it at the door."""
    latest = datetime.now(timezone.utc).date() + timedelta(days=1)
    problems = []
    for chamber in CHAMBERS:
        bad = sorted(e["date"] for e in log[chamber]
                     if not FIRST_SESSION_DAY <= date.fromisoformat(e["date"]) <= latest)
        if bad:
            problems.append(f"session_days.json: {len(bad)} {chamber} "
                            f"{'date' if len(bad) == 1 else 'dates'} out of range (e.g. {bad[0]})")
    return problems


def check_session_days(path: Path, committed_path: Path | None = None) -> list[str]:
    """The session-day log is the shape export writes, with dates in range, and keeps every
    date already committed: export replaces a sitting on a date the floor files cover but
    never drops a date (merge_session_days), so a missing date means the log was rewritten."""
    log, problems = read_session_days(path)
    if log is None:
        return problems
    problems = session_days_out_of_range(log)
    if not committed_path or not committed_path.exists():
        return problems
    old, old_problems = read_session_days(committed_path)
    if old is None:
        return problems + ([f"committed {p}" for p in old_problems]
                           or [f"committed {committed_path.name}: can't be read"])
    for chamber in CHAMBERS:
        kept = {e["date"] for e in log[chamber]}
        dropped = sorted({e["date"] for e in old[chamber]} - kept)
        if dropped:
            problems.append(f"session_days.json: {len(dropped)} committed {chamber} "
                            f"{'date' if len(dropped) == 1 else 'dates'} dropped (e.g. {dropped[0]})")
    return problems


# A day's keys and their types (yan.export.senate_log.voice_confirmation_days).
VOICE_CONFIRMATION_FIELDS = {
    "date": str, "congress": int, "nominations": int, "nominees": int,
    "military_nominations": int, "military_nominees": int, "floor_log_url": str,
}
# The count covers the days the Senate met from this day on (senate.gov had no earlier
# floor logs when it began: yan.ingest.senate_confirmations_backfill).
FIRST_CONFIRMATION_DAY = date(2026, 1, 3)
# Caps on one day's counts, far above any so far (148 nominations, 6,859 people), so a
# broken or tampered export can't put an absurd number on the page.
MAX_DAY_NOMINATIONS = 10_000
MAX_DAY_NOMINEES = 1_000_000


def voice_confirmation_problems(entry) -> list[str]:
    """What's wrong with one day, against the shape export writes."""
    if not isinstance(entry, dict) or set(entry) != set(VOICE_CONFIRMATION_FIELDS):
        return [f"keys must be exactly {', '.join(sorted(VOICE_CONFIRMATION_FIELDS))}"]
    problems = [f"{k} has the wrong type" for k, kind in VOICE_CONFIRMATION_FIELDS.items()
                if not isinstance(entry[k], kind) or isinstance(entry[k], bool)]
    if problems:
        return problems
    if not _is_date(entry["date"]):
        return ["date isn't a date"]
    day = date.fromisoformat(entry["date"])
    if not FIRST_CONFIRMATION_DAY <= day <= datetime.now(timezone.utc).date() + timedelta(days=1):
        problems.append("date out of range")
    # Every day listed has a nomination; each names at least one person, and the military
    # ones are among them.
    if not (1 <= entry["nominations"] <= entry["nominees"]
            and entry["nominations"] <= MAX_DAY_NOMINATIONS and entry["nominees"] <= MAX_DAY_NOMINEES
            and 0 <= entry["military_nominations"] <= entry["nominations"]
            and entry["military_nominations"] <= entry["military_nominees"] <= entry["nominees"]
            and entry["nominees"] - entry["military_nominees"] >= entry["nominations"] - entry["military_nominations"]):
        problems.append("counts don't add up")
    # The site links it: only the day's own senate.gov floor log.
    if entry["floor_log_url"] != f"https://www.senate.gov/legislative/LIS/floor_activity/{day:%m_%d_%Y}_Senate_Floor.xml":
        problems.append("floor_log_url isn't the day's senate.gov floor log")
    return problems


def read_voice_confirmations(path: Path) -> tuple[list | None, list[str]]:
    """The voice-vote confirmations log's days, or None and the problems if the file or any
    day isn't the shape export writes."""
    try:
        doc = load_json(path)
    except (OSError, UnicodeDecodeError, ValueError, RecursionError):
        return None, []  # check_json reports it
    if not isinstance(doc, dict) or set(doc) != {"days"} or not isinstance(doc["days"], list):
        return None, [f'{path.name}: must be {{"days": [...]}}']
    problems = [f"{path.name}: entry {i}: {p}"
                for i, entry in enumerate(doc["days"]) for p in voice_confirmation_problems(entry)]
    if not problems and len({e["date"] for e in doc["days"]}) != len(doc["days"]):
        problems.append(f"{path.name}: a date is listed twice")
    return (doc["days"] if not problems else None), problems


def check_voice_confirmations(path: Path, committed_path: Path | None = None) -> list[str]:
    """The voice-vote confirmations log is the shape export writes, and keeps its committed
    days as logged. As for Senate actions (check_senate_actions_kept), export replaces a day
    the floor log on hand still covers, so only days more than SENATE_CORRECTION_WINDOW_DAYS
    before the newest must be kept unchanged."""
    days, problems = read_voice_confirmations(path)
    if days is None:
        return problems
    if not committed_path or not committed_path.exists():
        return []
    old, old_problems = read_voice_confirmations(committed_path)
    if old is None:
        return [f"committed {p}" for p in old_problems] or [f"committed {committed_path.name}: can't be read"]
    if not old:
        return []
    kept = {d["date"]: d for d in days}
    newest = max(date.fromisoformat(d["date"]) for d in old + days)
    cutoff = newest - timedelta(days=SENATE_CORRECTION_WINDOW_DAYS)
    older = [d for d in old if date.fromisoformat(d["date"]) < cutoff]
    dropped = [d for d in older if d["date"] not in kept]
    changed = [d for d in older if d["date"] in kept and kept[d["date"]] != d]
    for entries, what in ((dropped, "dropped"), (changed, "changed")):
        if entries:
            problems.append(f"{path.name}: {len(entries)} committed "
                            f"{'day' if len(entries) == 1 else 'days'} from more than "
                            f"{SENATE_CORRECTION_WINDOW_DAYS} days before the newest one {what} "
                            f"(e.g. {entries[0]['date']!r})")
    return problems


def check_confirmation_days_sat(days: list, log: dict) -> list[str]:
    """Each day in the voice-vote confirmations log is a day the Senate sat, per session_days.json:
    the count comes from that day's floor log, so a day with no sitting means one of the two
    files is wrong."""
    sat = {e["date"] for e in log["senate"]}
    missing = sorted(d["date"] for d in days if d["date"] not in sat)
    if not missing:
        return []
    return [f"senate_voice_confirmations.json: {len(missing)} "
            f"{'day' if len(missing) == 1 else 'days'} not a Senate sitting in session_days.json "
            f"(e.g. {missing[0]!r})"]


# An outcome's keys and their types (yan.export.laws.laws_document).
OUTCOME_FIELDS = {
    "outcome_id": str, "outcome": str, "outcome_date": str, "congress": int, "bill_type": str,
    "bill_number": str, "measure_label": str, "title": (str, type(None)), "law_type": (str, type(None)),
    "law_number": (str, type(None)), "over_veto": bool, "congress_gov_url": (str, type(None)),
    "vote_id": (str, type(None)),
}
OUTCOMES = {"became_law", "vetoed", "pocket_vetoed"}
LAW_TYPES = {"public", "private"}
LAW_NUMBER = re.compile(r"\d+-\d+", re.ASCII)
MAX_TITLE = 2000
CONGRESS_GOV = "https://www.congress.gov/"
# Line breaks, other control characters and bidirectional overrides; a no-break space is fine.
NOT_ONE_LINE = re.compile("[\\x00-\\x1f\\x7f-\\x9f\\u2028\\u2029\\u202a-\\u202e\\u2066-\\u2069]")


def one_line(text: str) -> bool:
    """Text the bot can post as part of one line, as it appears (yan.bot.laws.one_line)."""
    return not NOT_ONE_LINE.search(text)


def outcome_problems(entry) -> list[str]:
    """What's wrong with one entry, against the shape export writes (the site lists it and
    the bot posts from it)."""
    if not isinstance(entry, dict) or set(entry) != set(OUTCOME_FIELDS):
        return [f"keys must be exactly {', '.join(sorted(OUTCOME_FIELDS))}"]
    problems = [f"{k} has the wrong type" for k, kind in OUTCOME_FIELDS.items()
                if not isinstance(entry[k], kind) or (isinstance(entry[k], bool) and kind is not bool)]
    if problems:
        return problems
    if entry["outcome"] not in OUTCOMES:
        problems.append(f"outcome must be one of {', '.join(sorted(OUTCOMES))}")
    if not _is_date(entry["outcome_date"]):
        problems.append("outcome_date isn't a date")
    if entry["law_type"] is not None and entry["law_type"] not in LAW_TYPES:
        problems.append(f"law_type must be one of {', '.join(sorted(LAW_TYPES))} or null")
    if entry["law_number"] is not None and not LAW_NUMBER.fullmatch(entry["law_number"]):
        problems.append("law_number isn't a number like 119-45")
    if entry["vote_id"] is not None and not VOTE_ID.fullmatch(entry["vote_id"]):
        problems.append("vote_id isn't a vote ID")
    # The bot posts these, so an entry must be what its measure says it is, in one line.
    if not problems and entry["outcome_id"] != f"{entry['congress']}-{entry['bill_type']}-{entry['bill_number']}:{entry['outcome']}":
        problems.append("outcome_id doesn't match its congress, bill_type, bill_number and outcome")
    problems += measure_text_problems(entry)
    return problems


def measure_text_problems(entry) -> list[str]:
    """A laws_and_vetoes.json entry's title, citation and Congress.gov link (both lists)."""
    problems = []
    for field in ("title", "measure_label"):
        if entry[field] is not None and (not one_line(entry[field]) or len(entry[field]) > MAX_TITLE):
            problems.append(f"{field} must be one line of printable text, at most {MAX_TITLE} characters")
    if entry["congress_gov_url"] is not None and not entry["congress_gov_url"].startswith(CONGRESS_GOV):
        problems.append(f"congress_gov_url must start with {CONGRESS_GOV}")
    return problems


# A measure awaiting the President's action (yan.export.laws.awaiting_document).
AWAITING_FIELDS = {
    "bill_id": str, "congress": int, "bill_type": str, "bill_number": str, "measure_label": str,
    "presented_date": str, "deadline_date": str, "title": (str, type(None)),
    "congress_gov_url": (str, type(None)), "vote_id": (str, type(None)),
}
# Only bills and joint resolutions go to the President.
PRESENTED_TYPES = {"hr", "s", "hjres", "sjres"}


def awaiting_problems(entry) -> list[str]:
    """What's wrong with one "awaiting" entry, against the shape export writes."""
    if not isinstance(entry, dict) or set(entry) != set(AWAITING_FIELDS):
        return [f"keys must be exactly {', '.join(sorted(AWAITING_FIELDS))}"]
    problems = [f"{k} has the wrong type" for k, kind in AWAITING_FIELDS.items()
                if not isinstance(entry[k], kind) or isinstance(entry[k], bool)]
    if problems:
        return problems
    if entry["bill_type"] not in PRESENTED_TYPES:
        problems.append(f"bill_type must be one of {', '.join(sorted(PRESENTED_TYPES))}")
    for field in ("presented_date", "deadline_date"):
        if not _is_date(entry[field]):
            problems.append(f"{field} isn't a date")
    if not problems and not entry["presented_date"] < entry["deadline_date"]:
        problems.append("deadline_date must be after presented_date")
    if entry["vote_id"] is not None and not VOTE_ID.fullmatch(entry["vote_id"]):
        problems.append("vote_id isn't a vote ID")
    if entry["bill_id"] != f"{entry['congress']}-{entry['bill_type']}-{entry['bill_number']}":
        problems.append("bill_id doesn't match its congress, bill_type and bill_number")
    problems += measure_text_problems(entry)
    return problems


def read_outcomes(path: Path) -> tuple[list | None, list | None, list[str]]:
    """laws_and_vetoes.json's outcomes and measures awaiting the President, or None for each
    and the problems if the file or any entry isn't the shape export writes."""
    try:
        doc = load_json(path)
    except (OSError, UnicodeDecodeError, ValueError, RecursionError):
        return None, None, []  # check_json reports it
    if (not isinstance(doc, dict) or set(doc) != {"outcomes", "awaiting"}
            or not isinstance(doc["outcomes"], list) or not isinstance(doc["awaiting"], list)):
        return None, None, [f'{path.name}: must be {{"outcomes": [...], "awaiting": [...]}}']
    problems = [f"{path.name}: entry {i}: {p}"
                for i, entry in enumerate(doc["outcomes"]) for p in outcome_problems(entry)]
    problems += [f"{path.name}: awaiting {i}: {p}"
                 for i, entry in enumerate(doc["awaiting"]) for p in awaiting_problems(entry)]
    if problems:
        return None, None, problems
    return doc["outcomes"], doc["awaiting"], []


# bill_funnel.json (yan.export.laws.bill_funnel_document). The first three top-level
# values are null, with no stages, before the first BILLSTATUS download.
FUNNEL_NEWEST = {"newest_congress": int, "as_of_date": str, "days_into_term": int}
FUNNEL_FIELDS = {
    "funnel_id": str, "congress": int, "measure_group": str, "stage": str, "stage_order": int,
    "measures": int, "measures_at_same_point": int, "term_start_date": str, "same_point_date": str,
}
# The steps in order, and the last one each measure group can reach (bill_funnel mart).
FUNNEL_STAGES = ("introduced", "past_committee", "passed_one_chamber", "passed_both_chambers", "became_law")
FUNNEL_GROUPS = {"bills": 5, "concurrent_resolutions": 4, "simple_resolutions": 3}
# Far above any Congress's measures (under 20,000 bills); a huge count breaks the site's percentages.
MAX_FUNNEL_COUNT = 1_000_000


def funnel_stage_problems(entry) -> list[str]:
    """What's wrong with one step's counts, against the shape export writes."""
    if not isinstance(entry, dict) or set(entry) != set(FUNNEL_FIELDS):
        return [f"keys must be exactly {', '.join(sorted(FUNNEL_FIELDS))}"]
    problems = [f"{k} has the wrong type" for k, kind in FUNNEL_FIELDS.items()
                if not isinstance(entry[k], kind) or isinstance(entry[k], bool)]
    if problems:
        return problems
    group, stage, order = entry["measure_group"], entry["stage"], entry["stage_order"]
    if group not in FUNNEL_GROUPS:
        problems.append(f"measure_group must be one of {', '.join(FUNNEL_GROUPS)}")
    if stage not in FUNNEL_STAGES:
        problems.append(f"stage must be one of {', '.join(FUNNEL_STAGES)}")
    elif order != FUNNEL_STAGES.index(stage) + 1:
        problems.append("stage_order doesn't match stage")
    elif order > FUNNEL_GROUPS.get(group, order):
        problems.append("stage isn't one its measure_group can reach")
    for field in ("measures", "measures_at_same_point"):
        if not 0 <= entry[field] <= MAX_FUNNEL_COUNT:
            problems.append(f"{field} is out of range")
    for field in ("term_start_date", "same_point_date"):
        if not _is_date(entry[field]):
            problems.append(f"{field} isn't a date")
    if not problems and entry["funnel_id"] != f"{entry['congress']}-{group}:{stage}":
        problems.append("funnel_id doesn't match its congress, measure_group and stage")
    return problems


def check_bill_funnel(path: Path) -> list[str]:
    """The bill funnel is the shape export writes, so the site build can use it."""
    try:
        doc = load_json(path)
    except (OSError, UnicodeDecodeError, ValueError, RecursionError):
        return []  # check_json reports it
    keys = {*FUNNEL_NEWEST, "stages"}
    if not isinstance(doc, dict) or set(doc) != keys or not isinstance(doc["stages"], list):
        return [f"{path.name}: keys must be exactly {', '.join(sorted(keys))}, with stages a list"]
    problems = [f"{path.name}: stage {i}: {p}"
                for i, entry in enumerate(doc["stages"]) for p in funnel_stage_problems(entry)]
    if not doc["stages"]:
        return problems + [f"{path.name}: {k} must be null with no stages"
                           for k in FUNNEL_NEWEST if doc[k] is not None]
    wrong = [k for k, kind in FUNNEL_NEWEST.items() if not isinstance(doc[k], kind) or isinstance(doc[k], bool)]
    problems += [f"{path.name}: {k} has the wrong type" for k in wrong]
    if "as_of_date" not in wrong and not _is_date(doc["as_of_date"]):
        problems.append(f"{path.name}: as_of_date isn't a date")
    if not problems and doc["newest_congress"] not in {e["congress"] for e in doc["stages"]}:
        problems.append(f"{path.name}: newest_congress has no stages")
    return problems


# trends.json, {"months": [...]} (yan.export.json_export, from the vote_trends_monthly mart).
TREND_FIELDS = (
    "congress", "chamber", "month", "roll_calls", "both_majorities_votes", "majorities_opposed_votes",
    "majorities_agreed_votes", "member_positions", "not_voting_positions", "margin_votes", "margin_1_votes",
    "margin_2_5_votes", "margin_6_10_votes", "margin_11_25_votes", "margin_over_25_votes",
)
TREND_COUNTS = TREND_FIELDS[3:]
# Each part, and the whole it is counted from.
TREND_PARTS = {"both_majorities_votes": "roll_calls", "not_voting_positions": "member_positions",
               "margin_votes": "roll_calls"}
# The margin ranges, which add up to margin_votes.
TREND_MARGINS = ("margin_1_votes", "margin_2_5_votes", "margin_6_10_votes", "margin_11_25_votes", "margin_over_25_votes")
# Far above any month's member positions (about 30 roll calls a day for 31 days, 441 seats).
MAX_TREND_COUNT = 1_000_000


def trend_month_problems(entry) -> list[str]:
    """What's wrong with one month's counts, against the shape export writes."""
    if not isinstance(entry, dict) or set(entry) != set(TREND_FIELDS):
        return [f"keys must be exactly {', '.join(sorted(TREND_FIELDS))}"]
    ints = ("congress", *TREND_COUNTS)
    problems = [f"{k} has the wrong type" for k in ints
                if not isinstance(entry[k], int) or isinstance(entry[k], bool)]
    problems += [f"{k} has the wrong type" for k in ("chamber", "month") if not isinstance(entry[k], str)]
    if problems:
        return problems
    if entry["chamber"] not in ("house", "senate"):
        problems.append("chamber must be house or senate")
    if not _is_date(entry["month"]) or not entry["month"].endswith("-01"):
        problems.append("month isn't the first day of a month")
    problems += [f"{k} is out of range" for k in TREND_COUNTS if not 0 <= entry[k] <= MAX_TREND_COUNT]
    if problems:
        return problems
    if entry["roll_calls"] < 1:
        problems.append("roll_calls must be at least 1")
    problems += [f"{part} is more than {whole}" for part, whole in TREND_PARTS.items() if entry[part] > entry[whole]]
    if entry["majorities_opposed_votes"] + entry["majorities_agreed_votes"] != entry["both_majorities_votes"]:
        problems.append("majorities_opposed_votes and majorities_agreed_votes don't add up to both_majorities_votes")
    if sum(entry[k] for k in TREND_MARGINS) != entry["margin_votes"]:
        problems.append("the margin ranges don't add up to margin_votes")
    return problems


def check_trends(path: Path) -> list[str]:
    """The monthly trends are the shape export writes, so the site build can use them."""
    try:
        doc = load_json(path)
    except (OSError, UnicodeDecodeError, ValueError, RecursionError):
        return []  # check_json reports it
    if not isinstance(doc, dict) or set(doc) != {"months"} or not isinstance(doc["months"], list):
        return [f'{path.name}: must be {{"months": [...]}}']
    problems = [f"{path.name}: month {i}: {p}"
                for i, entry in enumerate(doc["months"]) for p in trend_month_problems(entry)]
    if not problems:
        seen = [(e["congress"], e["chamber"], e["month"]) for e in doc["months"]]
        if len(seen) != len(set(seen)):
            problems.append(f"{path.name}: a Congress, chamber and month is listed more than once")
    return problems


# bills/{bill_id}.json (yan.export.bill_versions.bill_versions_documents): a measure's text
# versions and CRS summaries. The site links each text version and inserts each summary as HTML.
BILL_KEYS = {"bill_id", "text_versions", "summaries"}
# A version Congress.gov names no type for has a null version (the staging test only warns); the
# site leaves it out.
BILL_TEXT_FIELDS = {"version": (str, type(None)), "date": (str, type(None)), "text_url": (str, type(None)),
                    "pdf_url": (str, type(None))}
BILL_SUMMARY_FIELDS = {"version": (str, type(None)), "version_code": (str, type(None)),
                       "date": (str, type(None)), "same_as_previous": bool, "html": (str, type(None))}
# The links the bill_text_versions mart keeps (any other becomes null), with no ASCII control
# characters; bill_text_problems also requires one_line, which refuses the others.
BILL_TEXT_URL = re.compile(r'https://www\.(congress|govinfo)\.gov/[^\x00-\x20\x7f\s"<>]*', re.ASCII)
# The tags yan.export.summary_html.clean keeps (ALLOWED), always bare. It escapes every other < and >,
# so once these are taken out none is left.
SUMMARY_TAGS = ("p", "ul", "ol", "li", "strong", "em", "b", "i", "br", "sub", "sup")
SUMMARY_TAG = re.compile(f"</?(?:{'|'.join(SUMMARY_TAGS)})>")


def label_problems(entry, fields) -> list[str]:
    """Label fields (version names and codes) that aren't one line of printable text of sane length."""
    return [f"{f} must be one line of printable text, at most {MAX_TITLE} characters"
            for f in fields
            if entry[f] is not None and (not one_line(entry[f]) or len(entry[f]) > MAX_TITLE)]


def bill_text_problems(entry) -> list[str]:
    """What's wrong with one text version, against the shape export writes."""
    if not isinstance(entry, dict) or set(entry) != set(BILL_TEXT_FIELDS):
        return [f"keys must be exactly {', '.join(sorted(BILL_TEXT_FIELDS))}"]
    problems = [f"{k} has the wrong type" for k, kind in BILL_TEXT_FIELDS.items() if not isinstance(entry[k], kind)]
    if problems:
        return problems
    if entry["date"] is not None and not _is_date(entry["date"]):
        problems.append("date isn't a date")
    problems += label_problems(entry, ("version",))
    for field in ("text_url", "pdf_url"):
        if entry[field] is not None and not (BILL_TEXT_URL.fullmatch(entry[field]) and one_line(entry[field])):
            problems.append(f"{field} isn't an https link on www.congress.gov or www.govinfo.gov")
    return problems


def bill_summary_problems(entry) -> list[str]:
    """What's wrong with one CRS summary, against the shape export writes."""
    if not isinstance(entry, dict) or set(entry) != set(BILL_SUMMARY_FIELDS):
        return [f"keys must be exactly {', '.join(sorted(BILL_SUMMARY_FIELDS))}"]
    problems = [f"{k} has the wrong type" for k, kind in BILL_SUMMARY_FIELDS.items() if not isinstance(entry[k], kind)]
    if problems:
        return problems
    if entry["date"] is not None and not _is_date(entry["date"]):
        problems.append("date isn't a date")
    problems += label_problems(entry, ("version", "version_code"))
    html = entry["html"]
    if entry["same_as_previous"] and html is not None:
        problems.append("html must be null when same_as_previous")
    if html is not None and (not html or re.search("[<>]", SUMMARY_TAG.sub("", html))):
        problems.append(f"html must use only the bare tags {', '.join(SUMMARY_TAGS)}")
    return problems


def check_bill(path: Path) -> list[str]:
    """A bill file is the shape export writes, for the bill its name gives, with only official
    links and summary HTML in the allowed tags. The mart and export already ensure both, and the
    site checks again, but they run in the job that runs third-party code."""
    try:
        doc = load_json(path)
    except (OSError, UnicodeDecodeError, ValueError, RecursionError):
        return []  # check_json reports it
    name = f"out/bills/{path.name}"
    if (not isinstance(doc, dict) or set(doc) != BILL_KEYS
            or not isinstance(doc["text_versions"], list) or not isinstance(doc["summaries"], list)):
        return [f"{name}: keys must be exactly {', '.join(sorted(BILL_KEYS))}, with lists of versions and summaries"]
    problems = [] if doc["bill_id"] == path.stem else [f"{name}: bill_id isn't the file's"]
    problems += [f"{name}: text version {i}: {p}"
                 for i, entry in enumerate(doc["text_versions"]) for p in bill_text_problems(entry)]
    problems += [f"{name}: summary {i}: {p}"
                 for i, entry in enumerate(doc["summaries"]) for p in bill_summary_problems(entry)]
    return problems


LOBBYING_KEYS = {"bill_id", "congress", "organization_count", "filing_count", "first_quarter", "last_quarter",
                 "congress_measure_count", "congress_median_organizations", "quarters"}
LOBBYING_QUARTER_KEYS = {"year", "quarter", "organization_count", "filing_count", "filings"}
LOBBYING_FILING_KEYS = {"client_name", "registrant_name", "filing_type", "posted_date", "filing_url"}
# A filing's link, as stg_lda__filings builds it from the filing's ID.
LDA_FILING_URL = re.compile(
    r"https://lda\.gov/filings/public/filing/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/print/",
    re.ASCII)
LDA_FILING_TYPE = re.compile(r"(?:Q[1-4]|[1-4][AT@])Y?", re.ASCII)


def _count(value) -> bool:
    return type(value) is int and value >= 0


def _year_quarter(value) -> bool:
    return (isinstance(value, dict) and set(value) == {"year", "quarter"}
            and type(value["year"]) is int and type(value["quarter"]) is int and 1 <= value["quarter"] <= 4)


def lobbying_filing_problems(entry) -> list[str]:
    """What's wrong with one listed report, against the shape export writes."""
    if not isinstance(entry, dict) or set(entry) != LOBBYING_FILING_KEYS:
        return [f"keys must be exactly {', '.join(sorted(LOBBYING_FILING_KEYS))}"]
    problems = [f"{k} has the wrong type" for k in LOBBYING_FILING_KEYS
                if entry[k] is not None and not isinstance(entry[k], str)]
    if problems:
        return problems
    problems += label_problems(entry, ("client_name", "registrant_name"))
    if entry["filing_type"] is not None and not LDA_FILING_TYPE.fullmatch(entry["filing_type"]):
        problems.append("filing_type isn't a quarterly report type")
    if entry["posted_date"] is not None and not _is_date(entry["posted_date"]):
        problems.append("posted_date isn't a date")
    if entry["filing_url"] is not None and not LDA_FILING_URL.fullmatch(entry["filing_url"]):
        problems.append("filing_url isn't a filing's link on lda.gov")
    return problems


def check_lobbying(path: Path) -> list[str]:
    """A lobbying file is the shape export writes, for the bill its name gives, with counts that
    are whole numbers and only LDA.gov filing links. Export already ensures it, and the site
    checks again, but they run in the job that runs third-party code."""
    try:
        doc = load_json(path)
    except (OSError, UnicodeDecodeError, ValueError, RecursionError):
        return []  # check_json reports it
    name = f"out/lobbying/{path.name}"
    if not isinstance(doc, dict) or set(doc) != LOBBYING_KEYS or not isinstance(doc["quarters"], list):
        return [f"{name}: keys must be exactly {', '.join(sorted(LOBBYING_KEYS))}, with a list of quarters"]
    problems = [] if doc["bill_id"] == path.stem else [f"{name}: bill_id isn't the file's"]
    if type(doc["congress"]) is not int:
        problems.append(f"{name}: congress isn't a whole number")
    problems += [f"{name}: {k} isn't a count" for k in ("organization_count", "filing_count", "congress_measure_count")
                 if not _count(doc[k])]
    problems += [f"{name}: {k} isn't a year and quarter" for k in ("first_quarter", "last_quarter")
                 if not _year_quarter(doc[k])]
    median = doc["congress_median_organizations"]
    if type(median) not in (int, float) or median != median or median < 0:
        problems.append(f"{name}: congress_median_organizations isn't a number")
    for i, q in enumerate(doc["quarters"]):
        if not isinstance(q, dict) or set(q) != LOBBYING_QUARTER_KEYS or not isinstance(q["filings"], list):
            problems.append(f"{name}: quarter {i}: keys must be exactly {', '.join(sorted(LOBBYING_QUARTER_KEYS))}")
            continue
        if not _year_quarter({"year": q["year"], "quarter": q["quarter"]}):
            problems.append(f"{name}: quarter {i}: year or quarter isn't valid")
        problems += [f"{name}: quarter {i}: {k} isn't a count" for k in ("organization_count", "filing_count")
                     if not _count(q[k])]
        problems += [f"{name}: quarter {i}: filing {j}: {p}"
                     for j, entry in enumerate(q["filings"]) for p in lobbying_filing_problems(entry)]
    return problems


def load_json_ok(path: Path) -> bool:
    """Whether the file parses as JSON (check_json reports one that doesn't)."""
    try:
        load_json(path)
    except (OSError, UnicodeDecodeError, ValueError, RecursionError):
        return False
    return True


def read_vote_rows(path: Path) -> dict | None:
    """votes.json's rows by vote ID, or None if the file isn't the shape export writes, each
    row with its own vote ID (check_json reports an unreadable one; there are then no rows to
    compare with). A repeated ID would let one row hide another from changed_tallies."""
    try:
        doc = load_json(path)
    except (OSError, UnicodeDecodeError, ValueError, RecursionError):
        return None
    rows = doc.get("votes") if isinstance(doc, dict) else None
    if not isinstance(rows, list) or not all(isinstance(r, dict) and isinstance(r.get("vote_id"), str)
                                             and VOTE_ID.fullmatch(r["vote_id"]) for r in rows):
        return None
    by_id = {r["vote_id"]: r for r in rows}
    return by_id if len(by_id) == len(rows) else None


def check_measure_votes(root: Path, vote_files: list[Path], entries: list, name: str,
                        rows: dict | None = None) -> list[str]:
    """Each entry's vote_id (null when the measure has no roll call here) is an exported
    vote on the entry's own measure, as export links the measure's latest roll call, so
    the site and the bot never link a law to another measure's vote. `entries` have
    passed their shape check. `rows` is votes.json by vote ID: the vote must be listed
    there and its file must say what that row says, so a vote file can't vouch for itself.
    Both come from the same artifact, so this catches export bugs and a vote file that
    disagrees with the list, not a crafted pair that agree."""
    by_id = {f.stem: f for f in vote_files}
    problems = []
    for i, entry in enumerate(entries):
        vote_id = entry["vote_id"]
        if vote_id is None:
            continue
        if vote_id not in by_id:
            problems.append(f"{name}: entry {i}: vote_id {vote_id} has no out/votes/{vote_id}.json")
            continue
        try:
            vote = load_json(by_id[vote_id]).get("vote")
        except (UnicodeDecodeError, ValueError, RecursionError, AttributeError):
            continue  # check_json reports it
        measure = (entry["congress"], entry["bill_type"], entry["bill_number"])
        if not isinstance(vote, dict) or (vote.get("congress"), vote.get("bill_type"),
                                          vote.get("bill_number")) != measure:
            problems.append(f"{name}: entry {i}: vote_id {vote_id} isn't a vote on {entry['measure_label']!r}")
        elif rows is not None and vote_id not in rows:
            problems.append(f"{name}: entry {i}: vote_id {vote_id} isn't in votes.json")
        elif rows is not None and vote != rows[vote_id]:
            problems.append(f"{name}: entry {i}: out/votes/{vote_id}.json doesn't match its row in votes.json")
    return problems


def check_vote_corrections(log_path: Path, vote_files: list[Path]) -> list[str]:
    """Each vote file's own corrections, which its page shows, are exactly its
    entries in the log (without vote_id), as export writes them; so they have the
    log's shape too. Skipped if the log itself failed its check."""
    log, _ = read_corrections(log_path)
    if log is None:
        return []
    by_vote = {}
    for entry in log:
        by_vote.setdefault(entry["vote_id"], []).append({k: v for k, v in entry.items() if k != "vote_id"})
    problems = []
    for path in vote_files:
        try:
            doc = load_json(path)
        except (UnicodeDecodeError, ValueError, RecursionError):
            continue  # check_json reports it
        listed = doc.get("corrections", []) if isinstance(doc, dict) else []
        if listed != by_vote.get(path.stem, []):
            problems.append(f"out/votes/{path.stem}.json: corrections aren't its entries in corrections.json")
    return problems


def check(root: Path, committed_state: Path | None = None, committed_corrections: Path | None = None,
          committed_senate_actions: Path | None = None, committed_session_days: Path | None = None,
          committed_confirmations: Path | None = None, committed_votes: Path | None = None,
          offline: bool = False, committed_motions: Path | None = None) -> list[str]:
    """Every problem with the artifact at `root`. `offline` skips only the official roll call
    files (confirm_official): for the commit job, re-checking data the verify job already
    checked with them, along with the post job's new bot state."""
    committed_state = committed_state or COMMITTED_STATE
    committed_corrections = committed_corrections or COMMITTED_CORRECTIONS
    committed_votes = committed_votes or COMMITTED_VOTES
    committed_senate_actions = committed_senate_actions or COMMITTED_SENATE_ACTIONS
    committed_session_days = committed_session_days or COMMITTED_SESSION_DAYS
    committed_confirmations = committed_confirmations or COMMITTED_CONFIRMATIONS
    committed_motions = committed_motions or COMMITTED_MOTIONS
    problems, files = check_files(root)
    state = root / "bot" / "state.json"
    corrections = root / "out" / "corrections.json"
    # These two are parsed (and their shape checked) by their own checks.
    problems += check_json(root, [f for f in files if f not in (state, corrections)])
    vote_files = [f for f in files if f.parent == root / "out" / "votes"]
    vote_ids = {f.stem for f in vote_files}
    votes_path = root / "out" / "votes.json"
    vote_rows = read_vote_rows(votes_path) if votes_path in files else None
    corrected = {}
    if corrections in files:
        correction_problems_found, corrected = check_corrections(
            corrections, committed_corrections, {f.stem: f for f in vote_files}, committed_votes)
        problems += correction_problems_found
        problems += check_vote_corrections(corrections, vote_files)
    by_id = {f.stem: f for f in vote_files}
    # Main's committed state: if it can't be read (check_state reports it), every new vote is checked.
    last_posted, _ = read_state(committed_state)
    motions = root / "out" / "house_floor_motions.json"
    mover_problems_found, mover_claims, author_claims = check_vote_movers(
        vote_files, motions if motions in files else None)
    if not offline:
        movers = changed_movers(mover_claims, committed_votes)
        authors = changed_movers(author_claims, committed_votes, "amendment_by")
        named = new_members(movers, committed_votes) | new_members(authors, committed_votes, "amendment_by")
        # A motion_by claim exists only if the artifact's log was read. Main's log, if it can't
        # be read (check_motion_lines reports it), settles none of its lines.
        lines = read_motion_lines(motions)[0] if movers else None
        committed_lines = read_motion_lines(committed_motions)[0] if movers and committed_motions.exists() else None
        problems += confirm_official(corrected, changed_tallies(by_id, vote_rows, committed_votes),
                                     new_tallies(by_id, vote_rows, committed_votes), last_posted,
                                     movers, authors, named,
                                     (lines, committed_lines) if lines is not None else None)
    if votes_path in files and vote_rows is None and load_json_ok(votes_path):
        problems.append('votes.json: must be {"votes": [...]}, each row with its own vote ID')
    outcomes_path = root / "out" / "laws_and_vetoes.json"
    outcomes = None
    if outcomes_path in files:
        outcomes, awaiting, outcome_problems_found = read_outcomes(outcomes_path)
        problems += outcome_problems_found
        if outcomes:
            problems += check_measure_votes(root, vote_files, outcomes, outcomes_path.name, vote_rows)
        if awaiting:
            problems += check_measure_votes(root, vote_files, awaiting, f"{outcomes_path.name} awaiting", vote_rows)
    if state in files:
        logged, _ = read_corrections(corrections) if corrections in files else (None, [])
        problems += check_state(state, committed_state, vote_ids, {o["outcome_id"] for o in outcomes or []},
                                set(correction_ids(logged or [])))
    senate_actions = root / "out" / "senate_floor_actions.json"
    if senate_actions in files:
        problems += check_senate_actions(senate_actions, committed_senate_actions)
        actions, _ = read_senate_actions(senate_actions)
        if actions:
            problems += check_measure_votes(root, vote_files, actions, senate_actions.name, vote_rows)
    session_days = root / "out" / "session_days.json"
    if session_days in files:
        problems += check_session_days(session_days, committed_session_days)
    confirmations = root / "out" / "senate_voice_confirmations.json"
    if confirmations in files:
        problems += check_voice_confirmations(confirmations, committed_confirmations)
        # Only when both files are well formed; each is checked for shape above.
        days, _ = read_voice_confirmations(confirmations)
        log, _ = read_session_days(session_days) if session_days in files else (None, [])
        if days and log:
            problems += check_confirmation_days_sat(days, log)
    if motions in files:
        problems += check_motion_lines(motions, committed_motions)
    problems += mover_problems_found
    funnel = root / "out" / "bill_funnel.json"
    if funnel in files:
        problems += check_bill_funnel(funnel)
    trends = root / "out" / "trends.json"
    if trends in files:
        problems += check_trends(trends)
    for path in files:
        if path.parent == root / "out" / "bills":
            problems += check_bill(path)
        elif path.parent == root / "out" / "lobbying":
            problems += check_lobbying(path)
    return problems


def main(argv: list[str]) -> int:
    offline = argv[1:2] == ["--offline"]
    args = argv[2:] if offline else argv[1:]
    if len(args) != 1:
        print(f"usage: {argv[0]} [--offline] <artifact dir>", file=sys.stderr)
        return 2
    root = Path(args[0])
    if not root.is_dir():
        print(f"{root}: not a directory", file=sys.stderr)
        return 1
    problems = check(root, offline=offline)
    for problem in problems:
        print(f"data artifact: {problem}", file=sys.stderr)
    if problems:
        return 1
    print("data artifact: OK")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
