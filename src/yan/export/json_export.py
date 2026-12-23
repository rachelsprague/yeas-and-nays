"""Export the dbt marts to small, deterministic JSON files under data/out/.

    data/out/meta.json            congress, counts, latest roll number per chamber/session
    data/out/members.json         one entry per member, with their stats this Congress
    data/out/members/{bioguide}.json  one member: bills and resolutions they introduced
                                  and cosponsored (with the date they signed on, null
                                  until known), per Congress, newest first
                                  (each list is null until first fetched), their
                                  Congressional Directory biography (null if none),
                                  their current committee assignments, and how they
                                  voted by policy area, per Congress, newest first
    data/out/committees.json      every current committee, with its members and its
                                  subcommittees and theirs (congress-legislators)
    data/out/floor_schedule.json  what may come up for a vote: the House's weekly
                                  floor schedule and pending Senate cloture motions,
                                  plus when the Senate next convenes and each
                                  chamber's floor status (in session or next convening)
    data/out/session_days.json    each time the House and Senate convened, by chamber,
                                  oldest first, with when it adjourned and the Senate's
                                  pro forma flag; kept once logged (merge_session_days)
    data/out/closed_meetings.json House and Senate committee meetings closed to the
                                  public, this Congress and later, earliest first
                                  (Congress.gov API); kept once logged
                                  (merge_logged_meetings)
    data/out/hearings.json        House and Senate committee hearings open to the public,
                                  this Congress and later, earliest first, with their
                                  witnesses as listed (House only) and video link, once
                                  posted (Congress.gov API); kept once logged,
                                  this Congress and later (merge_logged_meetings)
    data/out/open_meetings.json   House and Senate committee markups and business
                                  meetings open to the public, this Congress and
                                  later, earliest first, with video link, once posted
                                  (Congress.gov API); kept once logged
                                  (merge_logged_meetings)
    data/out/votes.json           one entry per vote (metadata + tallies, and whether
                                  the bot posts it), newest first
    data/out/votes/{vote_id}.json one vote: metadata, party totals, caucus majorities,
                                  members who voted against their party majority,
                                  every member's position as recorded, the party,
                                  caucus and seat then held by members whose latest
                                  differ, the CRS
                                  summary of the measure, when there is one, the
                                  measure's path from introduction to law,
                                  any corrections to its official record, and
                                  the House floor schedule's name for the measure
                                  when it differs (kept once found)
    data/out/corrections.json     every correction seen to a vote's result, tally
                                  or positions, oldest first (yan.export.corrections)
    data/out/senate_floor_actions.json  bills and resolutions the Senate passed, agreed
                                  to or concurred in without a roll call (unanimous
                                  consent or voice vote), from its daily floor log,
                                  newest first; kept once logged (merge_senate_actions)
    data/out/senate_voice_confirmations.json  per day, how many nominations the
                                  Senate confirmed by voice vote, the people they name
                                  and how many of each were military, from its daily
                                  floor log, newest first; kept once logged
                                  (merge_voice_confirmations)
    data/out/laws_and_vetoes.json measures with a roll call on the site that became law,
                                  were vetoed or were pocket vetoed, newest first, each
                                  with its law number and its latest roll call here; and
                                  those presented to the President with no outcome yet,
                                  each with its ten-day deadline (awaiting_document)
    data/out/supreme_court_arguments.json  Supreme Court cases on its argument
                                  calendars, earliest first: argument date and links
                                  to the docket, question presented, transcript and
                                  audio (supremecourt.gov)
    data/out/bill_funnel.json     per Congress from the 108th, measure group and step
                                  toward law, how many measures reached it, in all and
                                  by the same point in the term as the newest Congress
                                  (bill_funnel mart, from GovInfo BILLSTATUS)
    data/out/policy_area_introduced.json  per Congress on the site, newest first:
                                  measures introduced in each policy area and how many
                                  had a roll call here (policy_area_introduced mart)
    data/out/trends.json          per Congress, chamber and month with roll calls:
                                  how often the two caucuses' majorities voted on
                                  opposite sides, Not Voting positions, and roll
                                  calls by how many members would have had to vote
                                  the other way to change the result
                                  (vote_trends_monthly mart)

Each file and field is described on the site's /data/ page, from
site/_data/exports/ (one file per export); `make datatest` fails when a field
here isn't listed there, so add a line there for any new field, and a file
there for any new export.

Output is a pure function of the warehouse and the corrections seen so far:
keys are sorted, each list element sits on its own line, and nothing
time-of-run is written except the date a new correction is first seen. A
re-run with no new data produces no git diff. senate_floor_actions.json,
senate_voice_confirmations.json, closed_meetings.json, hearings.json,
open_meetings.json and session_days.json, like corrections.json,
also keep what earlier exports logged.

A past Congress's votes never leave the site: if a vote from before the
current Congress is in the existing votes.json but not the warehouse (its raw
files lost), export fails before writing anything, so the run commits nothing
and the vote's page stays up.
"""

import datetime as dt
import itertools
import json
import logging
import re
from collections import defaultdict
from pathlib import Path
from zoneinfo import ZoneInfo

import duckdb

from yan.bot.rules import SPEAKER_QUESTION, decide, measure_label
from yan.config import CONGRESS, OUT_DIR, WAREHOUSE_PATH
from yan.export import corrections as corrections_log
from yan.export import summary_html
from yan.export.bill_path import vote_path
from yan.ingest.floor import SENATE_DAY_URL
from yan.measures import amended_bill_label, bill_label
from yan.text import NOT_ONE_LINE_CHARS

log = logging.getLogger(__name__)

VOTE_ORDER = "vote_time_et desc, chamber, roll_number desc"
EASTERN = ZoneInfo("America/New_York")


def _default(value):
    if isinstance(value, (dt.date, dt.datetime)):
        return value.isoformat()
    raise TypeError(f"not JSON serializable: {type(value)!r}")


def _compact(value) -> str:
    return json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=False, default=_default)


def dumps(document: dict) -> str:
    """Render a top-level object with one key per line and one list element per line."""
    lines = []
    for key in sorted(document):
        value = document[key]
        if isinstance(value, list) and value:
            inner = ",\n".join("    " + _compact(item) for item in value)
            lines.append(f"  {json.dumps(key)}: [\n{inner}\n  ]")
        else:
            lines.append(f"  {json.dumps(key)}: {_compact(value)}")
    return "{\n" + ",\n".join(lines) + "\n}\n"


