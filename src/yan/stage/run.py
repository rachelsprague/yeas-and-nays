"""Parse everything under data/raw/ and write Parquet tables to data/staged/."""

import logging
from collections.abc import Callable
from operator import itemgetter

import pyarrow as pa
import pyarrow.parquet as pq

from yan.config import RAW_DIR, STAGED_DIR
from yan.measures import parse_amended_measure, parse_measure
from yan.stage import (
    billstatus, committee_meetings, committees, congress_gov, directory, fec, floor, house, lda, legislators,
    senate, supreme_court,
)

log = logging.getLogger(__name__)

# Explicit schemas so an empty table (e.g. no votes yet) still has columns.
STRING_COLUMNS = {
    "house_votes": [
        "source_file", "congress", "session", "rollcall_num", "legis_num", "vote_question",
        "vote_type", "vote_result", "action_date", "action_time_etz", "vote_desc",
        "amendment_num", "amendment_author", "yea_total", "nay_total", "present_total",
        "not_voting_total", "bill_type", "bill_number",
    ],
    "house_positions": [
        "source_file", "congress", "session", "rollcall_num", "bioguide_id", "name",
        "party", "state", "vote",
    ],
    "senate_votes": [
        "source_file", "congress", "session", "vote_number", "vote_date", "modify_date",
        "vote_question_text", "vote_document_text", "vote_result_text", "question",
        "vote_title", "majority_requirement", "vote_result", "document_type",
        "document_number", "document_name", "document_title", "document_short_title",
        "amendment_number", "amendment_to_document_number", "amendment_purpose", "yeas", "nays",
        "present", "absent", "tie_breaker_by_whom", "tie_breaker_vote", "bill_type", "bill_number",
    ],
    "senate_positions": [
        "source_file", "congress", "session", "vote_number", "lis_member_id", "member_full",
        "first_name", "last_name", "party", "state", "vote_cast",
    ],
    "legislator_terms": [
        "bioguide_id", "term_type", "term_start", "term_end", "state", "party", "caucus",
        "url", "contact_form", "phone", "office",
    ],
    "legislator_leadership_roles": ["bioguide_id", "title", "chamber", "start", "end"],
    "legislator_social_media": [
        "bioguide_id", "twitter", "facebook", "instagram", "youtube", "youtube_id", "mastodon", "bluesky",
    ],
    "bills": [
        "source_file", "congress", "bill_type", "bill_number", "title", "introduced_date",
        "origin_chamber", "sponsor_bioguide_id", "sponsor_full_name", "cosponsor_count",
        "policy_area", "latest_action_date", "latest_action_text", "legislation_url", "update_date",
    ],
    "sponsored_bills": [
        "source_file", "bioguide_id", "congress", "bill_type", "bill_number", "title",
        "introduced_date", "latest_action_date", "latest_action_text", "policy_area",
    ],
    "sponsored_lists": ["source_file", "bioguide_id", "congress", "bill_count"],
    "cosponsored_bills": [
        "source_file", "bioguide_id", "congress", "bill_type", "bill_number", "title",
        "introduced_date", "latest_action_date", "latest_action_text", "policy_area",
    ],
    "cosponsored_lists": ["source_file", "bioguide_id", "congress", "bill_count"],
    "bill_summaries": [
        "source_file", "congress", "bill_type", "bill_number", "version_code", "action_date",
        "action_desc", "update_date", "summary_html",
    ],
    "senate_amendments": ["source_file", "congress", "amendment_number", "sponsor_bioguide_id", "sponsor_full_name"],
    "bill_actions": [
        "source_file", "congress", "bill_type", "bill_number", "action_date", "action_code",
        "action_type", "source_system_code", "action_text",
    ],
    "bill_text_versions": [
        "source_file", "congress", "bill_type", "bill_number", "position", "version_type", "version_date",
        "text_url", "pdf_url",
    ],
    "legislator_party_affiliations": [
        "bioguide_id", "term_start", "affiliation_start", "affiliation_end", "party", "caucus",
    ],
    "house_floor_items": [
        "source_file", "congress", "week_date", "category", "category_order", "item_id", "item_order",
        "legis_num", "floor_text", "add_date", "remove_date", "bill_type", "bill_number",
    ],
    "senate_floor_actions": [
        "source_file", "congress", "activity_date", "docnum", "document_prefix", "document_num", "amends",
        "sponsor_name", "document_title", "status_order", "status_text", "bill_type", "bill_number",
    ],
    "senate_session_days": [
        "source_file", "congress", "legislative_day", "convene_time", "adjourn_time", "next_convene_time",
        "next_convene_pro_forma",
    ],
    "house_floor_days": [
        "source_file", "congress", "legislative_day", "convene_time", "adjourn_time", "finished",
        "next_convene_time",
    ],
    "house_floor_actions": [
        "source_file", "congress", "action_id", "action_code", "action_time", "measure_number",
        "action_text", "bill_type", "bill_number",
    ],
    "house_floor_motions": [
        "source_file", "congress", "action_id", "action_time", "measure_number", "line", "motion", "mover",
        "roll_number",
    ],
    "committees": [
        "committee_id", "parent_committee_id", "committee_type", "name", "url", "minority_url",
        "jurisdiction", "jurisdiction_source",
    ],
    "committee_memberships": ["committee_id", "bioguide_id", "side", "title", "chamber"],
    "committee_meetings": [
        "source_file", "congress", "chamber", "event_id", "meeting_date", "meeting_type", "meeting_status",
        "title", "building", "room", "update_date",
    ],
    "committee_meeting_committees": ["chamber", "event_id", "system_code", "name"],
    "committee_meeting_witnesses": ["chamber", "event_id", "name", "organization", "position"],
    "committee_meeting_videos": ["chamber", "event_id", "url"],
    "supreme_court_calendar_cases": ["source_file", "calendar", "docket"],
    "supreme_court_dockets": [
        "source_file", "docket", "petitioner_title", "respondent_title", "lower_court", "question_presented_url",
        "set_for_argument", "argued", "argued_with",
    ],
    "supreme_court_argument_lists": ["source_file", "list", "term", "docket", "case_name", "date_argued", "url"],
    "billstatus_bills": ["source_file", "congress", "bill_type", "bill_number", "introduced_date", "policy_area"],
    "billstatus_actions": [
        "source_file", "congress", "bill_type", "bill_number", "action_date", "action_code", "action_type",
        "action_text",
    ],
    "billstatus_cosponsors": [
        "source_file", "congress", "bill_type", "bill_number", "bioguide_id", "cosponsored_date",
    ],
    "directory_bios": [
        "source_file", "edition", "date_issued", "state", "chamber", "printed_name", "opening",
        "education", "professional_history", "military_service", "election_history",
    ],
}
SCHEMAS = {name: pa.schema([(c, pa.string()) for c in cols]) for name, cols in STRING_COLUMNS.items()}
SCHEMAS["legislator_terms"] = SCHEMAS["legislator_terms"].append(pa.field("district", pa.int64()))
SCHEMAS["directory_bios"] = SCHEMAS["directory_bios"].append(pa.field("district", pa.int64()))
SCHEMAS["committee_memberships"] = SCHEMAS["committee_memberships"].append(pa.field("rank", pa.int64()))
SCHEMAS["committee_meeting_witnesses"] = SCHEMAS["committee_meeting_witnesses"].append(
    pa.field("ordinal", pa.int64()))
