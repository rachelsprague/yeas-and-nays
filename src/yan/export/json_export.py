"""Export the dbt marts to small, deterministic JSON files under data/out/.

    data/out/meta.json            congress, counts, latest roll number per chamber/session
    data/out/members.json         one entry per member, with their stats this Congress
    data/out/members/{bioguide}.json  one member: bills and resolutions they introduced
                                  and cosponsored (with the date they signed on, null
                                  until known), per Congress, newest first
                                  (each list is null until first fetched), their
                                  Congressional Directory biography (null if none),
                                  their current committee assignments, and how they
                                  voted by policy area, per Congress, newest first,
                                  and what their campaign reported to the FEC
                                  (null if no totals are saved)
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
                                  when it differs (kept once found), and on a House
                                  vote, who made the motion it decided (motion_by)
                                  or offered the amendment (amendment_by), when the
                                  Clerk's record names one member, and on a Senate
                                  amendment vote, its sponsor from Congress.gov
                                  (amendment_by) (yan.export.movers)
    data/out/bills/{bill_id}.json one bill or resolution whose chambers had differences
                                  to resolve: each official text version and each CRS
                                  summary of a version, oldest first (yan.export.bill_versions)
    data/out/lobbying/{bill_id}.json  one bill or resolution with a roll call here that
                                  current lobbying reports (LDA.gov) name: how many
                                  organizations and reports, the Congress's median,
                                  and each report by quarter, newest quarter first,
                                  clients alphabetically (yan.export.lobbying)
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
    data/out/house_floor_motions.json  motions made on the House floor and the results
                                  of motions, from the Clerk's floor proceedings,
                                  oldest first, for who made the motion a roll call
                                  decided; kept once logged (merge_motions)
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

run() reads the warehouse and writes every file; the documents are built by area, in
yan.export.members, votes, committees, senate_log, laws, floor, movers, bill_versions and
lobbying (plus corrections and bill_path).

Each file and field is described on the site's /data/ page, from
site/_data/exports/ (one file per export); `make datatest` fails when a field
here isn't listed there, so add a line there for any new field, and a file
there for any new export.

Output is a pure function of the warehouse and the corrections seen so far:
keys are sorted, each list element sits on its own line, and nothing
time-of-run is written except the date a new correction is first seen. A
re-run with no new data produces no git diff. senate_floor_actions.json,
senate_voice_confirmations.json, closed_meetings.json, hearings.json,
open_meetings.json, session_days.json and house_floor_motions.json, like
corrections.json, also keep what earlier exports logged.

A past Congress's votes never leave the site: if a vote from before the
current Congress is in the existing votes.json but not the warehouse (its raw
files lost), export fails before writing anything, so the run commits nothing
and the vote's page stays up.
"""

import datetime as dt
import json
import logging
from collections import defaultdict
from pathlib import Path
from types import SimpleNamespace

import duckdb

from yan.config import CONGRESS, OUT_DIR, WAREHOUSE_PATH
from yan.export import corrections as corrections_log
from yan.export.bill_path import vote_path
from yan.export.bill_versions import DIFFERENCES_MILESTONES, bill_versions_documents
from yan.export.committees import (
    closed_meetings_document, committees_document, hearings_document, load_logged_meetings,
    member_assignments, merge_logged_meetings,
)
from yan.export.common import EASTERN
from yan.export.floor import (
    floor_schedule_document, load_session_days, merge_session_days, schedule_names, session_days_document,
)
from yan.export.laws import awaiting_document, bill_funnel_document, laws_document, policy_area_introduced_document
from yan.export.movers import ClerkNames, load_motions, merge_motions, vote_movers
from yan.export.lobbying import lobbying_documents
from yan.export.members import member_agreement, member_campaign_finance, member_lists, member_vote_areas
from yan.export.senate_log import (
    load_senate_actions, load_voice_confirmations, merge_senate_actions, merge_voice_confirmations,
    senate_passages,
)
from yan.export.votes import meta_document, vote_document, with_bot_posts, with_measure_label
from yan.measures import bill_label

log = logging.getLogger(__name__)