def check_past_votes_kept(out_dir: Path, votes: list[dict]) -> None:
    """Raise if a past Congress's vote in the existing votes.json is missing from `votes`."""
    path = out_dir / "votes.json"
    if not path.exists():
        return
    kept = {v["vote_id"] for v in votes}
    lost = sorted(v["vote_id"] for v in json.loads(path.read_text())["votes"]
                  if int(v["congress"]) < CONGRESS and v["vote_id"] not in kept)
    if lost:
        raise RuntimeError(f"export: {len(lost)} votes from past Congresses are missing from the "
                           f"warehouse (e.g. {lost[0]}); their raw files may be lost. Nothing written.")


def write_if_changed(path: Path, text: str) -> bool:
    if path.exists() and path.read_text() == text:
        return False
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text)
    return True


def _rows(con, sql: str) -> list[dict]:
    cur = con.execute(sql)
    cols = [d[0] for d in cur.description]
    return [dict(zip(cols, row)) for row in cur.fetchall()]


def run(warehouse: Path = WAREHOUSE_PATH, out_dir: Path = OUT_DIR, today: dt.date | None = None) -> None:
    """`today` (the Eastern date by default) dates any correction first seen this run."""
    today = today or dt.datetime.now(EASTERN).date()
    con = duckdb.connect(str(warehouse), read_only=True)
    try:
        # A member's top-level stats are for their last Congress; `congresses` has each one.
        members = _rows(con, """
            select members.*,
                   stats.* exclude (bioguide_id, congress, served_in_congress, served_from, served_to)
            from members
            left join member_congresses as stats
                on stats.bioguide_id = members.bioguide_id and stats.congress = members.last_congress
            order by bioguide_id
        """)
        member_congresses = _rows(con, "select * from member_congresses order by bioguide_id, congress desc")
        votes = [with_bot_posts(with_measure_label(v)) for v in _rows(con, f"select * from votes order by {VOTE_ORDER}")]
        positions = _rows(con, """
            select vote_id, bioguide_id, member_label, chamber, state, district, party, caucus_party, position_raw,
                   position, caucus_majority_position, voted_against_party_majority
            from positions
            order by vote_id, member_label, bioguide_id
        """)
        sponsored = _rows(con, """
            select bioguide_id, cast(congress as integer) as congress, bill_id, bill_type, bill_number,
                   title, introduced_date, latest_action_date, latest_action_text, policy_area,
                   congress_gov_url, latest_vote_id, sponsor_bioguide_id
            from sponsored_bills
            order by bioguide_id, introduced_date desc, bill_type, try_cast(bill_number as integer) desc
        """)
        cosponsored = _rows(con, """
            select bioguide_id, cast(congress as integer) as congress, bill_id, bill_type, bill_number,
                   title, introduced_date, cosponsored_date, latest_action_date, latest_action_text, policy_area,
                   congress_gov_url, latest_vote_id, sponsor_bioguide_id
            from cosponsored_bills
            order by bioguide_id, introduced_date desc, bill_type, try_cast(bill_number as integer) desc
        """)
        bios = {
            row.pop("bioguide_id"): row
            for row in _rows(con, """
                select bioguide_id, edition, date_issued, opening, education, professional_history,
                       military_service
                from member_bios
            """)
        }
        vote_areas = member_vote_areas(_rows(con, """
            select bioguide_id, congress, area, area_kind, roll_calls, yes_votes, no_votes, present_votes,
                   missed_votes, with_party_majority_pct
            from member_policy_area_stats
            order by bioguide_id, congress desc, roll_calls desc, area
        """))
        agreement = member_agreement(_rows(con, """
            select congress, bioguide_id_a, bioguide_id_b, shared_roll_calls, both_voted, same_votes,
                   different_votes, same_votes_pct
            from senator_pair_agreement
        """))
        sponsored_fetched = _fetched_lists(con, "sponsored_lists")
        cosponsored_fetched = _fetched_lists(con, "cosponsored_lists")
        floor_items = _rows(con, """
            select chamber, item_id, week_date, filed_date, category, question, measure_number,
                   bill_type, bill_number, title, amends, congress_gov_url, vote_id,
                   decided_date, decided_question, decided_outcome
            from floor_schedule
            order by chamber, week_date, category_order, item_order, filed_date,
                -- Numbers in numeric order: PN1272-3 before PN1272-13.
                regexp_extract(measure_number, '^\\D*'),
                try_cast(regexp_extract(measure_number, '(\\d+)', 1) as integer),
                try_cast(regexp_extract(measure_number, '-(\\d+)', 1) as integer),
                item_id
        """)
        senate_sessions = _rows(con, """
            select convene_time_et, adjourn_time_et, next_convene_time_et, next_convene_pro_forma
            from senate_sessions
            order by convene_time_et
        """)
        house_days = _rows(con, """
            select convene_time_et, adjourned, next_convene_time_et
            from house_floor_days
            order by legislative_day
        """)
        session_days = _rows(con, """
            select chamber, congress, session_date, convene_time_et, adjourn_time_et, pro_forma
            from session_days
            order by chamber, convene_time_et
        """)
        milestones = defaultdict(dict)
        for row in _rows(con, """
            select congress, bill_type, bill_number, milestone, first_date, last_date
            from bill_milestones
        """):
            bill = (row["congress"], row["bill_type"], row["bill_number"])
            milestones[bill][row["milestone"]] = (row["first_date"], row["last_date"])
        # Only joint resolutions can propose a constitutional amendment (bill_path.track).
        joint_resolution_titles = {
            (row["congress"], row["bill_type"], row["bill_number"]): row["title"]
            for row in _rows(con, "select congress, bill_type, bill_number, title from bills "
                                  "where bill_type in ('hjres', 'sjres')")
        }
        summaries = {
            row.pop("vote_id"): row
            for row in _rows(con, """
                select vote_id, version_code, action_date, action_desc, summary_html
                from vote_summaries
            """)
        }
        committees = _rows(con, """
            select committee_id, parent_committee_id, chamber, name, url, minority_url,
                   jurisdiction, jurisdiction_source, member_count
            from committees
            order by committee_id
        """)
        committee_members = _rows(con, """
            select committee_id, bioguide_id, side, rank, title
            from committee_members
            order by committee_id, side, rank nulls last, bioguide_id
        """)
        closed_meetings = _rows(con, f"""
            select meeting_id, chamber, congress, meeting_time_et, meeting_date, meeting_type,
                   meeting_status, title, building, room, closed_basis, url
            from committee_meetings
            where is_closed and congress >= {CONGRESS} and meeting_time_et is not null
            order by meeting_time_et, chamber, meeting_id
        """)
        # Every meeting the warehouse has, closed or not: a logged closed meeting missing
        # from it is kept (merge_logged_meetings), as is a logged hearing or open meeting.
        meeting_ids = {row["meeting_id"] for row in _rows(con, "select meeting_id from committee_meetings")}
        senate_actions = _rows(con, """
            select action_id, congress, bill_type, bill_number, action_date, kind, method,
                   action_text, title, source, congress_gov_url
            from senate_floor_actions
        """)
        # Days the floor log on hand covers: a logged entry on one of them is replaced by
        # what the log says now, so an entry the Senate has since corrected doesn't linger.
        floor_log_days = {row["activity_date"].isoformat()
                          for row in _rows(con, "select activity_date from senate_floor_log_days")}
        voice_confirmations = _rows(con, """
            select congress, action_date, nominees, is_military
            from senate_voice_confirmations
        """)
        hearings = _rows(con, f"""
            select meeting_id, chamber, congress, meeting_time_et, meeting_date, meeting_type,
                   meeting_status, title, building, room, url, videos.video_url
            from committee_meetings
            left join committee_meeting_videos as videos using (meeting_id)
            where is_hearing and congress >= {CONGRESS} and meeting_time_et is not null
            order by meeting_time_et, chamber, meeting_id
        """)
        open_meetings = _rows(con, f"""
            select meeting_id, chamber, congress, meeting_time_et, meeting_date, meeting_type,
                   meeting_status, title, building, room, url, videos.video_url
            from committee_meetings
            left join committee_meeting_videos as videos using (meeting_id)
            where is_open_meeting and congress >= {CONGRESS} and meeting_time_et is not null
            order by meeting_time_et, chamber, meeting_id
        """)
        meeting_committees = _rows(con, """
            select meeting_id, committee_id, name
            from committee_meeting_committees
            order by meeting_id, name, committee_id
        """)
        outcomes = _rows(con, """
            select outcome_id, outcome, outcome_date, congress, bill_type, bill_number, title,
                   law_type, law_number, over_veto, congress_gov_url
            from laws_and_vetoes
        """)
        awaiting = _rows(con, """
            select bill_id, congress, bill_type, bill_number, presented_date, deadline_date,
                   title, congress_gov_url
            from awaiting_president
        """)
        meeting_witnesses = _rows(con, """
            select meeting_id, name, organization, position
            from committee_meeting_witnesses
            order by meeting_id, ordinal
        """)
        funnel = _rows(con, """
            select funnel_id, congress, measure_group, stage, stage_order, measures,
                   measures_at_same_point, is_newest_congress, term_start_date, days_into_term,
                   same_point_date, as_of_date
            from bill_funnel
            order by congress desc, measure_group, stage_order
        """)
        area_counts = _rows(con, """
            select congress, area, area_kind, introduced, with_roll_call, with_roll_call_pct, as_of_date
            from policy_area_introduced
            order by congress desc, area_kind = 'unassigned', introduced desc, area
        """)
        trends = _rows(con, """
            select congress, chamber, month, roll_calls, both_majorities_votes,
                   majorities_opposed_votes, majorities_agreed_votes, member_positions,
                   not_voting_positions, margin_votes, margin_1_votes, margin_2_5_votes,
                   margin_6_10_votes, margin_11_25_votes, margin_over_25_votes
            from vote_trends_monthly
            order by congress desc, chamber, month
        """)
        court_arguments = _rows(con, """
            select docket, case_name, case_name_source, argument_date, is_argued, term, lower_court,
                   docket_url, question_presented_url, transcript_url, audio_url, argued_with
            from supreme_court_arguments
            where argument_date is not null and case_name is not null
            order by argument_date, docket
        """)
    finally:
        con.close()

    check_past_votes_kept(out_dir, votes)
    # Read before anything is written, so a malformed file fails the run with nothing changed.
    logged_closed_meetings = load_logged_meetings(out_dir / "closed_meetings.json", "meetings")
    logged_hearings = load_logged_meetings(out_dir / "hearings.json", "hearings")
    logged_open_meetings = load_logged_meetings(out_dir / "open_meetings.json", "meetings")
    logged_session_days = load_session_days(out_dir / "session_days.json")
    logged_confirmations = load_voice_confirmations(out_dir / "senate_voice_confirmations.json")

    by_vote = defaultdict(list)
    for p in positions:
        by_vote[p["vote_id"]].append(p)

    congresses_by = defaultdict(list)
    for row in member_congresses:
        congresses_by[row.pop("bioguide_id")].append(row)
    for member in members:
        member["congresses"] = congresses_by[member["bioguide_id"]]

    members_by_id = {m["bioguide_id"]: m for m in members}

    changed = 0
    changed += write_if_changed(out_dir / "members.json", dumps({"congress": CONGRESS, "members": members}))
    changed += write_if_changed(out_dir / "votes.json", dumps({"congress": CONGRESS, "votes": votes}))

    latest_votes = {}
    for vote in votes:  # newest first
        if vote["bill_type"]:
            latest_votes.setdefault((vote["congress"], vote["bill_type"], vote["bill_number"]), vote["vote_id"])
    senate_log = merge_senate_actions(
        load_senate_actions(out_dir / "senate_floor_actions.json"),
        [a for a in senate_actions if a["source"] == "floor_log"], floor_log_days, latest_votes,
    )
    changed += write_if_changed(out_dir / "senate_floor_actions.json", dumps({"actions": senate_log}))
    changed += write_if_changed(
        out_dir / "senate_voice_confirmations.json",
        dumps({"days": merge_voice_confirmations(logged_confirmations, voice_confirmations, floor_log_days)}),
    )
    changed += write_if_changed(out_dir / "laws_and_vetoes.json",
                                dumps({"outcomes": laws_document(outcomes, latest_votes),
                                       "awaiting": awaiting_document(awaiting, latest_votes)}))
    changed += write_if_changed(out_dir / "supreme_court_arguments.json", dumps({"arguments": court_arguments}))
    changed += write_if_changed(out_dir / "bill_funnel.json", dumps(bill_funnel_document(funnel)))
    changed += write_if_changed(out_dir / "policy_area_introduced.json",
                                dumps(policy_area_introduced_document(area_counts)))
    changed += write_if_changed(out_dir / "trends.json", dumps({"months": trends}))
    passages = senate_passages(senate_actions, senate_log)

    vote_dir = out_dir / "votes"
    docs = {}
    for vote in votes:
        bill = (vote["congress"], vote["bill_type"], vote["bill_number"])
        docs[vote["vote_id"]] = vote_document(vote, by_vote[vote["vote_id"]], members_by_id,
                                              summaries.get(vote["vote_id"]),
                                              vote_path(vote, milestones.get(bill, {}), passages.get(bill),
                                                        joint_resolution_titles.get(bill)))

    # Compared with the files from the last export before they're overwritten.
    corrections = merge_corrections(corrections_log.load(out_dir / "corrections.json"),
                                    corrections_log.find(vote_dir, docs, today.isoformat()))
    corrections_by = defaultdict(list)
    for c in corrections:
        corrections_by[c["vote_id"]].append({k: v for k, v in c.items() if k != "vote_id"})
    changed += write_if_changed(out_dir / "corrections.json", dumps({"corrections": corrections}))

    # The House keeps only this week's and next week's floor schedules on hand, so a name
    # found once is kept from the vote's last export after its week drops off.
    names = schedule_names(floor_items, {v["vote_id"]: v for v in votes})
    expected = set()
    for vote_id, doc in docs.items():
        name = f"{vote_id}.json"
        expected.add(name)
        # Only on a corrected vote, so the rest of the files stay as they were.
        if vote_id in corrections_by:
            doc["corrections"] = corrections_by[vote_id]
        # Likewise only on a vote the schedule names differently.
        path = vote_dir / name
        listed = names.get(vote_id) or (path.exists() and json.loads(path.read_text()).get("floor_schedule_name"))
        if listed:
            doc["floor_schedule_name"] = listed
        changed += write_if_changed(path, dumps(doc))

    # Remove files for votes no longer in the warehouse.
    for path in vote_dir.glob("*.json"):
        if path.name not in expected:
            path.unlink()
            changed += 1

    sponsored_by, cosponsored_by = defaultdict(list), defaultdict(list)
    for bills, by_list in ((sponsored, sponsored_by), (cosponsored, cosponsored_by)):
        for bill in bills:
            bill["measure_label"] = bill_label(bill["bill_type"], bill["bill_number"])
            by_list[(bill.pop("bioguide_id"), bill.pop("congress"))].append(bill)
    changed += write_if_changed(out_dir / "committees.json",
                                dumps({"committees": committees_document(committees, committee_members)}))
    assignments_by = member_assignments(committees, committee_members)

    member_dir = out_dir / "members"
    expected = set()
    for member in members:
        name = f"{member['bioguide_id']}.json"
        expected.add(name)
        bioguide_id = member["bioguide_id"]
        doc = {
            "bioguide_id": bioguide_id,
            # One list per Congress, newest first, for each Congress whose list has been
            # fetched. Null until any is (a fetch can fail, and cosponsored lists fill in over
            # several runs), so the site can leave the section out rather than show none.
            "sponsored": member_lists(bioguide_id, sponsored_fetched, sponsored_by),
            "cosponsored": member_lists(bioguide_id, cosponsored_fetched, cosponsored_by),
            # From the newest Congressional Directory, as printed; null when it has none.
            "bio": bios.get(bioguide_id),
            # Current assignments only (congress-legislators publishes no others); empty
            # for former members and before committees are assigned.
            "committees": assignments_by.get(bioguide_id, []),
            # How the member voted by policy area, one group per Congress, newest first.
            "votes_by_area": vote_areas.get(bioguide_id, []),
            # How often the member voted the same way as each senator from their state who
            # served at the same time, one group per Congress, newest first. Empty for House
            # members.
            "agreement": agreement.get(bioguide_id, []),
        }
        changed += write_if_changed(member_dir / name, dumps(doc))
    for path in member_dir.glob("*.json"):
        if path.name not in expected:
            path.unlink()
            changed += 1

    changed += write_if_changed(
        out_dir / "floor_schedule.json", dumps(floor_schedule_document(floor_items, senate_sessions, house_days))
    )
    changed += write_if_changed(
        out_dir / "session_days.json",
        dumps(merge_session_days(logged_session_days, session_days_document(session_days))),
    )

    changed += write_if_changed(
        out_dir / "closed_meetings.json",
        dumps({"meetings": merge_logged_meetings(
            logged_closed_meetings,
            closed_meetings_document(closed_meetings, meeting_committees), meeting_ids,
        )}),
    )
    changed += write_if_changed(
        out_dir / "hearings.json",
        dumps({"hearings": merge_logged_meetings(
            logged_hearings,
            hearings_document(hearings, meeting_committees, meeting_witnesses), meeting_ids,
        )}),
    )
    changed += write_if_changed(
        out_dir / "open_meetings.json",
        dumps({"meetings": merge_logged_meetings(
            logged_open_meetings,
            closed_meetings_document(open_meetings, meeting_committees), meeting_ids,
        )}),
    )

    meta = meta_document(votes, members)
    # False when no Congress.gov sponsored list has been fetched (e.g. no API key), so the
    # site can hide the section instead of showing every member with no bills.
    meta["has_sponsored_bills"] = bool(sponsored_fetched)
    changed += write_if_changed(out_dir / "meta.json", dumps(meta))
    log.info("export: %d votes, %d members, %d files changed", len(votes), len(members), changed)