SCHEMAS["committee_meeting_videos"] = SCHEMAS["committee_meeting_videos"].append(pa.field("ordinal", pa.int64()))
SCHEMAS["billstatus_bills"] = SCHEMAS["billstatus_bills"].append(pa.field("has_policy_areas", pa.bool_()))
SCHEMAS["legislators"] = pa.schema([
    ("bioguide_id", pa.string()), ("lis_id", pa.string()), ("first_name", pa.string()),
    ("last_name", pa.string()), ("official_full_name", pa.string()), ("fec_candidate_id", pa.string()),
    ("is_current", pa.bool_()),
])
SCHEMAS["fec_totals"] = pa.schema(
    [("source_file", pa.string()), ("candidate_id", pa.string()), ("election_year", pa.int64()),
     ("last_report_type", pa.string())]
    + [(c, pa.float64()) for c in fec.AMOUNTS]
    + [(c, pa.string()) for c in fec.DATES]
    + [("filed_date", pa.string()), ("filing_url", pa.string()), ("filing_amended", pa.bool_())]
)
SCHEMAS["lda_filings"] = pa.schema([
    ("source_file", pa.string()), ("filing_uuid", pa.string()), ("filing_type", pa.string()),
    ("filing_year", pa.int64()), ("filing_period", pa.string()), ("dt_posted", pa.string()),
    ("registrant_id", pa.int64()), ("registrant_name", pa.string()),
    ("client_id", pa.int64()), ("client_name", pa.string()),
])
SCHEMAS["lda_filing_measures"] = pa.schema([
    ("filing_uuid", pa.string()), ("congress", pa.int64()), ("bill_type", pa.string()), ("bill_number", pa.string()),
])
SCHEMAS["fec_contributions_by_state"] = pa.schema([
    ("source_file", pa.string()), ("candidate_id", pa.string()), ("election_year", pa.int64()),
    ("state", pa.string()), ("total", pa.float64()), ("contribution_count", pa.int64()),
])