VOTE_ORDER = "vote_time_et desc, chamber, roll_number desc"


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
    """`today` (the Eastern date by default) dates any correction first seen this run.

    Three phases: read every table, check what's on disk (nothing has been written yet,
    so a failure leaves the files as they were), then write one area at a time. Each
    area has a `_read_*` and a `_write_*` function; a new export adds one of each and
    a line to the phase it belongs in. A writer may use only what the writers before
    it return, in the order below."""
    today = today or dt.datetime.now(EASTERN).date()
    con = duckdb.connect(str(warehouse), read_only=True)
    try:
        w = SimpleNamespace(
            people=_read_people(con), votes=_read_votes(con), floor=_read_floor(con),
            committees=_read_committees(con), senate=_read_senate_log(con), laws=_read_laws_and_stats(con),
            bill_versions=_read_bill_versions(con), lobbying=_read_lobbying(con),
        )
    finally:
        con.close()

    check_past_votes_kept(out_dir, w.votes.votes)
    # Read before anything is written, so a malformed file fails the run with nothing changed.
    logged = SimpleNamespace(
        closed_meetings=load_logged_meetings(out_dir / "closed_meetings.json", "meetings"),
        hearings=load_logged_meetings(out_dir / "hearings.json", "hearings"),
        open_meetings=load_logged_meetings(out_dir / "open_meetings.json", "meetings"),
        session_days=load_session_days(out_dir / "session_days.json"),
        confirmations=load_voice_confirmations(out_dir / "senate_voice_confirmations.json"),
        motions=load_motions(out_dir / "house_floor_motions.json"),
    )

    out = _Writer(out_dir)
    _write_roster(out, w)
    latest_votes = _latest_votes(w.votes.votes)
    senate_log = _write_senate_log(out, w, logged, latest_votes)
    _write_laws_and_stats(out, w, latest_votes)
    movers = _write_motions(out, w, logged)
    _write_votes(out, w, today, latest_votes, senate_log, movers)
    assignments_by = _write_committees(out, w)
    _write_members(out, w, assignments_by)
    _write_bill_versions(out, w)
    _write_lobbying(out, w)
    _write_floor(out, w, logged)
    _write_meetings(out, w, logged)
    _write_meta(out, w)
    log.info("export: %d votes, %d members, %d files changed", len(w.votes.votes), len(w.people.members), out.changed)


class _Writer:
    """Writes the export's files and counts those that changed."""

    def __init__(self, out_dir: Path):
        self.dir = out_dir
        self.changed = 0

    def write(self, path: str | Path, document: dict) -> None:
        self.changed += write_if_changed(self.dir / path, dumps(document))

    def remove_other_files(self, folder: str, keep: set[str]) -> None:
        """Delete the folder's files that aren't in `keep` (a vote or member no longer exported)."""
        for path in (self.dir / folder).glob("*.json"):
            if path.name not in keep:
                path.unlink()
                self.changed += 1


def _read_people(con) -> SimpleNamespace:
    """Members, their stats, bills and biographies."""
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
    campaign_finance = member_campaign_finance(_rows(con, "select * from member_campaign_finance"))
    return SimpleNamespace(
        members=members, member_congresses=member_congresses, sponsored=sponsored, cosponsored=cosponsored,
        bios=bios, vote_areas=vote_areas, agreement=agreement, campaign_finance=campaign_finance,
        sponsored_fetched=_fetched_lists(con, "sponsored_lists"),
        cosponsored_fetched=_fetched_lists(con, "cosponsored_lists"),
    )