CHAMBER_ORDER = {"house": 0, "senate": 1, "joint": 2}


def closed_meetings_document(meetings: list[dict], committees: list[dict]) -> list[dict]:
    """Closed committee meetings, earliest first, each with the committees meeting (in the
    order given; a meeting the API lists no committee for has none). Titles go on one line
    (some carry line breaks, bullets or tabs)."""
    by_meeting = defaultdict(list)
    for c in committees:
        by_meeting[c["meeting_id"]].append({"committee_id": c["committee_id"], "name": c["name"]})
    return [{**m, "title": one_line(m["title"]), "committees": by_meeting.get(m["meeting_id"], [])}
            for m in meetings]


def load_logged_meetings(path: Path, key: str) -> list[dict]:
    """The list under `key` in the last export's file at `path` (closed_meetings.json,
    hearings.json or open_meetings.json), or none if there is no file."""
    return json.loads(path.read_text())[key] if path.exists() else []


def merge_logged_meetings(logged: list[dict], meetings: list[dict], meeting_ids: set[str]) -> list[dict]:
    """Closed meetings, hearings or open meetings from the warehouse (`meetings`, as
    closed_meetings_document or hearings_document gives them), plus each logged one the
    warehouse no longer has at all (`meeting_ids`), still of this Congress or later;
    earliest first.

    Ingest keeps a meeting's raw file once saved, but the raw files live in a cache, and
    after a cache loss it refetches only the last 30 days of updates, so older meetings
    would drop off the site. A meeting the warehouse has, closed or not, is taken from the
    warehouse, so an update (or a meeting no longer closed) still shows.

    A kept meeting's title goes on one line too, since one logged before that rule may
    still have line breaks."""
    kept = [{**m, "title": one_line(m["title"])}
            for m in logged if m["meeting_id"] not in meeting_ids and int(m["congress"]) >= CONGRESS]

    def order(m):
        when = m["meeting_time_et"]
        return when.isoformat() if isinstance(when, dt.datetime) else when, m["chamber"], m["meeting_id"]
    return sorted(meetings + kept, key=order)