def write(name: str, rows: list[dict]) -> None:
    STAGED_DIR.mkdir(parents=True, exist_ok=True)
    table = pa.Table.from_pylist(rows, schema=SCHEMAS[name])
    pq.write_table(table, STAGED_DIR / f"{name}.parquet")
    log.info("staged %s: %d rows", name, table.num_rows)


def with_bill(votes: list[dict], measure: str | Callable[[dict], str | None], amended: bool = False) -> list[dict]:
    """Add the Congress.gov bill type and number parsed from the recorded measure number
    (null for nominations and other non-bill questions). The recorded value is kept too.
    `measure` names the field that holds it, or is a function that finds it in a row.
    With amended, "Senate amendment to H.R. 2347" gets H.R. 2347's: the House floor
    schedule lists the amendments between the houses it will take up that way."""
    measure_of = measure if callable(measure) else itemgetter(measure)
    for vote in votes:
        number = measure_of(vote)
        bill = parse_measure(number)
        if amended and not bill:
            bill = parse_amended_measure(number)
        vote["bill_type"], vote["bill_number"] = bill or (None, None)
    return votes


def run() -> None:
    h_votes, h_positions = house.parse_dir(RAW_DIR / "house")
    write("house_votes", with_bill(h_votes, "legis_num"))
    write("house_positions", h_positions)

    s_votes, s_positions = senate.parse_dir(RAW_DIR / "senate")
    write("senate_votes", with_bill(s_votes, senate.measure_voted_on))
    write("senate_positions", s_positions)

    bills, summaries = congress_gov.parse_dir(RAW_DIR / "congress_gov")
    write("bills", bills)
    write("bill_summaries", summaries)
    write("bill_actions", congress_gov.parse_actions_dir(RAW_DIR / "congress_gov"))
    write("bill_text_versions", congress_gov.parse_text_versions_dir(RAW_DIR / "congress_gov"))
    write("senate_amendments", congress_gov.parse_amendments_dir(RAW_DIR / "congress_gov"))
    sponsored, sponsored_lists = congress_gov.parse_sponsored_dir(RAW_DIR / "congress_gov")
    write("sponsored_bills", sponsored)
    write("sponsored_lists", sponsored_lists)
    cosponsored, cosponsored_lists = congress_gov.parse_cosponsored_dir(RAW_DIR / "congress_gov")
    write("cosponsored_bills", cosponsored)
    write("cosponsored_lists", cosponsored_lists)

    house_floor, senate_floor, session_days, house_days, house_actions, house_motions = floor.parse_dir(
        RAW_DIR / "floor")
    write("house_floor_items", with_bill(house_floor, "legis_num", amended=True))
    write("senate_floor_actions", with_bill(senate_floor, "docnum"))
    write("senate_session_days", session_days)
    write("house_floor_days", house_days)
    write("house_floor_actions", with_bill(house_actions, "measure_number"))
    write("house_floor_motions", house_motions)

    people, terms, affiliations = legislators.parse_dir(RAW_DIR / "legislators")
    write("legislators", people)
    write("legislator_terms", terms)
    write("legislator_party_affiliations", affiliations)
    write("legislator_leadership_roles", legislators.parse_leadership_dir(RAW_DIR / "legislators"))
    write("legislator_social_media", legislators.parse_social_dir(RAW_DIR / "legislators"))
    committee_rows, membership_rows = committees.parse_dir(RAW_DIR / "legislators")
    write("committees", committee_rows)
    write("committee_memberships", membership_rows)
    meetings, meeting_committees, witnesses, videos = committee_meetings.parse_dir(RAW_DIR / "committee_meetings")
    write("committee_meetings", meetings)
    write("committee_meeting_committees", meeting_committees)
    write("committee_meeting_witnesses", witnesses)
    write("committee_meeting_videos", videos)

    calendar_cases, dockets, argument_lists = supreme_court.parse_dir(RAW_DIR / "supreme_court")
    write("supreme_court_calendar_cases", calendar_cases)
    write("supreme_court_dockets", dockets)
    write("supreme_court_argument_lists", argument_lists)

    write("directory_bios", directory.parse_dir(RAW_DIR / "directory"))

    billstatus_bills, billstatus_actions, billstatus_cosponsors = billstatus.parse_dir(RAW_DIR / "billstatus")
    write("billstatus_bills", billstatus_bills)
    write("billstatus_actions", billstatus_actions)
    write("billstatus_cosponsors", billstatus_cosponsors)

    fec_totals, fec_by_state = fec.parse_dir(RAW_DIR / "fec")
    write("fec_totals", fec_totals)
    write("fec_contributions_by_state", fec_by_state)

    lda_filings, lda_measures = lda.parse_dir(RAW_DIR / "lda")
    write("lda_filings", lda_filings)
    write("lda_filing_measures", lda_measures)