def _read_votes(con) -> SimpleNamespace:
    """Votes, every member's position, and what each vote's page shows about its measure."""
    votes = [with_bot_posts(with_measure_label(v)) for v in _rows(con, f"select * from votes order by {VOTE_ORDER}")]
    positions = _rows(con, """
        select vote_id, bioguide_id, member_label, chamber, state, district, party, caucus_party, position_raw,
               position, caucus_majority_position, voted_against_party_majority
        from positions
        order by vote_id, member_label, bioguide_id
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
    return SimpleNamespace(votes=votes, positions=positions, milestones=milestones,
                           joint_resolution_titles=joint_resolution_titles, summaries=summaries)


def _read_bill_versions(con) -> SimpleNamespace:
    """Text versions and CRS summaries of the measures whose chambers had differences to resolve."""
    milestones = ", ".join(f"'{m}'" for m in DIFFERENCES_MILESTONES)
    differed = f"""
        bill_id in (
            select congress || '-' || bill_type || '-' || bill_number from bill_milestones
            where milestone in ({milestones})
        )
    """
    text_versions = _rows(con, f"""
        select bill_id, version_order, version_type, version_date, text_url, pdf_url
        from bill_text_versions
        where {differed}
    """)
    summaries = _rows(con, f"""
        select bill_id, summary_order, version_code, action_date, action_desc, summary_html, same_as_previous
        from bill_version_summaries
        where {differed}
    """)
    return SimpleNamespace(text_versions=text_versions, summaries=summaries)


def _read_lobbying(con) -> SimpleNamespace:
    """The measures with a vote that current lobbying reports name, and those reports."""
    measures = _rows(con, "select * from bill_lobbying")
    filings = _rows(con, """
        select bill_id, filing_uuid, filing_type, filing_year, quarter, posted_date, filing_url,
               client_id, client_name, registrant_name
        from bill_lobbying_filings
    """)
    return SimpleNamespace(measures=measures, filings=filings)


def _read_floor(con) -> SimpleNamespace:
    """The floor schedules and when each chamber convened."""
    items = _rows(con, """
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
    # Evidence that a session senate.gov scheduled as pro forma is doing business.
    # Across every Congress: only a roll call at or after the sitting's time counts.
    (latest_senate_roll_call,) = con.execute(
        "select max(vote_time_et) from votes where chamber = 'senate'").fetchone()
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
    motions = _rows(con, """
        select action_id, congress, action_time_et, legislative_day, measure_number, line, motion, mover,
               vote_id
        from house_floor_motions
    """)
    clerk_names = _rows(con, """
        select congress, clerk_name, bioguide_id, state, first_vote_date, last_vote_date
        from house_clerk_names
    """)
    # Only a sponsor the roll call lists (one of the vote's positions), which is what
    # scripts/check_data_artifact.py requires of a Senate amendment_by.
    senate_sponsors = dict(con.execute("""
        select s.vote_id, s.bioguide_id
        from senate_amendment_sponsors s
        where exists (select 1 from positions p where p.vote_id = s.vote_id and p.bioguide_id = s.bioguide_id)
    """).fetchall())
    return SimpleNamespace(items=items, senate_sessions=senate_sessions,
                           latest_senate_roll_call=latest_senate_roll_call, house_days=house_days,
                           session_days=session_days, motions=motions, clerk_names=clerk_names,
                           senate_sponsors=senate_sponsors)


def _read_committees(con) -> SimpleNamespace:
    """Committees, their members, and their meetings and hearings."""
    committees = _rows(con, """
        select committee_id, parent_committee_id, chamber, name, url, minority_url,
               jurisdiction, jurisdiction_source, member_count
        from committees
        order by committee_id
    """)
    members = _rows(con, """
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
    meeting_witnesses = _rows(con, """
        select meeting_id, name, organization, position
        from committee_meeting_witnesses
        order by meeting_id, ordinal
    """)
    return SimpleNamespace(
        committees=committees, members=members, closed_meetings=closed_meetings, meeting_ids=meeting_ids,
        hearings=hearings, open_meetings=open_meetings, meeting_committees=meeting_committees,
        meeting_witnesses=meeting_witnesses,
    )


def _read_senate_log(con) -> SimpleNamespace:
    """What the Senate did without a roll call, from its daily floor log."""
    actions = _rows(con, """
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
    return SimpleNamespace(actions=actions, floor_log_days=floor_log_days, voice_confirmations=voice_confirmations)


def _read_laws_and_stats(con) -> SimpleNamespace:
    """Laws and vetoes, bill counts, trends and Supreme Court arguments."""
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
    return SimpleNamespace(outcomes=outcomes, awaiting=awaiting, funnel=funnel, area_counts=area_counts,
                           trends=trends, court_arguments=court_arguments)


def _latest_votes(votes: list[dict]) -> dict:
    """(congress, bill type, bill number) -> the measure's latest vote ID."""
    latest = {}
    for vote in votes:  # newest first
        if vote["bill_type"]:
            latest.setdefault((vote["congress"], vote["bill_type"], vote["bill_number"]), vote["vote_id"])
    return latest


def _write_roster(out: _Writer, w: SimpleNamespace) -> None:
    """members.json and votes.json."""
    congresses_by = defaultdict(list)
    for row in w.people.member_congresses:
        congresses_by[row.pop("bioguide_id")].append(row)
    for member in w.people.members:
        member["congresses"] = congresses_by[member["bioguide_id"]]
    out.write("members.json", {"congress": CONGRESS, "members": w.people.members})
    out.write("votes.json", {"congress": CONGRESS, "votes": w.votes.votes})


def _write_senate_log(out: _Writer, w: SimpleNamespace, logged: SimpleNamespace, latest_votes: dict) -> list[dict]:
    """The Senate's floor actions and voice confirmations; returns the merged floor actions."""
    senate_log = merge_senate_actions(
        load_senate_actions(out.dir / "senate_floor_actions.json"),
        [a for a in w.senate.actions if a["source"] == "floor_log"], w.senate.floor_log_days, latest_votes,
    )
    out.write("senate_floor_actions.json", {"actions": senate_log})
    out.write("senate_voice_confirmations.json",
              {"days": merge_voice_confirmations(logged.confirmations, w.senate.voice_confirmations,
                                                 w.senate.floor_log_days)})
    return senate_log


def _write_laws_and_stats(out: _Writer, w: SimpleNamespace, latest_votes: dict) -> None:
    """Laws and vetoes, Supreme Court arguments, the bill funnel, policy-area counts and trends."""
    laws = w.laws
    out.write("laws_and_vetoes.json", {"outcomes": laws_document(laws.outcomes, latest_votes),
                                       "awaiting": awaiting_document(laws.awaiting, latest_votes)})
    out.write("supreme_court_arguments.json", {"arguments": laws.court_arguments})
    out.write("bill_funnel.json", bill_funnel_document(laws.funnel))
    out.write("policy_area_introduced.json", policy_area_introduced_document(laws.area_counts))
    out.write("trends.json", {"months": laws.trends})


def _write_motions(out: _Writer, w: SimpleNamespace, logged: SimpleNamespace) -> dict[str, dict]:
    """house_floor_motions.json; returns who made the motion or offered the amendment
    each House vote decided, and the sponsor of each Senate amendment voted on, by vote
    ID, for its file."""
    log = merge_motions(logged.motions, w.floor.motions)
    out.write("house_floor_motions.json", {"lines": log})
    return vote_movers(w.votes.votes, log, ClerkNames(w.floor.clerk_names), w.floor.senate_sponsors)


def _write_votes(out: _Writer, w: SimpleNamespace, today: dt.date, latest_votes: dict,
                 senate_log: list[dict], movers: dict[str, dict]) -> None:
    """Each vote's file and corrections.json."""
    v = w.votes
    # After _write_roster, which adds each member's `congresses` to these same dicts.
    members_by_id = {m["bioguide_id"]: m for m in w.people.members}
    by_vote = defaultdict(list)
    for p in v.positions:
        by_vote[p["vote_id"]].append(p)
    passages = senate_passages(w.senate.actions, senate_log)

    vote_dir = out.dir / "votes"
    docs = {}
    for vote in v.votes:
        bill = (vote["congress"], vote["bill_type"], vote["bill_number"])
        docs[vote["vote_id"]] = vote_document(vote, by_vote[vote["vote_id"]], members_by_id,
                                              v.summaries.get(vote["vote_id"]),
                                              vote_path(vote, v.milestones.get(bill, {}), passages.get(bill),
                                                        v.joint_resolution_titles.get(bill)))
        docs[vote["vote_id"]].update(movers.get(vote["vote_id"], {}))

    # Compared with the files from the last export before they're overwritten.
    corrections = merge_corrections(corrections_log.load(out.dir / "corrections.json"),
                                    corrections_log.find(vote_dir, docs, today.isoformat()))
    corrections_by = defaultdict(list)
    for c in corrections:
        corrections_by[c["vote_id"]].append({k: x for k, x in c.items() if k != "vote_id"})
    out.write("corrections.json", {"corrections": corrections})

    # The House keeps only this week's and next week's floor schedules on hand, so a name
    # found once is kept from the vote's last export after its week drops off.
    names = schedule_names(w.floor.items, {x["vote_id"]: x for x in v.votes})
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
        out.write(path.relative_to(out.dir), doc)

    # Remove files for votes no longer in the warehouse.
    out.remove_other_files("votes", expected)


def _write_committees(out: _Writer, w: SimpleNamespace) -> dict:
    """committees.json; returns each member's current assignments, for their files."""
    c = w.committees
    out.write("committees.json", {"committees": committees_document(c.committees, c.members)})
    return member_assignments(c.committees, c.members)


def _write_members(out: _Writer, w: SimpleNamespace, assignments_by: dict) -> None:
    """One file per member: bills, biography, committees, votes by policy area and agreement."""
    p = w.people
    sponsored_by, cosponsored_by = defaultdict(list), defaultdict(list)
    for bills, by_list in ((p.sponsored, sponsored_by), (p.cosponsored, cosponsored_by)):
        for bill in bills:
            bill["measure_label"] = bill_label(bill["bill_type"], bill["bill_number"])
            by_list[(bill.pop("bioguide_id"), bill.pop("congress"))].append(bill)

    expected = set()
    for member in p.members:
        name = f"{member['bioguide_id']}.json"
        expected.add(name)
        bioguide_id = member["bioguide_id"]
        doc = {
            "bioguide_id": bioguide_id,
            # One list per Congress, newest first, for each Congress whose list has been
            # fetched. Null until any is (a fetch can fail, and cosponsored lists fill in over
            # several runs), so the site can leave the section out rather than show none.
            "sponsored": member_lists(bioguide_id, p.sponsored_fetched, sponsored_by),
            "cosponsored": member_lists(bioguide_id, p.cosponsored_fetched, cosponsored_by),
            # From the newest Congressional Directory, as printed; null when it has none.
            "bio": p.bios.get(bioguide_id),
            # Current assignments only (congress-legislators publishes no others); empty
            # for former members and before committees are assigned.
            "committees": assignments_by.get(bioguide_id, []),
            # How the member voted by policy area, one group per Congress, newest first.
            "votes_by_area": p.vote_areas.get(bioguide_id, []),
            # How often the member voted the same way as each senator from their state who
            # served at the same time, one group per Congress, newest first. Empty for House
            # members.
            "agreement": p.agreement.get(bioguide_id, []),
            # What the member's campaign reported to the FEC: the newest election in full,
            # and every election's totals. Null when no FEC totals are saved for them.
            "campaign_finance": p.campaign_finance.get(bioguide_id),
        }
        out.write(Path("members") / name, doc)
    out.remove_other_files("members", expected)


def _write_bill_versions(out: _Writer, w: SimpleNamespace) -> None:
    """One file per measure whose chambers had differences to resolve: its text versions and CRS summaries."""
    docs = bill_versions_documents(w.bill_versions.text_versions, w.bill_versions.summaries)
    expected = set()
    for bill_id, doc in docs.items():
        name = f"{bill_id}.json"
        expected.add(name)
        out.write(f"bills/{name}", doc)
    out.remove_other_files("bills", expected)


def _write_lobbying(out: _Writer, w: SimpleNamespace) -> None:
    """One file per measure with a vote that current lobbying reports name."""
    docs = lobbying_documents(w.lobbying.measures, w.lobbying.filings)
    expected = set()
    for bill_id, doc in docs.items():
        name = f"{bill_id}.json"
        expected.add(name)
        out.write(f"lobbying/{name}", doc)
    out.remove_other_files("lobbying", expected)


def _write_floor(out: _Writer, w: SimpleNamespace, logged: SimpleNamespace) -> None:
    """The floor schedule and the days each chamber convened."""
    f = w.floor
    out.write("floor_schedule.json", floor_schedule_document(f.items, f.senate_sessions, f.house_days,
                                                                f.latest_senate_roll_call))
    out.write("session_days.json", merge_session_days(logged.session_days, session_days_document(f.session_days)))


def _write_meetings(out: _Writer, w: SimpleNamespace, logged: SimpleNamespace) -> None:
    """Closed meetings, hearings and open meetings."""
    c = w.committees
    out.write("closed_meetings.json", {"meetings": merge_logged_meetings(
        logged.closed_meetings, closed_meetings_document(c.closed_meetings, c.meeting_committees), c.meeting_ids,
    )})
    out.write("hearings.json", {"hearings": merge_logged_meetings(
        logged.hearings, hearings_document(c.hearings, c.meeting_committees, c.meeting_witnesses), c.meeting_ids,
    )})
    out.write("open_meetings.json", {"meetings": merge_logged_meetings(
        logged.open_meetings, closed_meetings_document(c.open_meetings, c.meeting_committees), c.meeting_ids,
    )})


def _write_meta(out: _Writer, w: SimpleNamespace) -> None:
    """meta.json: the counts and latest roll numbers."""
    meta = meta_document(w.votes.votes, w.people.members)
    # False when no Congress.gov sponsored list has been fetched (e.g. no API key), so the
    # site can hide the section instead of showing every member with no bills.
    meta["has_sponsored_bills"] = bool(w.people.sponsored_fetched)
    out.write("meta.json", meta)


def merge_corrections(logged: list[dict], found: list[dict]) -> list[dict]:
    """Logged corrections, then each new one that isn't its vote's latest logged change. A
    run that sees again a change already logged (a re-run, or a local export over committed
    data) keeps the logged entry and its first date. A change that
    repeats an older one (X to Y, back to X, then to Y again) is still logged."""
    def change(c):
        return _compact(c["fields"]), _compact(c["positions"])
    latest = {c["vote_id"]: change(c) for c in logged}
    return logged + [c for c in found if latest.get(c["vote_id"]) != change(c)]


def _fetched_lists(con, table: str) -> dict[str, list[int]]:
    """Bioguide ID -> the Congresses whose list of this kind has been fetched, newest first."""
    fetched = defaultdict(list)
    for row in _rows(con, f"select bioguide_id, congress from {table} order by congress desc"):
        fetched[row["bioguide_id"]].append(row["congress"])
    return fetched