def hearings_document(hearings: list[dict], committees: list[dict], witnesses: list[dict]) -> list[dict]:
    """Open hearings, earliest first, each with its committees (as closed_meetings_document)
    and its witnesses in the order given (none for a hearing the API lists none for)."""
    by_meeting = defaultdict(list)
    for w in witnesses:
        by_meeting[w["meeting_id"]].append({k: v for k, v in w.items() if k != "meeting_id"})
    return [{**h, "witnesses": by_meeting.get(h["meeting_id"], [])}
            for h in closed_meetings_document(hearings, committees)]


def committees_document(committees: list[dict], members: list[dict]) -> list[dict]:
    """Full committees by chamber (House, Senate, joint) and name, each with its members
    (majority first, by rank) and its subcommittees by name, each with theirs."""
    roster = defaultdict(list)
    for m in members:
        roster[m["committee_id"]].append({k: v for k, v in m.items() if k != "committee_id"})
    subs = defaultdict(list)
    for c in committees:
        if c["parent_committee_id"]:
            subs[c["parent_committee_id"]].append({
                "committee_id": c["committee_id"], "name": c["name"],
                "member_count": c["member_count"], "members": roster[c["committee_id"]],
            })
    docs = []
    for c in committees:
        if c["parent_committee_id"]:
            continue
        doc = {k: v for k, v in c.items() if k != "parent_committee_id"}
        doc["members"] = roster[c["committee_id"]]
        doc["subcommittees"] = sorted(subs[c["committee_id"]], key=lambda s: (s["name"] or "", s["committee_id"]))
        docs.append(doc)
    return sorted(docs, key=lambda d: (CHAMBER_ORDER.get(d["chamber"], 3), d["name"] or "", d["committee_id"]))


def member_assignments(committees: list[dict], members: list[dict]) -> dict[str, list[dict]]:
    """Each member's assignments: committees by name, each followed by the member's
    subcommittees on it by name. A subcommittee names its committee, so one listed
    without its committee still shows where it belongs."""
    by_id = {c["committee_id"]: c for c in committees}
    assignments = defaultdict(list)
    for m in members:
        c = by_id[m["committee_id"]]
        parent = by_id.get(c["parent_committee_id"]) if c["parent_committee_id"] else None
        assignments[m["bioguide_id"]].append({
            "committee_id": c["committee_id"],
            "name": c["name"],
            "chamber": c["chamber"],
            "parent_committee_id": c["parent_committee_id"],
            "parent_name": parent["name"] if parent else None,
            "side": m["side"],
            "rank": m["rank"],
            "title": m["title"],
        })

    def order(a: dict) -> tuple:
        committee = a["parent_name"] if a["parent_committee_id"] else a["name"]
        return (committee or "", a["parent_committee_id"] or a["committee_id"],
                a["parent_committee_id"] is not None, a["name"] or "", a["committee_id"])

    return {bioguide_id: sorted(rows, key=order) for bioguide_id, rows in assignments.items()}


def merge_corrections(logged: list[dict], found: list[dict]) -> list[dict]:
    """Logged corrections, then each new one that isn't its vote's latest logged change. A
    run that sees again a change already logged (a re-run, or a local export over committed
    data) keeps the logged entry and its first date. A change that
    repeats an older one (X to Y, back to X, then to Y again) is still logged."""
    def change(c):
        return _compact(c["fields"]), _compact(c["positions"])
    latest = {c["vote_id"]: change(c) for c in logged}
    return logged + [c for c in found if latest.get(c["vote_id"]) != change(c)]


def load_senate_actions(path: Path) -> list[dict]:
    """The actions logged in the last export's senate_floor_actions.json, or none."""
    return json.loads(path.read_text())["actions"] if path.exists() else []


def senate_action_entry(action: dict, latest_votes: dict) -> dict:
    """One senate_floor_actions mart row from the floor log, as logged."""
    day = action["action_date"]
    day = day if isinstance(day, dt.date) else dt.date.fromisoformat(day)
    bill = (action["congress"], action["bill_type"], action["bill_number"])
    return {
        "action_id": action["action_id"],
        "action_date": day.isoformat(),
        "congress": action["congress"],
        "bill_type": action["bill_type"],
        "bill_number": action["bill_number"],
        "measure_label": bill_label(action["bill_type"], action["bill_number"]),
        "title": one_line(action["title"]),
        "kind": action["kind"],
        "method": action["method"],
        "action_text": one_line(action["action_text"]),
        "congress_gov_url": action["congress_gov_url"],
        "floor_log_url": SENATE_DAY_URL.format(day=day),
        "vote_id": latest_votes.get(bill),
    }


def merge_senate_actions(logged: list[dict], floor_log: list[dict], floor_log_days: set[str],
                         latest_votes: dict) -> list[dict]:
    """The running log of measures the Senate decided without a roll call, newest first.

    senate.gov keeps its daily floor log for only the current session, and ingest only its last
    few session days, so entries are kept once logged. A logged entry on a day the floor
    log on hand covers (`floor_log_days`) is replaced by what that log says now; one on an
    older day is kept as logged. Each entry's `vote_id` (the measure's latest roll call on
    this site, from `latest_votes`, keyed by congress, bill type and number) is refreshed,
    so a later roll call is linked."""
    entries = {e["action_id"]: e for e in logged if e["action_date"] not in floor_log_days}
    for action in floor_log:
        entry = senate_action_entry(action, latest_votes)
        entries[entry["action_id"]] = entry
    for entry in entries.values():
        entry["vote_id"] = latest_votes.get((entry["congress"], entry["bill_type"], entry["bill_number"]))

    def within_day(e):
        # Bills, then joint, concurrent and simple resolutions; numbers in numeric order.
        rank = BILL_TYPE_ORDER.index(e["bill_type"]) if e["bill_type"] in BILL_TYPE_ORDER else len(BILL_TYPE_ORDER)
        return rank, int(e["bill_number"]) if e["bill_number"].isdigit() else 0, e["action_id"]
    # Newest day first; sorted is stable, so each day keeps the order above.
    return sorted(sorted(entries.values(), key=within_day), key=lambda e: e["action_date"], reverse=True)


def load_voice_confirmations(path: Path) -> list[dict]:
    """The days logged in the last export's senate_voice_confirmations.json, or none."""
    return json.loads(path.read_text())["days"] if path.exists() else []


def voice_confirmation_days(confirmations: list[dict]) -> list[dict]:
    """senate_voice_confirmations mart rows (or rows built the same way) counted per day:
    nominations, the people they name, and how many of each were military."""
    days = {}
    for c in confirmations:
        day = c["action_date"]
        day = day if isinstance(day, dt.date) else dt.date.fromisoformat(day)
        entry = days.setdefault(day, {
            "date": day.isoformat(), "congress": c["congress"],
            "nominations": 0, "nominees": 0, "military_nominations": 0, "military_nominees": 0,
            "floor_log_url": SENATE_DAY_URL.format(day=day),
        })
        entry["nominations"] += 1
        entry["nominees"] += c["nominees"]
        if c["is_military"]:
            entry["military_nominations"] += 1
            entry["military_nominees"] += c["nominees"]
    return list(days.values())


def merge_voice_confirmations(logged: list[dict], confirmations: list[dict],
                              floor_log_days: set[str]) -> list[dict]:
    """The running log of nominations confirmed by voice vote, one entry per day, newest
    first. As in merge_senate_actions, a logged day the floor log on hand covers
    (`floor_log_days`) is replaced by what that log says now (and dropped if it lists none
    now); an older day is kept as logged."""
    days = {d["date"]: d for d in logged if d["date"] not in floor_log_days}
    for entry in voice_confirmation_days(confirmations):
        days[entry["date"]] = entry
    return sorted(days.values(), key=lambda d: d["date"], reverse=True)


BILL_TYPE_ORDER = ("hr", "s", "hjres", "sjres", "hconres", "sconres", "hres", "sres")
# On one day: laws, then vetoes (a veto and its override never share a day).
OUTCOME_ORDER = ("became_law", "vetoed", "pocket_vetoed")


NOT_ONE_LINE_RUN = re.compile(NOT_ONE_LINE_CHARS + "+")


def one_line(text: str | None) -> str | None:
    """A title with each run of line breaks, control characters and bidirectional overrides
    replaced by one space, so it passes the artifact check's one-line rule. Text that
    already passes is returned unchanged (committed entries must not change)."""
    return NOT_ONE_LINE_RUN.sub(" ", text) if text else text


def laws_document(outcomes: list[dict], latest_votes: dict) -> list[dict]:
    """Laws, vetoes and pocket vetoes (laws_and_vetoes mart), newest first; on one day by
    outcome, then bills before joint resolutions, numbers in numeric order. Each carries the
    measure's citation and its latest roll call on this site (`latest_votes`, as for
    merge_senate_actions), which the site and the bot link to."""
    docs = []
    for o in outcomes:
        day = o["outcome_date"]
        docs.append({
            **o,
            "title": one_line(o["title"]),
            "outcome_date": day.isoformat() if isinstance(day, dt.date) else day,
            "measure_label": bill_label(o["bill_type"], o["bill_number"]),
            "vote_id": latest_votes.get((o["congress"], o["bill_type"], o["bill_number"])),
        })

    def within_day(d):
        rank = BILL_TYPE_ORDER.index(d["bill_type"]) if d["bill_type"] in BILL_TYPE_ORDER else len(BILL_TYPE_ORDER)
        return (OUTCOME_ORDER.index(d["outcome"]), rank,
                int(d["bill_number"]) if d["bill_number"].isdigit() else 0, d["outcome_id"])
    return sorted(sorted(docs, key=within_day), key=lambda d: d["outcome_date"], reverse=True)


def awaiting_document(rows: list[dict], latest_votes: dict) -> list[dict]:
    """Measures presented to the President with no outcome yet (awaiting_president mart),
    soonest deadline first, then as laws_document orders measures. Each carries the
    measure's citation and its latest roll call on this site, as laws_document does."""
    def iso(day):
        return day.isoformat() if isinstance(day, dt.date) else day

    docs = [{
        **r,
        "title": one_line(r["title"]),
        "presented_date": iso(r["presented_date"]),
        "deadline_date": iso(r["deadline_date"]),
        "measure_label": bill_label(r["bill_type"], r["bill_number"]),
        "vote_id": latest_votes.get((r["congress"], r["bill_type"], r["bill_number"])),
    } for r in rows]

    def order(d):
        rank = BILL_TYPE_ORDER.index(d["bill_type"]) if d["bill_type"] in BILL_TYPE_ORDER else len(BILL_TYPE_ORDER)
        return (d["deadline_date"], rank, int(d["bill_number"]) if d["bill_number"].isdigit() else 0, d["bill_id"])
    return sorted(docs, key=order)


def bill_funnel_document(rows: list[dict]) -> dict:
    """The bill funnel (bill_funnel mart): how many measures each Congress reached each step,
    in all and by the same point in its term as the newest Congress. What every row shares
    (the newest Congress, its as-of date and how far into its term that is) is said once at
    the top; each row keeps its own term start and same-point date. All null, with no
    stages, before the first BILLSTATUS download."""
    newest = next((r for r in rows if r["is_newest_congress"]), None)
    shared = ("is_newest_congress", "days_into_term", "as_of_date")
    return {
        "newest_congress": newest and newest["congress"],
        "as_of_date": newest and newest["as_of_date"],
        "days_into_term": newest and newest["days_into_term"],
        "stages": [{k: v for k, v in r.items() if k not in shared} for r in rows],
    }


def policy_area_introduced_document(rows: list[dict]) -> dict:
    """Measures introduced and with a roll call, by policy area (policy_area_introduced
    mart, rows ordered newest Congress first, then most introduced, "Not yet assigned"
    last): one entry per
    Congress, with its totals and as-of date said once. No Congresses before the first
    BILLSTATUS download with policy areas."""
    congresses = []
    for congress, group in itertools.groupby(rows, key=lambda r: r["congress"]):
        group = list(group)
        areas = [{k: r[k] for k in ("area", "area_kind", "introduced", "with_roll_call", "with_roll_call_pct")}
                 for r in group]
        introduced = sum(a["introduced"] for a in areas)
        with_roll_call = sum(a["with_roll_call"] for a in areas)
        congresses.append({
            "congress": congress,
            "as_of_date": group[0]["as_of_date"],
            "introduced": introduced,
            "with_roll_call": with_roll_call,
            # Half up, as the mart's round() does for each area (Python's round() goes to even).
            "with_roll_call_pct": int(1000 * with_roll_call / introduced + 0.5) / 10,
            "areas": areas,
        })
    return {"congresses": congresses}


def senate_passages(actions: list[dict], logged: list[dict]) -> dict[tuple, dict]:
    """How the Senate passed or agreed to each measure without a roll call, by (congress,
    bill_type, bill_number): the latest such action's date and method, and whether it was
    without amendment, from the warehouse (floor log and Congress.gov) and the running log.
    For the vote page's path."""
    passages = {}
    for a in [*actions, *logged]:
        if a["kind"] not in ("passed", "agreed_to"):
            continue
        day = a["action_date"]
        day = day.isoformat() if isinstance(day, dt.date) else day
        bill = (a["congress"], a["bill_type"], a["bill_number"])
        if bill not in passages or day > passages[bill]["date"]:
            passages[bill] = {"date": day, "method": a["method"],
                              # As bill_milestones reads Congress.gov's passage action.
                              "unamended": "passed senate without amendment" in (a.get("action_text") or "").lower()}
    return passages


def _fetched_lists(con, table: str) -> dict[str, list[int]]:
    """Bioguide ID -> the Congresses whose list of this kind has been fetched, newest first."""
    fetched = defaultdict(list)
    for row in _rows(con, f"select bioguide_id, congress from {table} order by congress desc"):
        fetched[row["bioguide_id"]].append(row["congress"])
    return fetched


def member_lists(bioguide_id: str, fetched: dict[str, list[int]], bills: dict) -> list[dict] | None:
    """A member's sponsored or cosponsored bills as one group per fetched Congress, newest
    first ({"congress": 120, "bills": [...]}), or None when no list has been fetched."""
    if bioguide_id not in fetched:
        return None
    return [{"congress": c, "bills": bills.get((bioguide_id, c), [])} for c in fetched[bioguide_id]]


def member_vote_areas(rows: list[dict]) -> dict[str, list[dict]]:
    """member_policy_area_stats rows (ordered by member, Congress newest first, then most roll
    calls) as each member's groups: [{"congress": 119, "areas": [...]}, ...]."""
    out: dict[str, list[dict]] = defaultdict(list)
    for row in rows:
        row = dict(row)
        bioguide_id, congress = row.pop("bioguide_id"), int(row.pop("congress"))
        groups = out[bioguide_id]
        if not groups or groups[-1]["congress"] != congress:
            groups.append({"congress": congress, "areas": []})
        groups[-1]["areas"].append(row)
    return dict(out)


def member_agreement(rows: list[dict]) -> dict[str, list[dict]]:
    """senator_pair_agreement rows (one per pair, bioguide_id_a before bioguide_id_b) as each
    senator's groups, one per Congress, newest first: [{"congress": 119, "colleagues": [...]}].
    Each colleague is the other senator of a pair, most roll calls both voted on first."""
    by_member: dict[str, dict[int, list[dict]]] = defaultdict(lambda: defaultdict(list))
    for row in rows:
        counts = {k: row[k] for k in ("shared_roll_calls", "both_voted", "same_votes", "different_votes",
                                      "same_votes_pct")}
        congress = int(row["congress"])
        for member, colleague in ((row["bioguide_id_a"], row["bioguide_id_b"]),
                                  (row["bioguide_id_b"], row["bioguide_id_a"])):
            by_member[member][congress].append({"bioguide_id": colleague, **counts})
    return {
        member: [
            {"congress": congress,
             "colleagues": sorted(colleagues, key=lambda c: (-c["both_voted"], c["bioguide_id"]))}
            for congress, colleagues in sorted(groups.items(), reverse=True)
        ]
        for member, groups in by_member.items()
    }


def with_measure_label(vote: dict) -> dict:
    """Add the measure number in citation form ("H RES 1655" -> "H.Res. 1655") for display.
    A Senate vote on an amendment records no measure number, only the measure the
    amendment is to, which staging gives as its bill: that bill's citation is the label."""
    label = measure_label(vote)
    if not label and vote.get("bill_type") and vote.get("bill_number"):
        label = bill_label(vote["bill_type"], vote["bill_number"])
    return {**vote, "measure_label": label}


def with_bot_posts(vote: dict) -> dict:
    """Add whether the bot posts the vote (yan.bot.rules), so the site can list the same votes."""
    return {**vote, "bot_posts": decide(vote).post}


def summary_document(summary: dict | None) -> dict | None:
    """The CRS summary for a vote's measure, its HTML reduced to formatting tags."""
    if not summary or not (html := summary_html.clean(summary["summary_html"])):
        return None
    return {
        "html": html,
        "version": summary["action_desc"],
        "version_date": summary["action_date"],
        "version_code": summary["version_code"],
    }


SEAT_FIELDS = ("chamber", "state", "district", "party", "caucus_party")


def members_as_of_vote(positions: list[dict], members: dict[str, dict]) -> dict[str, dict]:
    """Party, caucus and seat on the vote date, for the members whose latest (in members.json) differ."""
    as_of = {}
    for p in positions:
        seat = {field: p[field] for field in SEAT_FIELDS}
        latest = members[p["bioguide_id"]]
        if seat != {field: latest[field] for field in SEAT_FIELDS}:
            as_of[p["bioguide_id"]] = seat
    return as_of


def vote_document(vote: dict, positions: list[dict], members: dict[str, dict], summary: dict | None = None,
                  path: dict | None = None) -> dict:
    party_totals = defaultdict(lambda: defaultdict(int))
    caucus_majority = {}
    against = []
    for p in positions:
        party_totals[p["party"]][p["position"]] += 1
        caucus_majority[p["caucus_party"]] = p["caucus_majority_position"]
        if p["voted_against_party_majority"]:
            against.append({
                "bioguide_id": p["bioguide_id"],
                "member_label": p["member_label"],
                "position": p["position_raw"],
            })
    doc = {
        "vote": vote,
        "party_totals": {party: dict(counts) for party, counts in party_totals.items()},
        "caucus_majority_position": caucus_majority,
        "against_party_majority": against,
        "members_as_of_vote": members_as_of_vote(positions, members),
        "positions": {p["bioguide_id"]: p["position_raw"] for p in positions},
        "summary": summary_document(summary),
        "path": path,
    }
    # Only on a Speaker election, so the rest of the files stay as they were.
    if vote.get("question") == SPEAKER_QUESTION:
        doc["speaker_election"] = speaker_election(vote, positions)
    return doc


def speaker_election(vote: dict, positions: list[dict]) -> dict:
    """Votes for each candidate by party on the vote date, and the label ("Johnson (R-LA-4)")
    of the member the result names, or None when it matches no voter."""
    by_party = defaultdict(lambda: defaultdict(int))
    for p in positions:
        if p["position"] == "other":
            by_party[p["party"]][p["position_raw"]] += 1
    labels = {p["bioguide_id"]: p["member_label"] for p in positions}
    return {
        "result_label": labels.get(vote.get("result_bioguide_id")),
        "votes_by_party": {party: dict(votes) for party, votes in by_party.items()},
    }


def _title_key(title: str | None) -> str:
    """A title for comparing two listings of one measure: case, spacing, curly quotes,
    ", as amended" and a trailing year ("CHILD Act of 2026") set aside."""
    key = " ".join((title or "").replace("’", "'").lower().split())
    key = re.sub(r",?\s+as amended$", "", key)
    return re.sub(r"\s+of \d{4}$", "", key)


def schedule_names(items: list[dict], votes: dict[str, dict]) -> dict[str, dict]:
    """The House floor schedule's name for a measure, by vote ID, on a roll call on the
    other chamber's amendment ("Senate amendment to H.R. 2347") whose title the schedule
    gives differently from the Clerk's vote record. An amendment can replace a bill's
    text and rename it; the Clerk keeps the bill's own name.

    Other items are left out: their titles differ only in form (a year, "as amended",
    a rule's wording)."""
    names = {}
    for item in items:  # earliest week first
        vote = votes.get(item["vote_id"]) if item["chamber"] == "house" else None
        if not vote or not item["bill_type"]:
            continue
        label = amended_bill_label(item["measure_number"], item["bill_type"], item["bill_number"])
        title = " ".join((item["title"] or "").split())
        if label and title and _title_key(title) != _title_key(vote["measure_title"]):
            names.setdefault(item["vote_id"], {"measure": label, "title": title, "week_date": item["week_date"]})
    return names


def floor_schedule_document(items: list[dict], senate_sessions: list[dict], house_days: list[dict]) -> dict:
    """Floor schedule items with a display label, when the Senate is next set to convene,
    and each chamber's floor status.

    The label is the citation form for bills and resolutions ("H.Res. 1650"), else
    the number as listed ("PN1272-3", "H. Res. ___"); amendments name what they amend
    ("Amendment to H.R. 2347" when the amendment's own number is missing, "Senate
    amendment to H.R. 2347" for one between the houses, which carries the bill's type).
    """
    for item in items:
        label = (
            (amended_bill_label(item["measure_number"], item["bill_type"], item["bill_number"])
             or bill_label(item["bill_type"], item["bill_number"]))
            if item["bill_type"] else item["measure_number"]
        )
        item["measure_label"] = f"{label or 'Amendment'} to {item['amends']}" if item["amends"] else label or None
    latest = senate_sessions[-1] if senate_sessions else {}
    # senate.gov flags a pro forma session on the session before it, so one
    # under way (no adjournment yet) is pro forma if the previous row says so.
    previous = senate_sessions[-2] if len(senate_sessions) > 1 else {}
    senate_open = latest and not latest.get("adjourn_time_et") and previous.get("next_convene_pro_forma") is not True
    house = house_days[-1] if house_days else {}
    return {
        "items": items,
        # Set when the Senate adjourns; null while it's in session or before any data.
        "senate_next_convene_et": latest.get("next_convene_time_et"),
        "floor_status": {
            "senate": floor_status(
                convened=latest.get("convene_time_et") if senate_open else None,
                next_convene=latest.get("next_convene_time_et"),
                pro_forma=latest.get("next_convene_pro_forma"),
            ),
            "house": floor_status(
                convened=house.get("convene_time_et") if house and not house.get("adjourned") else None,
                next_convene=house.get("next_convene_time_et") if house.get("adjourned") else None,
                pro_forma=None,  # The Clerk's file doesn't say.
            ),
        },
    }


def floor_status(convened: dt.datetime | None, next_convene: dt.datetime | None, pro_forma: bool | None) -> dict:
    """A chamber's floor status as of the latest data: when it convened if it hadn't
    adjourned yet, else when it next convenes and whether that's a pro forma session
    (null when not recorded). Times carry their Eastern offset, so a browser can
    compare them with its own clock."""
    return {
        "convened_at": _eastern(convened),
        "next_convene_at": _eastern(next_convene),
        "next_convene_pro_forma": pro_forma,
    }


def _eastern(value: dt.datetime | None) -> dt.datetime | None:
    return value.replace(tzinfo=EASTERN) if value else None


SESSION_CHAMBERS = ("house", "senate")


def session_days_document(rows: list[dict]) -> dict[str, list[dict]]:
    """The session_days mart by chamber, oldest first: when each sitting convened and
    adjourned (with the Eastern offset, as text) and the Senate's pro forma flag."""
    doc = {chamber: [] for chamber in SESSION_CHAMBERS}
    for row in rows:
        adjourned = _eastern(row["adjourn_time_et"])
        doc[row["chamber"]].append({
            "date": row["session_date"].isoformat(),
            "congress": row["congress"],
            "convened_at": _eastern(row["convene_time_et"]).isoformat(),
            "adjourned_at": adjourned.isoformat() if adjourned else None,
            "pro_forma": row["pro_forma"],
        })
    for sittings in doc.values():
        sittings.sort(key=lambda s: s["convened_at"])
    return doc


def load_session_days(path: Path) -> dict[str, list[dict]]:
    """The last export's session_days.json, or an empty log if there is none.

    Read before anything is written, and checked here, so a malformed log fails the
    run with nothing changed rather than partway through the writes."""
    logged = json.loads(path.read_text()) if path.exists() else {}
    if not isinstance(logged, dict):
        raise ValueError(f"{path}: must be an object")
    log = {chamber: logged.get(chamber, []) for chamber in SESSION_CHAMBERS}
    for chamber, sittings in log.items():
        if not isinstance(sittings, list):
            raise ValueError(f"{path}: {chamber} must be a list")
        for n, s in enumerate(sittings):
            if not (isinstance(s, dict) and isinstance(s.get("date"), str) and isinstance(s.get("convened_at"), str)):
                raise ValueError(f"{path}: {chamber} entry {n} needs a date and convened_at")
    return log


def merge_session_days(logged: dict[str, list[dict]], current: dict[str, list[dict]]) -> dict[str, list[dict]]:
    """Every sitting logged so far, plus the floor files' (`current`, from
    session_days_document), oldest first.

    The floor files hold only recent sittings (this session for the Senate, this week
    for the House), so the log is what keeps the rest. On a date the files cover, they
    replace what was logged, so a time the source has since corrected, or an
    adjournment recorded after the last run, doesn't leave a stale entry."""
    merged = {}
    for chamber in SESSION_CHAMBERS:
        sittings = current.get(chamber, [])
        covered = {s["date"] for s in sittings}
        kept = [s for s in logged.get(chamber, []) if s["date"] not in covered]
        merged[chamber] = sorted(kept + sittings, key=lambda s: s["convened_at"])
    return merged


def meta_document(votes: list[dict], members: list[dict]) -> dict:
    # Chamber -> Congress -> session -> latest roll number (roll numbers restart each session).
    latest = defaultdict(lambda: defaultdict(dict))
    for v in votes:
        by_session = latest[v["chamber"]][str(v["congress"])]
        key = str(v["session"])
        by_session[key] = max(by_session.get(key, 0), v["roll_number"])
    return {
        "congress": CONGRESS,
        "vote_count": len(votes),
        "member_count": len(members),
        "latest_vote_date": max((v["vote_date"] for v in votes), default=None),
        "latest_roll_number": latest,
    }
