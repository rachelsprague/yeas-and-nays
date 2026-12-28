import datetime as dt
import importlib.util
import json
from pathlib import Path

import pytest

SCRIPT = Path(__file__).resolve().parent.parent / "scripts" / "check_data_artifact.py"
spec = importlib.util.spec_from_file_location("check_data_artifact", SCRIPT)
cda = importlib.util.module_from_spec(spec)
spec.loader.exec_module(cda)


def state(house, senate):
    return {"house": {"last_vote_id": house}, "senate": {"last_vote_id": senate}}


# One entry of senate_floor_actions.json, as export writes it.
SENATE_ACTION = {
    "action_id": "119-hr-185:2026-12-02:passed", "action_date": "2026-12-02", "congress": 119, "bill_type": "hr",
    "bill_number": "185", "measure_label": "H.R. 185", "title": "A title", "kind": "passed",
    "method": "unanimous_consent", "action_text": "Passed Senate without amendment by Unanimous Consent.",
    "congress_gov_url": "https://www.congress.gov/bill/119th-congress/house-bill/185",
    "floor_log_url": "https://www.senate.gov/legislative/LIS/floor_activity/12_02_2026_Senate_Floor.xml",
    "vote_id": "h119-2-0324",
}


# One sitting in session_days.json, as export writes it.
SITTING = {"date": "2026-12-14", "congress": 119, "convened_at": "2026-12-14T12:00:00-05:00",
           "adjourned_at": "2026-12-14T21:14:57-05:00", "pro_forma": None}


# A motion and its result in house_floor_motions.json, as export writes them.
MOTION_LINE = {"action_id": "22795", "congress": 119, "day": "2026-12-14", "time": "2026-12-14T21:59:11",
               "measure": "H.R. 1327", "line": "motion", "motion": "suspend", "mover": "Carter (GA)", "vote_id": None}
RESULT_LINE = {**MOTION_LINE, "action_id": "22796", "time": "2026-12-14T22:30:00", "line": "result", "mover": None,
               "vote_id": "h119-2-0324"}


# The Senate sitting on the day the fixture's voice-vote confirmations are logged.
CONFIRMATION_DAY_SITTING = {**SITTING, "date": "2026-11-10", "convened_at": "2026-11-10T12:00:00-05:00",
                            "adjourned_at": "2026-11-10T18:00:00-05:00"}


def confirmation_day(day: str, **fields) -> dict:
    """One day of senate_voice_confirmations.json, as export writes it."""
    y, m, d = day.split("-")
    return {"date": day, "congress": 119, "nominations": 3, "nominees": 185, "military_nominations": 2,
            "military_nominees": 184,
            "floor_log_url": f"https://www.senate.gov/legislative/LIS/floor_activity/{m}_{d}_{y}_Senate_Floor.xml",
            **fields}


# One entry of laws_and_vetoes.json, as export writes it.
OUTCOME = {
    "outcome_id": "119-hr-185:became_law", "outcome": "became_law", "outcome_date": "2026-12-05", "congress": 119,
    "bill_type": "hr", "bill_number": "185", "measure_label": "H.R. 185", "title": "A title", "law_type": "public",
    "law_number": "119-45", "over_veto": False,
    "congress_gov_url": "https://www.congress.gov/bill/119th-congress/house-bill/185", "vote_id": "h119-2-0324",
}
# One measure awaiting the President in laws_and_vetoes.json, as export writes it.
AWAITING = {
    "bill_id": "119-hr-185", "congress": 119, "bill_type": "hr", "bill_number": "185", "measure_label": "H.R. 185",
    "presented_date": "2026-12-04", "deadline_date": "2026-12-16", "title": "A title",
    "congress_gov_url": "https://www.congress.gov/bill/119th-congress/house-bill/185", "vote_id": "h119-2-0324",
}


# One step in bill_funnel.json, and the file, as export writes them.
FUNNEL_STAGE = {
    "funnel_id": "119-bills:introduced", "congress": 119, "measure_group": "bills", "stage": "introduced",
    "stage_order": 1, "measures": 10, "measures_at_same_point": 10, "term_start_date": "2025-01-03",
    "same_point_date": "2026-12-14",
}
FUNNEL = {"newest_congress": 119, "as_of_date": "2026-12-14", "days_into_term": 710, "stages": [FUNNEL_STAGE]}

# One month in trends.json, and the file, as export writes them.
TREND_MONTH = {
    "congress": 119, "chamber": "house", "month": "2026-03-01", "roll_calls": 30, "both_majorities_votes": 28,
    "majorities_opposed_votes": 20, "majorities_agreed_votes": 8, "member_positions": 12900,
    "not_voting_positions": 500, "margin_votes": 29, "margin_1_votes": 3, "margin_2_5_votes": 10,
    "margin_6_10_votes": 5, "margin_11_25_votes": 4, "margin_over_25_votes": 7,
}
TRENDS = {"months": [TREND_MONTH]}


def laws_doc(outcomes=(), awaiting=()):
    """laws_and_vetoes.json's document, as export writes it."""
    return {"outcomes": list(outcomes), "awaiting": list(awaiting)}


def write_vote(root, vote_id, congress, bill_type, bill_number):
    """A vote file with the measure fields export writes under "vote" (bill_number is a string there),
    and the same row in votes.json."""
    vote = {"vote_id": vote_id, "congress": congress, "bill_type": bill_type, "bill_number": bill_number}
    (root / "out" / "votes" / f"{vote_id}.json").write_text(json.dumps({"vote": vote}))
    path = root / "out" / "votes.json"
    rows = json.loads(path.read_text()).get("votes", [])
    path.write_text(json.dumps({"votes": [r for r in rows if r["vote_id"] != vote_id] + [vote]}))


@pytest.fixture
def committed(tmp_path):
    path = tmp_path / "committed_state.json"
    path.write_text(json.dumps(state("h119-2-0323", "s119-2-0262")))
    return path


@pytest.fixture(autouse=True)
def no_committed_corrections(tmp_path, monkeypatch):
    """Keep the repo's own data/out/corrections.json, which hourly runs change, out of the tests."""
    monkeypatch.setattr(cda, "COMMITTED_CORRECTIONS", tmp_path / "no_committed_corrections.json")
    monkeypatch.setattr(cda, "COMMITTED_SENATE_ACTIONS", tmp_path / "no_committed_senate_actions.json")
    monkeypatch.setattr(cda, "COMMITTED_SESSION_DAYS", tmp_path / "no_committed_session_days.json")
    monkeypatch.setattr(cda, "COMMITTED_CONFIRMATIONS", tmp_path / "no_committed_confirmations.json")
    monkeypatch.setattr(cda, "COMMITTED_MOTIONS", tmp_path / "no_committed_motions.json")
    (tmp_path / "committed_votes").mkdir()
    monkeypatch.setattr(cda, "COMMITTED_VOTES", tmp_path / "committed_votes")


CHECK_OFFICIAL = cda.check_official


@pytest.fixture(autouse=True)
def no_official_fetch(monkeypatch):
    """No network in tests: the official-file check is off unless a test turns it on
    (official_files), and then it reads fakes."""
    monkeypatch.setattr(cda, "check_official", lambda entries, movers=None, authors=None, motion_log=None: [])

    def refuse(url, deadline):
        raise AssertionError(f"tried to fetch {url}")
    monkeypatch.setattr(cda, "fetch_official", refuse)


@pytest.fixture
def artifact(tmp_path):
    """An artifact shaped like the update job's: out/ and bot/state.json."""
    root = tmp_path / "data"
    (root / "out" / "votes").mkdir(parents=True)
    (root / "out" / "members").mkdir()
    (root / "bot").mkdir()
    for name in ("votes", "members", "meta", "floor_schedule", "committees", "closed_meetings", "hearings",
                 "open_meetings", "supreme_court_arguments"):
        (root / "out" / f"{name}.json").write_text("{}")
    (root / "out" / "session_days.json").write_text(json.dumps({"house": [SITTING], "senate": [CONFIRMATION_DAY_SITTING, SITTING]}))
    (root / "out" / "bill_funnel.json").write_text(json.dumps(FUNNEL))
    (root / "out" / "trends.json").write_text(json.dumps(TRENDS))
    (root / "out" / "senate_floor_actions.json").write_text(json.dumps({"actions": [SENATE_ACTION]}))
    (root / "out" / "house_floor_motions.json").write_text(json.dumps({"lines": [MOTION_LINE, RESULT_LINE]}))
    (root / "out" / "senate_voice_confirmations.json").write_text(json.dumps({"days": [confirmation_day("2026-11-10")]}))
    (root / "out" / "laws_and_vetoes.json").write_text(json.dumps(laws_doc([OUTCOME])))
    (root / "out" / "corrections.json").write_text(json.dumps({"corrections": []}))
    for vote_id in ("h119-2-0324", "s119-2-0262", "h120-1-0001", "s120-1-0001"):
        (root / "out" / "votes" / f"{vote_id}.json").write_text("{}")
    write_vote(root, "h119-2-0324", 119, "hr", "185")
    (root / "out" / "members" / "A000055.json").write_text("{}")
    (root / "bot" / "state.json").write_text(json.dumps(state("h119-2-0324", "s119-2-0262")))
    return root


def test_an_artifact_like_exports_passes(artifact, committed):
    assert cda.check(artifact, committed) == []


def test_state_with_no_change_or_from_null_passes(artifact, committed, tmp_path):
    (artifact / "bot" / "state.json").write_text(json.dumps(state("h119-2-0323", "s119-2-0262")))
    assert cda.check(artifact, committed) == []
    # From null, or with no committed state yet (a fresh repo), to exported votes.
    (artifact / "bot" / "state.json").write_text(json.dumps(state("h119-2-0324", "s119-2-0262")))
    assert cda.check(artifact, tmp_path / "missing.json") == []
    committed.write_text(json.dumps(state(None, None)))
    assert cda.check(artifact, committed) == []


@pytest.mark.parametrize("house, senate, expected", [
    ("h119-2-0322", "s119-2-0262", "house last_vote_id goes back from h119-2-0323 to h119-2-0322"),
    # Numeric order, not string order: session 1 of the 119th is before session 2.
    ("h119-1-0999", "s119-2-0262", "house last_vote_id goes back from h119-2-0323 to h119-1-0999"),
    ("h119-2-0323", None, "senate last_vote_id goes back from s119-2-0262 to None"),
])
def test_state_that_moves_backwards_fails(artifact, committed, house, senate, expected):
    (artifact / "bot" / "state.json").write_text(json.dumps(state(house, senate)))
    assert cda.check(artifact, committed) == [f"state.json: {expected}"]


def test_a_new_congress_counts_as_later(artifact, committed):
    (artifact / "bot" / "state.json").write_text(json.dumps(state("h120-1-0001", "s120-1-0001")))
    assert cda.check(artifact, committed) == []


@pytest.mark.parametrize("doc, expected", [
    ("not json", "can't be read"),
    ([], "keys must be exactly house, senate"),
    ({"house": {"last_vote_id": None}}, "keys must be exactly house, senate"),
    ({**state(None, None), "extra": {}}, "keys must be exactly house, senate"),
    ({"house": "h119-2-0324", "senate": {"last_vote_id": None}}, 'house must be {"last_vote_id": ...}'),
    ({"house": {"last_vote_id": None, "x": 1}, "senate": {"last_vote_id": None}}, 'house must be {"last_vote_id": ...}'),
    (state("s119-2-0300", None), "house last_vote_id 's119-2-0300' isn't a house vote ID"),
    (state("h119-2-0324", 262), "senate last_vote_id 262 isn't a senate vote ID"),
    (state("h119-2-0324; rm", None), "isn't a house vote ID"),
])
def test_malformed_state_fails(artifact, committed, doc, expected):
    path = artifact / "bot" / "state.json"
    path.write_text(doc if isinstance(doc, str) else json.dumps(doc))
    [problem] = cda.check(artifact, committed)
    assert problem.startswith("state.json: ") and expected in problem


@pytest.mark.parametrize("rel", [
    "out/.gitattributes",
    "out/votes/h119-2-0324.json.bak",
    "out/votes/evil.json",
    "out/members/a000056.json",
    "out/bills/119-HR-1.json",
    "out/bills/119-hr-1.json.bak",
    "out/bills/119-hr-01.json",
    "out/bills/0-hr-1.json",
    "out/lobbying/119-HR-1.json",
    "out/lobbying/119-hr-01.json",
    "out/index.html",
    "out/Extra.json",
    "bot/other.json",
    "README.md",
])
def test_unexpected_files_fail(artifact, committed, rel):
    path = artifact / rel
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("{}")
    assert cda.check(artifact, committed) == [f"{rel!r}: unexpected file"]


def bill_doc(bill_id="119-hr-1", text=None, summary=None):
    """A bills/{bill_id}.json document, as export writes it, with one text version and one summary."""
    return {
        "bill_id": bill_id,
        "text_versions": [{"version": "Engrossed in House", "date": "2026-05-22",
                           "text_url": "https://www.congress.gov/119/bills/hr1/BILLS-119hr1eh.htm",
                           "pdf_url": "https://www.govinfo.gov/content/pkg/BILLS-119hr1eh/pdf/BILLS-119hr1eh.pdf",
                           **(text or {})}],
        "summaries": [{"version": "Passed House", "version_code": "81", "date": "2026-05-22",
                       "same_as_previous": False, "html": "<p><strong>One Act</strong></p><ul><li>A &amp; B</li></ul>",
                       **(summary or {})}],
    }


def write_bill(artifact, doc, name=None):
    path = artifact / "out" / "bills" / f"{name or doc['bill_id']}.json"
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(doc))


@pytest.mark.parametrize("bill_id", ["119-hr-1", "118-hconres-14"])
def test_bill_version_files_are_allowed(artifact, committed, bill_id):
    write_bill(artifact, bill_doc(bill_id))
    assert cda.check(artifact, committed) == []


def test_bill_files_may_have_no_links_dates_or_summary_text(artifact, committed):
    doc = bill_doc(text={"version": None, "date": None, "text_url": None, "pdf_url": None},
                   summary={"version": None, "version_code": None, "date": None, "html": None})
    doc["summaries"].append({**doc["summaries"][0], "same_as_previous": True})
    write_bill(artifact, doc)
    assert cda.check(artifact, committed) == []


@pytest.mark.parametrize("url", [
    "http://www.congress.gov/119/bills/hr1/BILLS-119hr1eh.htm",
    "https://congress.gov/119/bills/hr1/BILLS-119hr1eh.htm",
    "https://www.congress.gov.example.com/x",
    "https://www.example.com/https://www.congress.gov/",
    'https://www.congress.gov/x"onmouseover="y',
    "https://www.congress.gov/x\ny",
    "https://www.congress.gov/x y",
    "https://www.congress.gov/x\u202ey",
    "https://www.congress.gov/x\u2028y",
    "https://www.congress.gov/x\x85y",
    "javascript:alert(1)",
    "",
])
@pytest.mark.parametrize("field", ["text_url", "pdf_url"])
def test_bill_links_must_be_official(artifact, committed, field, url):
    write_bill(artifact, bill_doc(text={field: url}))
    assert cda.check(artifact, committed) == [
        f"out/bills/119-hr-1.json: text version 0: {field} isn't an https link on www.congress.gov or www.govinfo.gov"]


@pytest.mark.parametrize("html", [
    "<p onclick=x>Text</p>",
    "<script>alert(1)</script>",
    '<a href="https://example.com">x</a>',
    "<img src=x onerror=y>",
    "<p>1 < 2</p>",
    "<P>Text</P>",
    "<p >Text</p>",
    "",
])
def test_bill_summary_html_must_use_only_bare_allowed_tags(artifact, committed, html):
    write_bill(artifact, bill_doc(summary={"html": html}))
    assert cda.check(artifact, committed) == [
        "out/bills/119-hr-1.json: summary 0: html must use only the bare tags "
        "p, ul, ol, li, strong, em, b, i, br, sub, sup"]


@pytest.mark.parametrize("value", ["Engrossed\nin House", "Engrossed\u202ein House", "x" * 2001])
@pytest.mark.parametrize("where, field", [("text", "version"), ("summary", "version"), ("summary", "version_code")])
def test_bill_labels_must_be_one_short_line(artifact, committed, where, field, value):
    write_bill(artifact, bill_doc(**{where: {field: value}}))
    noun = "text version" if where == "text" else "summary"
    assert cda.check(artifact, committed) == [
        f"out/bills/119-hr-1.json: {noun} 0: {field} must be one line of printable text, at most 2000 characters"]


def test_summary_tags_match_the_export_cleaner():
    from yan.export import summary_html

    assert set(cda.SUMMARY_TAGS) == summary_html.ALLOWED


def test_bill_summary_html_passes_what_the_cleaner_writes(artifact, committed):
    from yan.export import summary_html

    html = summary_html.clean('<p class="x">A <a href="y">link</a> &lt;b&gt; 1 < 2 <br/> <sup>3</sup></p>'
                              '<script>z</script><ol><li><em>i</em></li></ol>')
    write_bill(artifact, bill_doc(summary={"html": html}))
    assert cda.check(artifact, committed) == []


BILL_SHAPE = "keys must be exactly bill_id, summaries, text_versions, with lists of versions and summaries"


@pytest.mark.parametrize("doc, expected", [
    ([], BILL_SHAPE),
    ({**bill_doc(), "extra": 1}, BILL_SHAPE),
    ({**bill_doc(), "summaries": {}}, BILL_SHAPE),
    (bill_doc("119-hr-2"), "bill_id isn't the file's"),
    (bill_doc(text={"extra": 1}), "text version 0: keys must be exactly date, pdf_url, text_url, version"),
    (bill_doc(text={"version": 1}), "text version 0: version has the wrong type"),
    (bill_doc(text={"date": "May 22"}), "text version 0: date isn't a date"),
    (bill_doc(summary={"same_as_previous": 1}), "summary 0: same_as_previous has the wrong type"),
    (bill_doc(summary={"html": ["<p>"]}), "summary 0: html has the wrong type"),
    (bill_doc(summary={"date": "2026-13-01"}), "summary 0: date isn't a date"),
    (bill_doc(summary={"same_as_previous": True}), "summary 0: html must be null when same_as_previous"),
])
def test_malformed_bill_files_fail(artifact, committed, doc, expected):
    write_bill(artifact, doc, name="119-hr-1")
    assert cda.check(artifact, committed) == [f"out/bills/119-hr-1.json: {expected}"]


FILING_URL = "https://lda.gov/filings/public/filing/dc649a37-b25b-4d27-8af2-f0de80b2094e/print/"


def lobbying_doc(bill_id="119-hr-1", filing=None, quarter=None, **top):
    """A lobbying/{bill_id}.json document, as export writes it, with one quarter and one report."""
    return {
        "bill_id": bill_id, "congress": 119, "organization_count": 1, "filing_count": 1,
        "first_quarter": {"year": 2026, "quarter": 3}, "last_quarter": {"year": 2026, "quarter": 3},
        "congress_measure_count": 4, "congress_median_organizations": 1.5,
        "quarters": [{"year": 2026, "quarter": 3, "organization_count": 1, "filing_count": 1,
                      "filings": [{"client_name": "EXAMPLE CLIENT", "registrant_name": "EXAMPLE FIRM LLC",
                                   "filing_type": "Q3", "posted_date": "2026-10-15", "filing_url": FILING_URL,
                                   **(filing or {})}],
                      **(quarter or {})}],
        **top,
    }


def write_lobbying(artifact, doc, name=None):
    path = artifact / "out" / "lobbying" / f"{name or doc['bill_id']}.json"
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(doc))


@pytest.mark.parametrize("doc", [
    lobbying_doc(),
    lobbying_doc("118-hconres-14", congress_median_organizations=2),
    lobbying_doc(filing={"client_name": None, "registrant_name": None, "filing_type": None, "posted_date": None,
                         "filing_url": None}),
    lobbying_doc(filing={"filing_type": "3AY"}),
])
def test_lobbying_files_are_allowed(artifact, committed, doc):
    write_lobbying(artifact, doc)
    assert cda.check(artifact, committed) == []


LOBBYING_SHAPE = ("keys must be exactly bill_id, congress, congress_measure_count, congress_median_organizations, "
                  "filing_count, first_quarter, last_quarter, organization_count, quarters, with a list of quarters")


@pytest.mark.parametrize("doc, expected", [
    ([], LOBBYING_SHAPE),
    ({**lobbying_doc(), "extra": 1}, LOBBYING_SHAPE),
    (lobbying_doc(quarters={}), LOBBYING_SHAPE),
    (lobbying_doc("119-hr-2"), "bill_id isn't the file's"),
    (lobbying_doc(congress="119"), "congress isn't a whole number"),
    (lobbying_doc(organization_count=-1), "organization_count isn't a count"),
    (lobbying_doc(filing_count=True), "filing_count isn't a count"),
    (lobbying_doc(first_quarter={"year": 2026, "quarter": 5}), "first_quarter isn't a year and quarter"),
    (lobbying_doc(congress_median_organizations="2"), "congress_median_organizations isn't a number"),
    (lobbying_doc(quarter={"extra": 1}),
     "quarter 0: keys must be exactly filing_count, filings, organization_count, quarter, year"),
    (lobbying_doc(quarter={"quarter": 0}), "quarter 0: year or quarter isn't valid"),
    (lobbying_doc(quarter={"filing_count": 1.5}), "quarter 0: filing_count isn't a count"),
    (lobbying_doc(filing={"extra": 1}),
     "quarter 0: filing 0: keys must be exactly client_name, filing_type, filing_url, posted_date, registrant_name"),
    (lobbying_doc(filing={"client_name": 7}), "quarter 0: filing 0: client_name has the wrong type"),
    (lobbying_doc(filing={"client_name": "A\nB"}),
     f"quarter 0: filing 0: client_name must be one line of printable text, at most {cda.MAX_TITLE} characters"),
    (lobbying_doc(filing={"filing_type": "RR"}), "quarter 0: filing 0: filing_type isn't a quarterly report type"),
    (lobbying_doc(filing={"posted_date": "Oct 15"}), "quarter 0: filing 0: posted_date isn't a date"),
    (lobbying_doc(filing={"filing_url": "https://lda.gov.example.com/filings/public/filing/x/print/"}),
     "quarter 0: filing 0: filing_url isn't a filing's link on lda.gov"),
    (lobbying_doc(filing={"filing_url": "http://lda.gov/filings/public/filing/"
                                        "dc649a37-b25b-4d27-8af2-f0de80b2094e/print/"}),
     "quarter 0: filing 0: filing_url isn't a filing's link on lda.gov"),
    (lobbying_doc(filing={"filing_url": FILING_URL + "x"}),
     "quarter 0: filing 0: filing_url isn't a filing's link on lda.gov"),
])
def test_malformed_lobbying_files_fail(artifact, committed, doc, expected):
    write_lobbying(artifact, doc, name="119-hr-1")
    assert cda.check(artifact, committed) == [f"out/lobbying/119-hr-1.json: {expected}"]


@pytest.mark.parametrize("rel", ["out/extra", ".github", "bot/nested", "out/bills/119-hr-1"])
def test_unexpected_directories_fail(artifact, committed, rel):
    (artifact / rel).mkdir(parents=True)
    assert cda.check(artifact, committed) == [f"{rel!r}: unexpected directory"]


def test_symlinks_fail_even_with_an_allowed_name(artifact, committed, tmp_path):
    secret = tmp_path / "secret.json"
    secret.write_text("{}")
    (artifact / "out" / "meta.json").unlink()
    (artifact / "out" / "meta.json").symlink_to(secret)
    (artifact / "out" / "votes" / "h119-2-0325.json").symlink_to(tmp_path)
    assert cda.check(artifact, committed) == [
        "'out/meta.json': not a regular file",
        "'out/votes/h119-2-0325.json': not a regular file",
    ]


@pytest.mark.parametrize("mode", [0o755, 0o744, 0o654, 0o645])
def test_executable_files_fail(artifact, committed, mode):
    (artifact / "out" / "meta.json").chmod(mode)
    (artifact / "bot" / "state.json").chmod(mode)
    assert cda.check(artifact, committed) == [
        "'bot/state.json': executable",
        "'out/meta.json': executable",
    ]


def test_a_name_with_a_line_break_is_printed_escaped(artifact, committed):
    (artifact / "out" / "x\n::error::y.json").write_text("{}")
    [problem] = cda.check(artifact, committed)
    assert "\n" not in problem and problem.startswith("'out/x\\n::error::y.json'")


def test_invalid_json_fails(artifact, committed):
    (artifact / "out" / "votes" / "h119-2-0324.json").write_text("{")
    (artifact / "out" / "meta.json").write_bytes(b'"\xff"')
    problems = cda.check(artifact, committed)
    assert [p.split(":")[0] for p in problems] == ["'out/meta.json'", "'out/votes/h119-2-0324.json'"]
    assert all("not valid JSON" in p for p in problems)


@pytest.mark.parametrize("rel", cda.REQUIRED)
def test_missing_required_files_fail(artifact, committed, rel):
    # An artifact without them would empty data/out when the commit job replaces it.
    (artifact / rel).unlink()
    assert cda.check(artifact, committed) == [f"{rel}: missing"]


def test_nan_infinity_and_deep_nesting_fail(artifact, committed):
    (artifact / "out" / "meta.json").write_text('{"x": NaN}')
    (artifact / "out" / "members.json").write_text("[-Infinity]")
    (artifact / "out" / "votes.json").write_text("[" * 100_000 + "]" * 100_000)
    assert cda.check(artifact, committed) == [
        "'out/members.json': not valid JSON (-Infinity isn't JSON)",
        "'out/meta.json': not valid JSON (NaN isn't JSON)",
        "'out/votes.json': not valid JSON (nested too deeply)",
    ]


def test_non_ascii_digits_fail(artifact, committed):
    # ١١٩ is "119" in Arabic-Indic digits, which \d would match.
    rel = "out/votes/h١١٩-2-0324.json"
    (artifact / rel).write_text("{}")
    assert cda.check(artifact, committed) == [f"{rel!r}: unexpected file"]
    (artifact / rel).unlink()
    (artifact / "bot" / "state.json").write_text(json.dumps(state("h١١٩-2-0324", "s119-2-0262")))
    [problem] = cda.check(artifact, committed)
    assert problem.endswith("isn't a house vote ID")


def test_state_must_move_to_an_exported_vote(artifact, committed):
    # A jump to a vote far ahead would stop the bot from posting until fixed by hand.
    (artifact / "bot" / "state.json").write_text(json.dumps(state("h999-9-99999", "s119-2-0262")))
    assert cda.check(artifact, committed) == [
        "state.json: house last_vote_id h999-9-99999 has no out/votes/h999-9-99999.json"
    ]
    # Unchanged state needs no file: older votes can leave the export.
    (artifact / "out" / "votes" / "s119-2-0262.json").unlink()
    (artifact / "bot" / "state.json").write_text(json.dumps(state("h119-2-0324", "s119-2-0262")))
    assert cda.check(artifact, committed) == []
    # From null (a fresh repo) too.
    committed.write_text(json.dumps(state(None, None)))
    assert cda.check(artifact, committed) == [
        "state.json: senate last_vote_id s119-2-0262 has no out/votes/s119-2-0262.json"
    ]


def with_laws(doc, handled):
    return {**doc, "laws": {"handled": handled}}


def test_laws_handled_may_start_with_the_outcomes_on_file_and_then_grow(artifact, committed):
    path = artifact / "bot" / "state.json"
    # The first run with laws: committed state has none yet.
    path.write_text(json.dumps(with_laws(state("h119-2-0324", "s119-2-0262"), ["119-hr-185:became_law"])))
    assert cda.check(artifact, committed) == []
    # Later: a committed one no longer on file stays handled; a new one on file is added.
    committed.write_text(json.dumps(with_laws(state("h119-2-0323", "s119-2-0262"), ["119-s-1:vetoed"])))
    path.write_text(json.dumps(with_laws(state("h119-2-0324", "s119-2-0262"),
                                         ["119-hr-185:became_law", "119-s-1:vetoed"])))
    assert cda.check(artifact, committed) == []


@pytest.mark.parametrize("committed_laws, new_laws, expected", [
    # Dropping one would post it again.
    (["119-hr-185:became_law", "119-s-1:vetoed"], ["119-hr-185:became_law"],
     "state.json: laws drops 1 handled (e.g. 119-s-1:vetoed)"),
    (["119-s-1:vetoed"], None, "state.json: laws dropped"),
    # Marking one handled before it's on file would keep it from being posted.
    ([], ["119-hr-185:became_law", "119-hr-9:became_law"],
     "state.json: laws adds 1 not in out/laws_and_vetoes.json (e.g. 119-hr-9:became_law)"),
])
def test_laws_handled_that_drop_or_jump_ahead_fail(artifact, committed, committed_laws, new_laws, expected):
    votes = state("h119-2-0323", "s119-2-0262")
    committed.write_text(json.dumps(with_laws(votes, committed_laws)))
    (artifact / "bot" / "state.json").write_text(json.dumps(with_laws(votes, new_laws) if new_laws is not None
                                                            else votes))
    assert cda.check(artifact, committed) == [expected]


@pytest.mark.parametrize("handled", [
    [],  # would post every outcome on file from the last 30 days
    ["119-hr-185:became_law", "119-hr-9:became_law"],
])
def test_laws_first_set_must_be_exactly_the_outcomes_on_file(artifact, committed, handled):
    (artifact / "bot" / "state.json").write_text(json.dumps(with_laws(state("h119-2-0324", "s119-2-0262"), handled)))
    assert cda.check(artifact, committed) == [
        "state.json: laws first set must be every one in out/laws_and_vetoes.json"]


@pytest.mark.parametrize("laws", [
    [], {"handled": "119-hr-185:became_law"}, {"handled": ["119-hr-185:passed_house"]},
    {"handled": ["119-s-1:vetoed", "119-hr-185:became_law"]},  # not sorted
    {"handled": ["119-hr-185:became_law", "119-hr-185:became_law"]},
    {"handled": [], "extra": 1},
])
def test_malformed_laws_state_fails(artifact, committed, laws):
    (artifact / "bot" / "state.json").write_text(json.dumps({**state("h119-2-0324", "s119-2-0262"), "laws": laws}))
    [problem] = cda.check(artifact, committed)
    assert 'laws must be {"handled": [...]}, sorted outcome IDs' in problem


def with_handled(doc, kind, handled):
    return {**doc, kind: {"handled": handled}}


NOTE_ID = "2026-12-21:house:https://www.majorityleader.gov/schedule"


def test_corrections_handled_start_with_those_on_file_and_never_drop_or_jump_ahead(artifact, committed):
    export_corrections(artifact, [correction(vote_id="s119-2-0262")])
    path = artifact / "bot" / "state.json"
    votes = state("h119-2-0324", "s119-2-0262")
    path.write_text(json.dumps(with_handled(votes, "corrections", ["s119-2-0262:2026-11-28"])))
    assert cda.check(artifact, committed) == []

    path.write_text(json.dumps(with_handled(votes, "corrections", [])))
    assert cda.check(artifact, committed) == [
        "state.json: corrections first set must be every one in out/corrections.json"]

    committed.write_text(json.dumps(with_handled(state("h119-2-0323", "s119-2-0262"), "corrections",
                                                 ["h119-2-0300:2026-11-01"])))
    path.write_text(json.dumps(with_handled(votes, "corrections", ["h119-2-0300:2026-11-01",
                                                                   "s119-2-0262:2026-11-28"])))
    assert cda.check(artifact, committed) == []
    path.write_text(json.dumps(with_handled(votes, "corrections", ["s119-2-0262:2026-11-28"])))
    assert cda.check(artifact, committed) == [
        "state.json: corrections drops 1 handled (e.g. h119-2-0300:2026-11-01)"]
    path.write_text(json.dumps(with_handled(votes, "corrections", ["h119-2-0300:2026-11-01",
                                                                   "h119-2-0324:2026-12-01"])))
    assert cda.check(artifact, committed) == [
        "state.json: corrections adds 1 not in out/corrections.json (e.g. h119-2-0324:2026-12-01)"]


def test_a_votes_later_corrections_the_same_day_are_numbered(artifact, committed):
    first = correction(vote_id="s119-2-0262")
    second = correction(vote_id="s119-2-0262", fields={"yea_count": [51, 50], "nay_count": [48, 49]}, positions={})
    export_corrections(artifact, [first, second])
    path = artifact / "bot" / "state.json"
    votes = state("h119-2-0324", "s119-2-0262")
    path.write_text(json.dumps(with_handled(votes, "corrections", ["s119-2-0262:2026-11-28",
                                                                   "s119-2-0262:2026-11-28:2"])))
    assert cda.check(artifact, committed) == []
    path.write_text(json.dumps(with_handled(votes, "corrections", ["s119-2-0262:2026-11-28"])))
    assert cda.check(artifact, committed) == [
        "state.json: corrections first set must be every one in out/corrections.json"]


def test_correction_ids_match_the_bots():
    from yan.bot.corrections import correction_ids
    log = [correction(vote_id="s119-2-0262"), correction(vote_id="h119-2-0300"),
           correction(vote_id="s119-2-0262"), correction(vote_id="s119-2-0262", seen_on="2026-11-29"),
           correction(vote_id="s119-2-0262")]
    assert cda.correction_ids(log) == correction_ids(log) == [
        "s119-2-0262:2026-11-28", "h119-2-0300:2026-11-28", "s119-2-0262:2026-11-28:2",
        "s119-2-0262:2026-11-29", "s119-2-0262:2026-11-28:3"]
    assert all(cda.CORRECTION_ID.fullmatch(cid) for cid in correction_ids(log))


def test_notes_handled_are_checked_for_shape_and_drops_only(artifact, committed):
    # The notes come from the repo's notes.yml, which the check doesn't read.
    path = artifact / "bot" / "state.json"
    votes = state("h119-2-0324", "s119-2-0262")
    path.write_text(json.dumps(with_handled(votes, "notes", [NOTE_ID])))
    assert cda.check(artifact, committed) == []
    # The site accepts any characters after the host, so a note's URL may have them too.
    path.write_text(json.dumps(with_handled(votes, "notes", ["2026-12-21:both:https://example.gov/café a"])))
    assert cda.check(artifact, committed) == []
    committed.write_text(json.dumps(with_handled(state("h119-2-0323", "s119-2-0262"), "notes", [NOTE_ID])))
    path.write_text(json.dumps(with_handled(votes, "notes", [])))
    assert cda.check(artifact, committed) == [f"state.json: notes drops 1 handled (e.g. {NOTE_ID})"]
    path.write_text(json.dumps(votes))
    assert cda.check(artifact, committed) == ["state.json: notes dropped"]


@pytest.mark.parametrize("kind, handled, called", [
    ("corrections", ["s119-2-0262"], "correction IDs"),
    ("corrections", ["s119-2-0262:2026-11-28:1"], "correction IDs"),  # the first has no number
    ("corrections", ["s119-2-0262:2026-11-28:02"], "correction IDs"),
    ("corrections", ["s119-2-0262:2026-11-28", "h119-2-0300:2026-11-01"], "correction IDs"),  # not sorted
    ("notes", ["2026-12-21:house:http://example.test/"], "note IDs"),
    ("notes", ["2026-12-21:congress:https://example.test/"], "note IDs"),
    ("notes", ["2026-12-21:both:https://example.test/a\nb"], "note IDs"),
    ("notes", ["2026-12-21:both:https:// example.test/"], "note IDs"),
])
def test_malformed_corrections_or_notes_state_fails(artifact, committed, kind, handled, called):
    (artifact / "bot" / "state.json").write_text(json.dumps(
        with_handled(state("h119-2-0324", "s119-2-0262"), kind, handled)))
    [problem] = cda.check(artifact, committed)
    assert f'{kind} must be {{"handled": [...]}}, sorted {called}' in problem


def correction(vote_id="s119-1-0201", seen_on="2026-11-28", **changes):
    """An entry shaped like yan.export.corrections writes."""
    return {"vote_id": vote_id, "seen_on": seen_on,
            "fields": {"yea_count": [52, 51], "nay_count": [47, 48]},
            "positions": {"S000001": ["Yea", "Nay"]}, **changes}


def write_corrections(path, entries):
    path.write_text(json.dumps({"corrections": entries}))


def export_corrections(artifact, entries):
    """corrections.json, and each exported vote's own entries in its file, as export writes them;
    and the values the entries record: each vote's committed file (cda.COMMITTED_VOTES) with
    the first old value of each field and position, and its exported file with the last new one."""
    write_corrections(artifact / "out" / "corrections.json", entries)
    rows_path = artifact / "out" / "votes.json"
    rows = json.loads(rows_path.read_text()).get("votes", [])
    for path in (artifact / "out" / "votes").glob("*.json"):
        own = [e for e in entries if e["vote_id"] == path.stem]
        doc = {"vote": {}, **json.loads(path.read_text())}
        doc.pop("corrections", None)
        committed_path = cda.COMMITTED_VOTES / path.name
        before = {"vote": {}, "positions": {},
                  **(json.loads(committed_path.read_text()) if committed_path.exists() else {})}
        positions = dict(doc.get("positions") or {})
        for e in own:
            for key, (old, new) in e["fields"].items():
                before["vote"].setdefault(key, old)
                doc["vote"][key] = new
            for member, (old, new) in e["positions"].items():
                if old is not None:
                    before["positions"].setdefault(member, old)
                positions[member] = new
        if own:
            committed_path.write_text(json.dumps(before))
            doc["positions"] = {m: p for m, p in positions.items() if p is not None}
            # votes.json's row is the vote file's "vote" (check_measure_votes).
            rows = [doc["vote"] if r["vote_id"] == path.stem else r for r in rows]
        own = [{k: v for k, v in e.items() if k != "vote_id"} for e in own]
        path.write_text(json.dumps({**doc, **({"corrections": own} if own else {})}))
    rows_path.write_text(json.dumps({"votes": rows}))


@pytest.fixture
def committed_corrections(tmp_path):
    path = tmp_path / "committed_corrections.json"
    write_corrections(path, [correction(), correction("h119-2-0300", positions={})])
    return path


def test_corrections_that_keep_the_committed_ones_pass(artifact, committed, committed_corrections):
    # The committed entries' votes have left the export: they need no vote file.
    old = json.loads(committed_corrections.read_text())["corrections"]
    export_corrections(artifact, old)
    assert cda.check(artifact, committed, committed_corrections) == []
    # New ones are appended; a Vice President's tie-break changes the result only.
    export_corrections(artifact, [*old, correction("s119-2-0262", "2026-11-29",
                                                   fields={"result": ["Rejected", "Agreed to"]}, positions={})])
    assert cda.check(artifact, committed, committed_corrections) == []
    # A member in only one version of the vote has null on that side; a vote can have two.
    export_corrections(artifact, [*old, correction("h119-2-0324", positions={"A000055": [None, "Nay"]}),
                                  correction("h119-2-0324", "2026-11-29", fields={"present_count": [None, 1]})])
    assert cda.check(artifact, committed, committed_corrections) == []


def test_a_run_from_data_one_run_old_fails_when_it_dates_a_correction_again(artifact, committed, tmp_path):
    # Main has the previous run's entry; this run started before that commit and,
    # after midnight Eastern, logs the same change with the next day's date.
    seen = correction("h119-2-0324", "2026-11-29")
    committed_corrections = tmp_path / "committed_corrections.json"
    write_corrections(committed_corrections, [seen])
    export_corrections(artifact, [{**seen, "seen_on": "2026-11-30"}])
    assert cda.check(artifact, committed, committed_corrections) == [
        "corrections.json: committed entry 0 (h119-2-0324) changed or removed"
    ]
    # On the same date the entries are equal, and it passes.
    export_corrections(artifact, [seen])
    assert cda.check(artifact, committed, committed_corrections) == []


def test_a_new_correction_must_be_on_an_exported_vote(artifact, committed, committed_corrections):
    old = json.loads(committed_corrections.read_text())["corrections"]
    export_corrections(artifact, [*old, correction("h119-2-0400")])
    assert cda.check(artifact, committed, committed_corrections) == [
        "corrections.json: entry 2: h119-2-0400 has no out/votes/h119-2-0400.json"
    ]


def edit_vote_file(path, vote=None, positions=None):
    doc = json.loads(path.read_text())
    doc["vote"].update(vote or {})
    doc["positions"] = {**doc.get("positions", {}), **(positions or {})}
    path.write_text(json.dumps(doc))


def test_a_new_corrections_new_values_must_be_the_exported_votes(artifact, committed):
    export_corrections(artifact, [correction("s119-2-0262")])
    assert cda.check(artifact, committed) == []
    # A forged tally or position: the exported vote doesn't say what the correction says.
    edit_vote_file(artifact / "out" / "votes" / "s119-2-0262.json", {"yea_count": 50}, {"S000001": "Yea"})
    assert cda.check(artifact, committed) == [
        "corrections.json: s119-2-0262 yea_count new value 51 isn't out/votes/s119-2-0262.json's 50",
        "corrections.json: s119-2-0262 S000001 new value 'Nay' isn't out/votes/s119-2-0262.json's 'Yea'",
    ]


def test_a_new_corrections_old_values_must_be_the_committed_votes(artifact, committed):
    export_corrections(artifact, [correction("s119-2-0262")])
    edit_vote_file(cda.COMMITTED_VOTES / "s119-2-0262.json", {"nay_count": 46})
    assert cda.check(artifact, committed) == [
        "corrections.json: entry 0: s119-2-0262 nay_count old value 47 isn't the committed vote's 46"]
    # A member the committed vote doesn't list has no old position.
    export_corrections(artifact, [correction("s119-2-0262", fields={}, positions={"S000002": ["Nay", "Yea"]})])
    (cda.COMMITTED_VOTES / "s119-2-0262.json").write_text(json.dumps({"vote": {}, "positions": {}}))
    assert cda.check(artifact, committed) == [
        "corrections.json: entry 0: s119-2-0262 S000002 old value 'Nay' isn't the committed vote's None"]


def test_a_votes_new_corrections_apply_in_order(artifact, committed):
    first = correction("s119-2-0262", positions={})
    second = correction("s119-2-0262", fields={"yea_count": [51, 50]}, positions={})
    export_corrections(artifact, [first, second])
    assert cda.check(artifact, committed) == []
    # The second must start from the first's new values, not the committed file's.
    export_corrections(artifact, [first, {**second, "fields": {"yea_count": [52, 50]}}])
    assert cda.check(artifact, committed) == [
        "corrections.json: entry 1: s119-2-0262 yea_count old value 52 isn't the committed vote's 51"]


def test_a_new_correction_needs_a_committed_vote_file(artifact, committed):
    export_corrections(artifact, [correction("s119-2-0262")])
    (cda.COMMITTED_VOTES / "s119-2-0262.json").unlink()
    assert cda.check(artifact, committed) == [
        "corrections.json: entry 0: s119-2-0262 has no committed data/out/votes/s119-2-0262.json to correct"]


def test_a_member_in_only_one_version_with_a_changed_count_passes(artifact, committed):
    # As export logs it: the tally moved, and a member added on the new side has no old position.
    export_corrections(artifact, [correction("s119-2-0262", fields={"nay_count": [47, 48]},
                                             positions={"S000002": [None, "Nay"]})])
    assert json.loads((cda.COMMITTED_VOTES / "s119-2-0262.json").read_text())["positions"] == {}
    assert cda.check(artifact, committed) == []


@pytest.mark.parametrize("text", ["[]", '{"vote": []}', '{"vote": {}, "positions": ["x"]}', "{"])
def test_a_vote_file_that_isnt_a_vote_fails_without_a_crash(artifact, committed, text):
    export_corrections(artifact, [correction("s119-2-0262")])
    committed_path = cda.COMMITTED_VOTES / "s119-2-0262.json"
    good = committed_path.read_text()
    committed_path.write_text(text)
    assert cda.check(artifact, committed) == [
        "corrections.json: entry 0: committed data/out/votes/s119-2-0262.json isn't a vote file that can be read"]
    committed_path.write_text(good)
    exported = artifact / "out" / "votes" / "s119-2-0262.json"
    exported.write_text(text)
    problems = cda.check(artifact, committed)
    assert ("corrections.json: out/votes/s119-2-0262.json isn't a vote file the corrections can be checked against"
            in problems)


def test_values_must_be_the_same_type_and_change(artifact, committed):
    export_corrections(artifact, [correction("s119-2-0262", positions={})])
    edit_vote_file(artifact / "out" / "votes" / "s119-2-0262.json", {"yea_count": 51.0})
    assert cda.check(artifact, committed) == [
        "corrections.json: s119-2-0262 yea_count new value 51 isn't out/votes/s119-2-0262.json's 51.0"]
    export_corrections(artifact, [correction("s119-2-0262", fields={"yea_count": [51, 51]}, positions={})])
    assert cda.check(artifact, committed) == [
        "corrections.json: entry 0: s119-2-0262 yea_count old and new values are the same"]


def house_xml(congress="119", session="2nd", roll="324", result="Passed", yeas="216", nays="214",
              present="0", not_voting="3", legislators="", author=None, action_date="14-Dec-2026"):
    """A House Clerk roll call file, cut to the elements the check reads and their neighbors;
    `legislators` is its recorded-vote elements (legislator()), `author` its amendment author."""
    amendment = f"<amendment-num>6</amendment-num><amendment-author>{author}</amendment-author>" if author else ""
    return f"""<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE rollcall-vote PUBLIC "-//US House of Representatives//DTD Roll Call Vote//EN"
  "http://clerk.house.gov/evs/vote.dtd">
<rollcall-vote><vote-metadata>
<majority>R</majority><congress>{congress}</congress><session>{session}</session>
<chamber>U.S. House of Representatives</chamber><rollcall-num>{roll}</rollcall-num>{amendment}
<action-date>{action_date}</action-date>
<vote-question>On Passage</vote-question><vote-result>{result}</vote-result>
<vote-totals>
<totals-by-party><party>Republican</party><yea-total>200</yea-total><nay-total>10</nay-total></totals-by-party>
<totals-by-vote><total-stub>Totals</total-stub><yea-total>{yeas}</yea-total><nay-total>{nays}</nay-total>
<present-total>{present}</present-total><not-voting-total>{not_voting}</not-voting-total></totals-by-vote>
</vote-totals></vote-metadata><vote-data>{legislators}</vote-data></rollcall-vote>""".encode()


# How the Clerk's floor proceedings word a motion, and the result that decides it, by kind.
CLERK_WORDS = {"suspend": ("moved to suspend the rules and pass the bill.", "to suspend the rules and pass the bill"),
               "recommit": ("moved to recommit to the Committee on Rules.", "to recommit"),
               "adjourn": ("moved that the House do now adjourn.", "to adjourn")}


def clerk_action(entry) -> str:
    """A floor action the Clerk's floor proceedings would record for a motions log line."""
    made, decided = CLERK_WORDS[entry["motion"]]
    if entry["line"] == "motion":
        text = f"Mr. {entry['mover']} {made}"
    else:
        roll = f" (Roll no. {int(entry['vote_id'].split('-')[2])})" if entry["vote_id"] else ""
        text = f"On motion {decided} Agreed to by the Yeas and Nays: 216 - 214{roll}."
    item = f"<action_item>{entry['measure']}</action_item>" if entry["measure"] else ""
    time = entry["time"].replace("-", "")
    return (f'<floor_action act-id="H00000" unique-id="{entry["action_id"]}"><action_time for-search="{time}">'
            f"x</action_time>{item}<action_description>\n{text}\n</action_description></floor_action>")


def floor_xml(lines, day="20261214", congress="119") -> bytes:
    """The Clerk's floor proceedings for `day` that give these motions log lines; the Clerk lists
    the newest action first."""
    convened = (f'<floor_action act-id="H20100" unique-id="1"><action_time for-search="{day}T09:00:00">x'
                "</action_time><action_description>The House convened, starting a new legislative day."
                "</action_description></floor_action>")
    actions = [convened] + [clerk_action(e) for e in sorted(lines, key=lambda e: e["time"])]
    return (f'<?xml version="1.0" encoding="UTF-8"?><legislative_activity><legislative_day date="{day}"/>'
            f'<legislative_congress congress="{congress}" session="2"/><floor_actions>'
            + "".join(reversed(actions)) + "</floor_actions></legislative_activity>").encode()


FLOOR_1214 = "https://clerk.house.gov/floor/20261214.xml"


def senate_xml(congress="119", session="2", number="00262", result="Bill Passed", yeas="51", nays="48",
               present="<present/>", absent="<absent>1</absent>"):
    """A senate.gov roll call file, cut to the elements the check reads and their neighbors."""
    return f"""<?xml version="1.0" encoding="UTF-8"?>
<roll_call_vote><congress>{congress}</congress><session>{session}</session><congress_year>2026</congress_year>
<vote_number>{number}</vote_number><vote_result_text>Bill Passed (51-48)</vote_result_text>
<vote_result>{result}</vote_result>
<count><yeas>{yeas}</yeas><nays>{nays}</nays>{present}{absent}<tie_breaker><by_whom/></tie_breaker></count>
<members/></roll_call_vote>""".encode()


def test_official_urls_are_built_from_the_vote_id():
    assert cda.official_url("h119-1-0005") == "https://clerk.house.gov/evs/2025/roll005.xml"
    assert cda.official_url("h119-2-0324") == "https://clerk.house.gov/evs/2026/roll324.xml"
    assert cda.official_url("h120-1-1203") == "https://clerk.house.gov/evs/2027/roll1203.xml"
    assert cda.official_url("s119-2-0262") == (
        "https://www.senate.gov/legislative/LIS/roll_call_votes/vote1192/vote_119_2_00262.xml")


@pytest.mark.parametrize("vote_id", [
    "s" + "1" * 5000 + "-1-1", "h119-1-" + "1" * 5000, "h119-" + "1" * 5000 + "-1",
    "h1190-1-0001", "h119-12-0001", "h119-1-123456",
])
def test_a_vote_id_with_too_many_digits_is_not_a_vote_id(vote_id):
    assert not cda.VOTE_ID.fullmatch(vote_id)
    assert not cda.CORRECTION_ID.fullmatch(vote_id + ":2026-11-28")
    assert not any(p.fullmatch(f"out/votes/{vote_id}.json") for p in cda.ALLOWED)


def test_official_files_are_read_as_staging_reads_them():
    assert cda.parse_official("h119-2-0324", house_xml(result="  Passed\n ")) == {
        "result": "Passed", "yea_count": 216, "nay_count": 214, "present_count": 0, "not_voting_count": 3}
    # Empty Senate counts are zero (stg_senate__votes).
    assert cda.parse_official("s119-2-0262", senate_xml()) == {
        "result": "Bill Passed", "yea_count": 51, "nay_count": 48, "present_count": 0, "not_voting_count": 1}
    assert cda.parse_official("s119-2-0262", senate_xml(absent=""))["not_voting_count"] == 0
    # Only present and absent: an empty yeas or nays stays null, as staging keeps it.
    empty = cda.parse_official("s119-2-0262", senate_xml(yeas="", nays=""))
    assert (empty["yea_count"], empty["nay_count"]) == (None, None)
    # A Speaker election has no totals by vote.
    speaker = house_xml().replace(b"totals-by-vote", b"totals-by-candidate")
    assert cda.parse_official("h119-2-0324", speaker) == {
        "result": "Passed", "yea_count": None, "nay_count": None, "present_count": None, "not_voting_count": None}


@pytest.mark.parametrize("vote_id, content, expected", [
    ("h119-2-0325", house_xml(), "is for congress, session and roll ('119', '2nd', '324'), not h119-2-0325's"),
    ("h119-1-0324", house_xml(), "is for congress, session and roll ('119', '2nd', '324'), not h119-1-0324's"),
    ("s120-2-0262", senate_xml(), "is for congress, session and roll ('119', '2', '00262'), not s120-2-0262's"),
    ("h119-2-0324", house_xml(yeas="21x"), "yea_count '21x' isn't a count"),
    ("h119-2-0324", b"<html>Not found</html>", "is for congress, session and roll (None, None, None), not "
                                                "h119-2-0324's"),
    ("h119-2-0324", b"<rollcall-vote>", "isn't XML"),
    ("h119-2-0324", b'<!DOCTYPE x [<!ENTITY a "aaaa">]><x>&a;</x>', "declares entities"),
    # Another encoding can't hide a declaration from the search.
    ("h119-2-0324", '<?xml version="1.0" encoding="UTF-16"?><!DOCTYPE x [<!ENTITY a "aaaa">]><x>&a;</x>'
     .encode("utf-16"), "isn't UTF-8"),
    ("h119-2-0324", '<?xml version="1.0" encoding="UTF-16"?><!DOCTYPE x [<!ENTITY a "aaaa">]><x>&a;</x>'
     .encode("utf-16-le"), "has NUL characters"),  # valid UTF-8 too, so the NULs give it away
    ("h119-2-0324", '<!DOCTYPE x [<!ENTITY a "aaaa">]><x>&a;</x>'.encode("utf-32-le"), "has NUL characters"),
    ("h119-2-0324", "<x>é</x>".encode("latin-1"), "isn't UTF-8"),
])
def test_a_file_that_isnt_the_votes_roll_call_is_refused(vote_id, content, expected):
    with pytest.raises(ValueError) as e:
        cda.parse_official(vote_id, content)
    assert str(e.value).startswith(expected)


@pytest.fixture
def official_files(artifact, monkeypatch):
    """Turns the official-file check on, serving `files` (URL -> bytes, or an exception to raise).
    Main has already committed the artifact's vote files and motions log, so only votes and
    motion lines a test adds are new."""
    for path in (artifact / "out" / "votes").glob("*.json"):
        (cda.COMMITTED_VOTES / path.name).write_text(path.read_text())
    cda.COMMITTED_MOTIONS.write_text((artifact / "out" / "house_floor_motions.json").read_text())
    files, fetched = {}, []
    monkeypatch.setattr(cda, "check_official", CHECK_OFFICIAL)

    def fetch(url, deadline):
        fetched.append(url)
        if isinstance(files.get(url), Exception):
            raise files[url]
        return files[url]
    monkeypatch.setattr(cda, "fetch_official", fetch)
    return files, fetched


SENATE_262 = "https://www.senate.gov/legislative/LIS/roll_call_votes/vote1192/vote_119_2_00262.xml"


def test_a_new_corrections_result_and_counts_must_be_the_official_records(artifact, committed, official_files):
    files, fetched = official_files
    files[SENATE_262] = senate_xml(yeas="51", nays="48")
    export_corrections(artifact, [correction("s119-2-0262")])
    assert cda.check(artifact, committed) == []
    assert fetched == [SENATE_262]
    # The artifact's vote file and log agree with each other, but not with the official record.
    files[SENATE_262] = senate_xml(yeas="52", nays="47")
    assert cda.check(artifact, committed) == [
        "corrections.json: s119-2-0262 nay_count new value 48 isn't the official record's 47",
        "corrections.json: s119-2-0262 yea_count new value 51 isn't the official record's 52",
    ]
    # A vote's corrections are checked once, against the last one's new values.
    fetched.clear()
    files[SENATE_262] = senate_xml(yeas="50", nays="49")
    export_corrections(artifact, [correction("s119-2-0262", positions={}),
                                  correction("s119-2-0262", fields={"yea_count": [51, 50], "nay_count": [48, 49]},
                                             positions={})])
    assert cda.check(artifact, committed) == []
    assert fetched == [SENATE_262]


def test_a_correction_that_cant_be_checked_fails(artifact, committed, official_files):
    files, _ = official_files
    files[SENATE_262] = OSError("HTTP Error 503: Service Unavailable")
    export_corrections(artifact, [correction("s119-2-0262")])
    assert cda.check(artifact, committed) == [
        f"corrections.json: s119-2-0262: official file {SENATE_262} can't be read "
        "('HTTP Error 503: Service Unavailable')"]
    files[SENATE_262] = senate_xml(number="00263")
    [problem] = cda.check(artifact, committed)
    assert problem == (f"corrections.json: s119-2-0262: official file {SENATE_262} can't be read "
                       "(\"is for congress, session and roll ('119', '2', '00263'), not s119-2-0262's\")")


def test_positions_only_and_committed_corrections_fetch_nothing(artifact, committed, official_files, tmp_path):
    _, fetched = official_files
    export_corrections(artifact, [correction("s119-2-0262", fields={})])
    assert cda.check(artifact, committed) == []
    committed_corrections = tmp_path / "committed_corrections.json"
    write_corrections(committed_corrections, [correction("s119-2-0262")])
    export_corrections(artifact, [correction("s119-2-0262")])
    # Main committed the corrected vote file with the correction.
    vote_file = "out/votes/s119-2-0262.json"
    (cda.COMMITTED_VOTES / "s119-2-0262.json").write_text((artifact / vote_file).read_text())
    assert cda.check(artifact, committed, committed_corrections) == []
    assert fetched == []


def unlogged_change(artifact, vote_id, row_too=True, **fields):
    """A vote whose exported file (and votes.json row, with row_too) has `fields` changed
    from its committed file, with no correction logged."""
    path = artifact / "out" / "votes" / f"{vote_id}.json"
    doc = {"vote": {"vote_id": vote_id}, **json.loads(path.read_text())}
    (cda.COMMITTED_VOTES / path.name).write_text(json.dumps(doc))
    doc["vote"].update(fields)
    path.write_text(json.dumps(doc))
    if row_too:
        rows_path = artifact / "out" / "votes.json"
        rows = json.loads(rows_path.read_text()).get("votes", [])
        rows_path.write_text(json.dumps({"votes": [r for r in rows if r["vote_id"] != vote_id] + [doc["vote"]]}))


def test_a_tally_changed_without_a_correction_must_be_the_official_records(artifact, committed, official_files):
    files, fetched = official_files
    files[SENATE_262] = senate_xml(yeas="51", nays="48")
    unlogged_change(artifact, "s119-2-0262", yea_count=51, nay_count=48)
    assert cda.check(artifact, committed) == []
    assert fetched == [SENATE_262]
    # The artifact changes the tally on the site but logs no correction for the bot to reply with.
    files[SENATE_262] = senate_xml(yeas="52", nays="47")
    assert cda.check(artifact, committed) == [
        "out/votes/s119-2-0262.json: s119-2-0262 nay_count new value 48 isn't the official record's 47",
        "out/votes/s119-2-0262.json: s119-2-0262 yea_count new value 51 isn't the official record's 52",
        "votes.json: s119-2-0262 nay_count new value 48 isn't the official record's 47",
        "votes.json: s119-2-0262 yea_count new value 51 isn't the official record's 52",
    ]
    files[SENATE_262] = OSError("HTTP Error 503: Service Unavailable")
    assert cda.check(artifact, committed) == [
        f"out/votes/s119-2-0262.json: s119-2-0262: official file {SENATE_262} can't be read "
        "('HTTP Error 503: Service Unavailable')"]


def test_a_tally_changed_in_votes_json_alone_is_checked(artifact, committed, official_files):
    files, _ = official_files
    files[SENATE_262] = senate_xml(result="Bill Passed")
    unlogged_change(artifact, "s119-2-0262", result="Bill Passed")
    rows_path = artifact / "out" / "votes.json"
    rows = json.loads(rows_path.read_text())["votes"]
    # The vote file has the official result; its row in votes.json, which the lists read, doesn't.
    next(r for r in rows if r["vote_id"] == "s119-2-0262")["result"] = "Bill Defeated"
    rows_path.write_text(json.dumps({"votes": rows}))
    assert cda.check(artifact, committed) == [
        "votes.json: s119-2-0262 result new value 'Bill Defeated' isn't the official record's 'Bill Passed'"]


def test_unchanged_votes_fetch_nothing(artifact, committed, official_files):
    _, fetched = official_files
    unlogged_change(artifact, "h119-2-0324")
    assert cda.check(artifact, committed) == []
    assert fetched == []


def new_vote(artifact, vote_id, **fields):
    """A vote exported for the first time (no committed file), with `fields` in its file and
    votes.json row."""
    vote = {"vote_id": vote_id, **fields}
    (artifact / "out" / "votes" / f"{vote_id}.json").write_text(json.dumps({"vote": vote}))
    rows_path = artifact / "out" / "votes.json"
    rows = json.loads(rows_path.read_text()).get("votes", [])
    rows_path.write_text(json.dumps({"votes": [r for r in rows if r["vote_id"] != vote_id] + [vote]}))


SENATE_263 = "https://www.senate.gov/legislative/LIS/roll_call_votes/vote1192/vote_119_2_00263.xml"
TALLY_263 = {"result": "Bill Passed", "yea_count": 51, "nay_count": 48, "present_count": 0, "not_voting_count": 1}


def test_a_new_votes_result_and_counts_must_be_the_official_records(artifact, committed, official_files):
    files, fetched = official_files
    files[SENATE_263] = senate_xml(number="00263")
    new_vote(artifact, "s119-2-0263", **TALLY_263)
    assert cda.check(artifact, committed) == []
    assert fetched == [SENATE_263]
    # A forged tally on a vote the bot is about to post, in its file and votes.json alike.
    files[SENATE_263] = senate_xml(number="00263", yeas="52", nays="47")
    assert cda.check(artifact, committed) == [
        "out/votes/s119-2-0263.json: s119-2-0263 nay_count new value 48 isn't the official record's 47",
        "out/votes/s119-2-0263.json: s119-2-0263 yea_count new value 51 isn't the official record's 52",
        "votes.json: s119-2-0263 nay_count new value 48 isn't the official record's 47",
        "votes.json: s119-2-0263 yea_count new value 51 isn't the official record's 52",
    ]
    # Every field is checked, not only the ones that differ from some earlier value.
    files[SENATE_263] = senate_xml(number="00263", result="Bill Defeated")
    assert cda.check(artifact, committed) == [
        "out/votes/s119-2-0263.json: s119-2-0263 result new value 'Bill Passed' isn't the official record's "
        "'Bill Defeated'",
        "votes.json: s119-2-0263 result new value 'Bill Passed' isn't the official record's 'Bill Defeated'",
    ]
    files[SENATE_263] = OSError("HTTP Error 503: Service Unavailable")
    assert cda.check(artifact, committed) == [
        f"out/votes/s119-2-0263.json: s119-2-0263: official file {SENATE_263} can't be read "
        "('HTTP Error 503: Service Unavailable')"]


def test_a_new_vote_in_votes_json_alone_is_checked(artifact, committed, official_files):
    files, fetched = official_files
    files[SENATE_263] = senate_xml(number="00263", yeas="52", nays="47")
    new_vote(artifact, "s119-2-0263", **TALLY_263)
    (artifact / "out" / "votes" / "s119-2-0263.json").unlink()
    assert "votes.json: s119-2-0263 yea_count new value 51 isn't the official record's 52" in cda.check(
        artifact, committed)
    assert fetched == [SENATE_263]


HOUSE_TALLY = {"result": "Passed", "yea_count": 216, "nay_count": 214, "present_count": 0, "not_voting_count": 3}


def test_every_new_vote_after_the_last_posted_is_checked(artifact, committed, official_files, monkeypatch):
    # committed's last votes are h119-2-0323 and s119-2-0262.
    files, fetched = official_files
    monkeypatch.setattr(cda, "MAX_NEW_CHECKS", 1)
    for roll in (325, 326, 327):
        files[f"https://clerk.house.gov/evs/2026/roll{roll}.xml"] = house_xml(roll=str(roll))
        new_vote(artifact, f"h119-2-{roll:04d}", **HOUSE_TALLY)
    files[SENATE_263] = senate_xml(number="00263")
    new_vote(artifact, "s119-2-0263", **TALLY_263)
    assert cda.check(artifact, committed) == []
    assert sorted(fetched) == sorted([*(f"https://clerk.house.gov/evs/2026/roll{r}.xml" for r in (325, 326, 327)),
                                      SENATE_263])
    # With no last vote committed (none posted yet), every new vote counts as after it.
    fetched.clear()
    committed.write_text(json.dumps(state(None, None)))
    new_vote(artifact, "h119-2-0300", **HOUSE_TALLY)
    files["https://clerk.house.gov/evs/2026/roll300.xml"] = house_xml(roll="300")
    assert cda.check(artifact, committed) == []
    assert len(fetched) == 5


def test_only_a_sample_of_older_new_votes_is_checked(artifact, committed, official_files, monkeypatch):
    files, fetched = official_files
    monkeypatch.setattr(cda, "MAX_NEW_CHECKS", 1)
    # Real older votes an artifact could add to dilute a sample, none after the last posted.
    older = {"https://clerk.house.gov/evs/2026/roll300.xml": "h119-2-0300",
             "https://clerk.house.gov/evs/2026/roll301.xml": "h119-2-0301"}
    for url, vote_id in older.items():
        files[url] = house_xml(roll=str(int(vote_id[-4:])))
        new_vote(artifact, vote_id, **HOUSE_TALLY)
    assert cda.check(artifact, committed) == []
    assert len(fetched) == 1 and fetched[0] in older
    # Changed votes are sampled on their own, so new votes can't crowd them out.
    fetched.clear()
    files[SENATE_262] = senate_xml(yeas="51", nays="48")
    unlogged_change(artifact, "s119-2-0262", yea_count=51, nay_count=48)
    assert cda.check(artifact, committed) == []
    assert SENATE_262 in fetched and len(fetched) == 2


def test_a_new_vote_with_malformed_positions_is_still_checked(artifact, committed, official_files):
    files, fetched = official_files
    files[SENATE_263] = senate_xml(number="00263", yeas="52", nays="47")
    vote = {"vote_id": "s119-2-0263", **TALLY_263}
    (artifact / "out" / "votes" / "s119-2-0263.json").write_text(json.dumps({"vote": vote, "positions": 5}))
    assert cda.check(artifact, committed) == [
        "out/votes/s119-2-0263.json: s119-2-0263 nay_count new value 48 isn't the official record's 47",
        "out/votes/s119-2-0263.json: s119-2-0263 yea_count new value 51 isn't the official record's 52",
    ]


def test_a_new_speaker_election_with_no_totals_passes(artifact, committed, official_files):
    files, _ = official_files
    files["https://clerk.house.gov/evs/2026/roll325.xml"] = house_xml(roll="325").replace(
        b"totals-by-vote", b"totals-by-candidate")
    new_vote(artifact, "h119-2-0325", result="Passed", yea_count=None, nay_count=None, present_count=None,
             not_voting_count=None)
    assert cda.check(artifact, committed) == []


def test_a_corrections_values_arent_checked_twice(artifact, committed, official_files):
    files, fetched = official_files
    files[SENATE_262] = senate_xml(yeas="51", nays="48")
    export_corrections(artifact, [correction("s119-2-0262")])
    assert cda.check(artifact, committed) == []
    assert fetched == [SENATE_262]
    # A field the correction doesn't log is checked as an unlogged change.
    unlogged = json.loads((artifact / "out/votes/s119-2-0262.json").read_text())
    unlogged["vote"]["present_count"] = 3
    (artifact / "out/votes/s119-2-0262.json").write_text(json.dumps(unlogged))
    assert cda.check(artifact, committed) == [
        "out/votes/s119-2-0262.json: s119-2-0262 present_count new value 3 isn't the official record's 0"]


def test_only_a_sample_of_unlogged_changes_is_checked(artifact, committed, official_files, monkeypatch):
    files, fetched = official_files
    monkeypatch.setattr(cda, "MAX_UNLOGGED_CHECKS", 1)
    files[SENATE_262] = senate_xml(yeas="51", nays="48")
    files[HOUSE_324] = house_xml(yeas="217", nays="213")
    unlogged_change(artifact, "s119-2-0262", yea_count=51, nay_count=48)
    unlogged_change(artifact, "h119-2-0324", yea_count=217, nay_count=213)
    assert cda.check(artifact, committed) == []
    assert len(fetched) == 1 and fetched[0] in (SENATE_262, HOUSE_324)
    # A new correction is always checked, on top of the sample of unlogged changes.
    fetched.clear()
    files[SENATE_120] = senate_xml(congress="120", session="1", number="00001", yeas="51", nays="48")
    export_corrections(artifact, [correction("s120-1-0001")])
    assert cda.check(artifact, committed) == []
    assert SENATE_120 in fetched and len(fetched) == 2


SENATE_120 = "https://www.senate.gov/legislative/LIS/roll_call_votes/vote1201/vote_120_1_00001.xml"


HOUSE_324 = "https://clerk.house.gov/evs/2026/roll324.xml"


def test_a_house_correction_is_checked_against_the_clerks_file(artifact, committed, official_files):
    files, fetched = official_files
    files[HOUSE_324] = house_xml(result="Passed", yeas="216", nays="214")
    entry = correction("h119-2-0324", fields={"result": ["Failed", "Passed"], "yea_count": [214, 216],
                                              "nay_count": [216, 214]}, positions={})
    export_corrections(artifact, [entry])
    assert cda.check(artifact, committed) == []
    assert fetched == [HOUSE_324]
    files[HOUSE_324] = house_xml(result="Failed", yeas="214", nays="216")
    assert cda.check(artifact, committed) == [
        "corrections.json: h119-2-0324 nay_count new value 214 isn't the official record's 216",
        "corrections.json: h119-2-0324 result new value 'Passed' isn't the official record's 'Failed'",
        "corrections.json: h119-2-0324 yea_count new value 216 isn't the official record's 214",
    ]


def test_a_count_the_official_file_leaves_out_matches_a_null_new_value(artifact, committed, official_files):
    # As on a Speaker election, whose file has totals by candidate, not by vote.
    files, _ = official_files
    files[HOUSE_324] = house_xml().replace(b"totals-by-vote", b"totals-by-candidate")
    export_corrections(artifact, [correction("h119-2-0324", fields={"yea_count": [216, None]}, positions={})])
    assert cda.check(artifact, committed) == []
    files[HOUSE_324] = house_xml()
    assert cda.check(artifact, committed) == [
        "corrections.json: h119-2-0324 yea_count new value None isn't the official record's 216"]


FETCH_OFFICIAL = cda.fetch_official


class FakeResponse:
    """An answer read in pieces, each piece taking `seconds_per_read` of the fake clock."""

    def __init__(self, content, clock=None, seconds_per_read=0):
        self.content, self.clock, self.seconds_per_read = content, clock, seconds_per_read

    def read(self, limit):
        if self.clock:
            self.clock.now += self.seconds_per_read
        piece, self.content = self.content[:limit], self.content[limit:]
        return piece

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        return False


class FakeClock:
    def __init__(self):
        self.now, self.sleeps = 1000.0, []

    def monotonic(self):
        return self.now

    def sleep(self, seconds):
        self.sleeps.append(seconds)
        self.now += seconds


@pytest.fixture
def opener(monkeypatch):
    """fetch_official's opener, answering from `answers` (a response, or an exception to raise),
    and its clock."""
    answers, clock = [], FakeClock()

    class Opener:
        def open(self, request, timeout):
            assert request.get_header("User-agent") == cda.USER_AGENT
            assert 0 < timeout <= cda.OFFICIAL_TIMEOUT_SECONDS
            answer = answers.pop(0)
            if isinstance(answer, Exception):
                raise answer
            return answer
    monkeypatch.setattr(cda.urllib.request, "build_opener", lambda *handlers: Opener())
    monkeypatch.setattr(cda, "time", clock)
    return answers, clock


def http_error(code):
    return cda.urllib.error.HTTPError(SENATE_262, code, "error", {}, None)


def test_fetching_retries_what_may_pass_then_gives_up(opener):
    answers, clock = opener
    answers[:] = [OSError("timed out"), http_error(403), cda.http.client.IncompleteRead(b"<x"),
                  FakeResponse(b"<x/>")]
    assert FETCH_OFFICIAL(SENATE_262, clock.now + 240) == b"<x/>"
    assert clock.sleeps == [5, 15, 45]
    clock.sleeps.clear()
    answers[:] = [http_error(503)] * 4
    with pytest.raises(cda.urllib.error.HTTPError):
        FETCH_OFFICIAL(SENATE_262, clock.now + 240)
    assert clock.sleeps == [5, 15, 45]


@pytest.mark.parametrize("answer", [http_error(404), http_error(302), "oversized"])
def test_fetching_doesnt_retry_what_wont_pass(opener, answer):
    answers, clock = opener
    if answer == "oversized":
        answer = FakeResponse(b"x" * (cda.OFFICIAL_MAX_BYTES + 1))
    answers[:] = [answer, FakeResponse(b"<x/>")]
    with pytest.raises((cda.urllib.error.HTTPError, ValueError)):
        FETCH_OFFICIAL(SENATE_262, clock.now + 240)
    assert clock.sleeps == []


def test_fetching_stops_at_the_deadline(opener):
    answers, clock = opener
    # No retry whose wait would end past the deadline.
    answers[:] = [OSError("down")] * 4
    with pytest.raises(OSError, match="down"):
        FETCH_OFFICIAL(SENATE_262, clock.now + 30)
    assert clock.sleeps == [5, 15]
    # A slow answer is cut off between pieces.
    answers[:] = [FakeResponse(b"x" * 1_000_000, clock, seconds_per_read=10)]
    with pytest.raises(TimeoutError, match="out of time"):
        FETCH_OFFICIAL(SENATE_262, clock.now + 25)
    # Out of time before it starts.
    with pytest.raises(TimeoutError, match="out of time"):
        FETCH_OFFICIAL(SENATE_262, clock.now)


def test_the_official_check_shares_one_deadline(monkeypatch):
    deadlines = []
    monkeypatch.setattr(cda, "official_record", lambda vote_id, deadline: deadlines.append(deadline) or "down")
    assert len(CHECK_OFFICIAL({"s119-2-0262": {"corrections.json": {"yea_count": 51}},
                               "h119-2-0324": {"votes.json": {"yea_count": 216}}},
                              {"h120-1-0001": {"bioguide_id": "C001103", "mover": "Carter (GA)"}})) == 3
    assert len(deadlines) == 3 and len(set(deadlines)) == 1


@pytest.mark.parametrize("new_url", ["https://example.com/roll324.xml", "http://clerk.house.gov/evs/2026/roll324.xml"])
def test_redirects_off_the_official_https_host_are_refused(new_url):
    import urllib.error
    import urllib.request
    request = urllib.request.Request("https://clerk.house.gov/evs/2026/roll324.xml")
    with pytest.raises(urllib.error.HTTPError, match="redirect off clerk.house.gov"):
        cda._SameHostRedirects().redirect_request(request, None, 302, "Found", {}, new_url)
    same_host = cda._SameHostRedirects().redirect_request(request, None, 302, "Found", {},
                                                           "https://clerk.house.gov/evs/2026/roll0324.xml")
    assert same_host.full_url == "https://clerk.house.gov/evs/2026/roll0324.xml"


def test_a_long_value_is_cut_short_in_the_problem(artifact, committed):
    export_corrections(artifact, [correction("s119-2-0262", fields={"result": ["Passed", "Failed"]}, positions={})])
    edit_vote_file(artifact / "out" / "votes" / "s119-2-0262.json", {"result": "x" * 10_000})
    [problem] = cda.check(artifact, committed)
    assert problem.endswith("out/votes/s119-2-0262.json's '" + "x" * 76 + "...")


def test_committed_corrections_values_arent_checked_again(artifact, committed, committed_corrections):
    # Their votes' files have moved on since; only new entries are checked against them.
    old = json.loads(committed_corrections.read_text())["corrections"]
    (artifact / "out" / "votes" / "s119-1-0201.json").write_text(json.dumps({"vote": {"yea_count": 60}}))
    export_corrections(artifact, old)
    (cda.COMMITTED_VOTES / "s119-1-0201.json").write_text(json.dumps({"vote": {"yea_count": 60}}))
    assert cda.check(artifact, committed, committed_corrections) == []


def test_a_new_correction_cant_be_seen_after_today(artifact, committed):
    today = dt.datetime.now(dt.timezone.utc).date()
    export_corrections(artifact, [correction("s119-2-0262", today.isoformat())])
    assert cda.check(artifact, committed) == []
    later = (today + dt.timedelta(days=1)).isoformat()
    export_corrections(artifact, [correction("h119-2-0324", later)])
    assert cda.check(artifact, committed) == [f"corrections.json: entry 0: seen_on {later} is later than today"]


@pytest.mark.parametrize("listed", [
    None,  # dropped from the vote file
    [],
    [{"seen_on": "2026-11-28", "fields": {}, "positions": {}}],
    # The log's entry with its vote_id, or malformed in a way the log check would catch.
    [correction("h119-2-0324")],
    [{**correction(), "fields": {"yea_count": "52"}, "vote_id": None}],
])
def test_a_vote_file_whose_corrections_differ_from_the_log_fails(artifact, committed, listed):
    entry = correction("h119-2-0324")
    export_corrections(artifact, [entry])
    path = artifact / "out" / "votes" / "h119-2-0324.json"
    doc = json.loads(path.read_text())
    doc.pop("corrections", None)
    path.write_text(json.dumps(doc if listed is None else {**doc, "corrections": listed}))
    assert cda.check(artifact, committed) == [
        "out/votes/h119-2-0324.json: corrections aren't its entries in corrections.json"
    ]


def test_a_vote_with_no_logged_correction_must_list_none(artifact, committed):
    path = artifact / "out" / "votes" / "s119-2-0262.json"
    path.write_text(json.dumps({"vote": {}, "corrections": [{"seen_on": "x", "fields": [], "positions": 1}]}))
    assert cda.check(artifact, committed) == [
        "out/votes/s119-2-0262.json: corrections aren't its entries in corrections.json"
    ]
    # An empty list is the same as none, and a file that isn't an object has none.
    path.write_text(json.dumps({"vote": {}, "corrections": []}))
    (artifact / "out" / "votes" / "h120-1-0001.json").write_text("[]")
    assert cda.check(artifact, committed) == []


@pytest.mark.parametrize("edit, expected", [
    (lambda old: old[1:], "committed entry 0 (s119-1-0201) changed or removed"),
    (lambda old: old[:1], "1 of the 2 committed entries dropped"),
    (lambda old: [], "2 of the 2 committed entries dropped"),
    (lambda old: [old[1], old[0]], "committed entry 0 (s119-1-0201) changed or removed"),
    (lambda old: [{**old[0], "seen_on": "2026-11-29"}, old[1]], "committed entry 0 (s119-1-0201) changed"),
    (lambda old: [old[0], correction(), old[1]], "committed entry 1 (h119-2-0300) changed"),
])
def test_corrections_that_rewrite_history_fail(artifact, committed, committed_corrections, edit, expected):
    old = json.loads(committed_corrections.read_text())["corrections"]
    write_corrections(artifact / "out" / "corrections.json", edit(old))
    [problem] = cda.check(artifact, committed, committed_corrections)
    assert problem.startswith("corrections.json: ") and expected in problem


def test_with_no_committed_corrections_any_valid_list_passes(artifact, committed, tmp_path):
    # A fresh repo, before the first export.
    export_corrections(artifact, [correction("s119-2-0262")])
    assert cda.check(artifact, committed, tmp_path / "missing.json") == []


@pytest.mark.parametrize("doc, expected", [
    ({}, 'must be {"corrections": [...]}'),
    ([], 'must be {"corrections": [...]}'),
    ({"corrections": {}}, 'must be {"corrections": [...]}'),
    ({"corrections": [], "extra": 1}, 'must be {"corrections": [...]}'),
    ({"corrections": ["s119-1-0201"]}, "entry 0: keys must be exactly fields, positions, seen_on, vote_id"),
    ({"corrections": [{**correction(), "extra": 1}]}, "entry 0: keys must be exactly"),
    ({"corrections": [correction(vote_id="x119-1-0201")]}, "entry 0: vote_id 'x119-1-0201' isn't a vote ID"),
    ({"corrections": [correction(vote_id=201)]}, "isn't a vote ID"),
    ({"corrections": [correction(seen_on="2026-02-30")]}, "seen_on '2026-02-30' isn't a YYYY-MM-DD date"),
    ({"corrections": [correction(seen_on="20261128")]}, "isn't a YYYY-MM-DD date"),
    ({"corrections": [correction(seen_on=None)]}, "isn't a YYYY-MM-DD date"),
    ({"corrections": [correction(fields=[])]}, "fields must map"),
    ({"corrections": [correction(fields={"title": ["A", "B"]})]}, "fields must map"),
    ({"corrections": [correction(fields={"yea_count": 51})]}, "fields must map"),
    ({"corrections": [correction(fields={"yea_count": [52]})]}, "fields must map"),
    ({"corrections": [correction(fields={"yea_count": [True, 51]})]}, "fields must map"),
    ({"corrections": [correction(fields={"yea_count": ["52", 51]})]}, "fields must map"),
    ({"corrections": [correction(fields={"yea_count": [52.0, 51]})]}, "fields must map"),
    ({"corrections": [correction(fields={"result": [1, "Passed"]})]}, "fields must map"),
    ({"corrections": [correction(positions=[])]}, "positions must map"),
    ({"corrections": [correction(positions={"s000001": ["Yea", "Nay"]})]}, "positions must map"),
    ({"corrections": [correction(positions={"S000001": "Nay"})]}, "positions must map"),
    ({"corrections": [correction(positions={"S000001": ["Yea", 1]})]}, "positions must map"),
])
def test_malformed_corrections_fail(artifact, committed, doc, expected):
    (artifact / "out" / "corrections.json").write_text(json.dumps(doc))
    [problem] = cda.check(artifact, committed)
    assert problem.startswith("corrections.json: ") and expected in problem


def test_a_huge_vote_id_is_a_short_problem_not_a_crash(artifact, committed):
    huge = "s" + "1" * 100_000 + "-1-1"
    (artifact / "bot" / "state.json").write_text(json.dumps(state(huge, None)))
    write_corrections(artifact / "out" / "corrections.json", [correction(vote_id=huge)])
    problems = cda.check(artifact, committed)
    assert any(p.startswith("state.json: ") for p in problems)
    assert any(p.startswith("corrections.json: ") for p in problems)
    assert all(len(p) < 200 for p in problems)


def test_the_largest_vote_id_still_matches_every_pattern():
    vote_id = "h999-9-99999"
    assert cda.VOTE_ID.fullmatch(vote_id)
    assert cda.CORRECTION_ID.fullmatch(vote_id + ":2026-11-28")
    assert any(p.fullmatch(f"out/votes/{vote_id}.json") for p in cda.ALLOWED)


def test_every_malformed_entry_is_listed(artifact, committed):
    write_corrections(artifact / "out" / "corrections.json",
                      [correction(), correction(seen_on="x", positions=[]), correction(vote_id="")])
    assert cda.check(artifact, committed) == [
        "corrections.json: entry 1: seen_on 'x' isn't a YYYY-MM-DD date",
        "corrections.json: entry 1: positions must map member IDs to [old, new] positions",
        "corrections.json: entry 2: vote_id '' isn't a vote ID",
    ]


def test_invalid_corrections_json_is_reported_once(artifact, committed):
    (artifact / "out" / "corrections.json").write_text('{"corrections": [NaN]}')
    assert cda.check(artifact, committed) == ["corrections.json: can't be read (ValueError)"]


def test_a_malformed_committed_file_fails(artifact, committed, committed_corrections):
    committed_corrections.write_text("{}")
    assert cda.check(artifact, committed, committed_corrections) == [
        'committed committed_corrections.json: must be {"corrections": [...]}'
    ]


def test_size_and_count_caps(artifact, committed, monkeypatch):
    monkeypatch.setattr(cda, "MAX_FILE_BYTES", 10)
    monkeypatch.setattr(cda, "MAX_TOTAL_BYTES", 100)
    monkeypatch.setattr(cda, "MAX_FILES", 5)
    # Invalid JSON, but over the size cap, so it isn't parsed.
    (artifact / "out" / "votes.json").write_text('{"votes": [' + "1," * 40)
    problems = cda.check(artifact, committed)
    files = [p for p in artifact.rglob("*") if p.is_file()]
    total = sum(p.stat().st_size for p in files)
    big = (artifact / "out" / "votes.json").stat().st_size
    assert f"'out/votes.json': {big} bytes, over the 10 limit" in problems
    assert not any("not valid JSON" in p for p in problems)
    assert problems[-2:] == [f"{total} bytes in all, over the 100 limit", f"{len(files)} files, over the 5 limit"]


def test_main_exits_1_and_lists_problems(artifact, capsys, monkeypatch, committed):
    monkeypatch.setattr(cda, "COMMITTED_STATE", committed)
    (artifact / "out" / "index.html").write_text("")
    assert cda.main(["check", str(artifact)]) == 1
    assert "data artifact: 'out/index.html': unexpected file" in capsys.readouterr().err
    (artifact / "out" / "index.html").unlink()
    assert cda.main(["check", str(artifact)]) == 0
    assert capsys.readouterr().out == "data artifact: OK\n"
    assert cda.main(["check"]) == 2
    assert cda.main(["check", "--offline"]) == 2


def test_offline_skips_only_the_official_files(artifact, committed, monkeypatch):
    # The commit job re-checks data the verify job already confirmed against the official files.
    calls = []
    monkeypatch.setattr(cda, "confirm_official", lambda *args: calls.append(args) or ["official mismatch"])
    assert cda.check(artifact, committed) == ["official mismatch"]
    assert cda.check(artifact, committed, offline=True) == []
    assert len(calls) == 1
    # Every other check still runs: state that moves backwards fails offline too.
    (artifact / "bot" / "state.json").write_text(json.dumps(state("h119-2-0300", "s119-2-0262")))
    assert cda.check(artifact, committed, offline=True) == [
        "state.json: house last_vote_id goes back from h119-2-0323 to h119-2-0300"]


def test_main_offline(artifact, capsys, monkeypatch, committed):
    monkeypatch.setattr(cda, "COMMITTED_STATE", committed)
    monkeypatch.setattr(cda, "confirm_official", lambda *args: ["official mismatch"])
    assert cda.main(["check", str(artifact)]) == 1
    assert cda.main(["check", "--offline", str(artifact)]) == 0
    assert capsys.readouterr().out == "data artifact: OK\n"


def _write_senate_actions(artifact, doc):
    (artifact / "out" / "senate_floor_actions.json").write_text(json.dumps(doc))


def test_an_empty_senate_actions_log_passes(artifact, committed):
    _write_senate_actions(artifact, {"actions": []})
    assert cda.check(artifact, committed) == []


@pytest.mark.parametrize("doc, problem", [
    ({}, 'senate_floor_actions.json: must be {"actions": [...]}'),
    ({"actions": {}}, 'senate_floor_actions.json: must be {"actions": [...]}'),
    ({"actions": [{**SENATE_ACTION, "extra": 1}]}, "senate_floor_actions.json: entry 0: keys must be exactly"),
    ({"actions": [{**SENATE_ACTION, "congress": "119"}]}, "entry 0: congress has the wrong type"),
    ({"actions": [{**SENATE_ACTION, "congress": True}]}, "entry 0: congress has the wrong type"),
    ({"actions": [{**SENATE_ACTION, "action_date": "2026-02-30"}]}, "entry 0: action_date isn't a date"),
    ({"actions": [{**SENATE_ACTION, "method": "roll_call"}]}, "entry 0: method must be one of"),
    ({"actions": [{**SENATE_ACTION, "kind": "confirmed"}]}, "entry 0: kind must be one of"),
    ({"actions": [{**SENATE_ACTION, "vote_id": "x"}]}, "entry 0: vote_id isn't a vote ID"),
    ({"actions": [{**SENATE_ACTION, "action_id": "119-hr-186:2026-12-02:passed"}]}, "entry 0: action_id doesn't match"),
    ({"actions": [{**SENATE_ACTION, "action_id": "x"}]}, "entry 0: action_id doesn't match"),
    ({"actions": [{**SENATE_ACTION, "action_text": "Passed.\nPosted text"}]}, "entry 0: action_text must be one line"),
    ({"actions": [{**SENATE_ACTION, "title": "x" * 2001}]}, "entry 0: title must be one line"),
    ({"actions": [{**SENATE_ACTION, "floor_log_url": "https://x.test/" + chr(0x202e)}]},
     "entry 0: floor_log_url must be one line"),
])
def test_a_malformed_senate_actions_log_fails(artifact, committed, doc, problem):
    _write_senate_actions(artifact, doc)
    problems = cda.check(artifact, committed)
    assert len(problems) == 1 and problem in problems[0], problems


@pytest.mark.parametrize("doc, problem", [
    ({}, 'laws_and_vetoes.json: must be {"outcomes": [...], "awaiting": [...]}'),
    ({"outcomes": [OUTCOME]}, 'laws_and_vetoes.json: must be {"outcomes": [...], "awaiting": [...]}'),
    ({"outcomes": [], "awaiting": {}}, 'laws_and_vetoes.json: must be {"outcomes": [...], "awaiting": [...]}'),
    (laws_doc([{**OUTCOME, "extra": 1}]), "laws_and_vetoes.json: entry 0: keys must be exactly"),
    (laws_doc([{**OUTCOME, "congress": True}]), "entry 0: congress has the wrong type"),
    (laws_doc([{**OUTCOME, "over_veto": 0}]), "entry 0: over_veto has the wrong type"),
    (laws_doc([{**OUTCOME, "outcome": "signed"}]), "entry 0: outcome must be one of"),
    (laws_doc([{**OUTCOME, "outcome_date": "2026-02-30"}]), "entry 0: outcome_date isn't a date"),
    (laws_doc([{**OUTCOME, "law_type": "state"}]), "entry 0: law_type must be one of"),
    (laws_doc([{**OUTCOME, "law_number": "45"}]), "entry 0: law_number isn't a number like 119-45"),
    (laws_doc([{**OUTCOME, "vote_id": "x"}]), "entry 0: vote_id isn't a vote ID"),
    (laws_doc([{**OUTCOME, "bill_number": "9"}]), "entry 0: outcome_id doesn't match its congress"),
    (laws_doc([{**OUTCOME, "title": "An Act\nPosted text"}]), "entry 0: title must be one line"),
    (laws_doc([{**OUTCOME, "measure_label": "H.R. 185" + chr(0x202e)}]), "entry 0: measure_label must be one line"),
    (laws_doc([{**OUTCOME, "title": "x" * 2001}]), "entry 0: title must be one line"),
    (laws_doc([{**OUTCOME, "congress_gov_url": "https://example.test/"}]),
     "entry 0: congress_gov_url must start with https://www.congress.gov/"),
    (laws_doc(awaiting=[{**AWAITING, "extra": 1}]), "laws_and_vetoes.json: awaiting 0: keys must be exactly"),
    (laws_doc(awaiting=[{**AWAITING, "congress": True}]), "awaiting 0: congress has the wrong type"),
    (laws_doc(awaiting=[{**AWAITING, "bill_type": "hres", "bill_id": "119-hres-185"}]), "awaiting 0: bill_type must be one of"),
    (laws_doc(awaiting=[{**AWAITING, "deadline_date": "2026-12-32"}]), "awaiting 0: deadline_date isn't a date"),
    (laws_doc(awaiting=[{**AWAITING, "deadline_date": "2026-12-04"}]),
     "awaiting 0: deadline_date must be after presented_date"),
    (laws_doc(awaiting=[{**AWAITING, "vote_id": "x"}]), "awaiting 0: vote_id isn't a vote ID"),
    (laws_doc(awaiting=[{**AWAITING, "bill_number": "9"}]), "awaiting 0: bill_id doesn't match its congress"),
    (laws_doc(awaiting=[{**AWAITING, "title": "An Act\nPosted text"}]), "awaiting 0: title must be one line"),
    (laws_doc(awaiting=[{**AWAITING, "congress_gov_url": "https://example.test/"}]),
     "awaiting 0: congress_gov_url must start with https://www.congress.gov/"),
])
def test_malformed_laws_and_vetoes_fail(artifact, committed, doc, problem):
    (artifact / "out" / "laws_and_vetoes.json").write_text(json.dumps(doc))
    problems = cda.check(artifact, committed)
    assert len(problems) == 1 and problem in problems[0], problems


def test_laws_and_vetoes_with_no_law_number_yet_pass(artifact, committed):
    entry = {**OUTCOME, "law_type": None, "law_number": None, "title": None, "vote_id": None}
    (artifact / "out" / "laws_and_vetoes.json").write_text(json.dumps(laws_doc([entry])))
    assert cda.check(artifact, committed) == []
    # A no-break space or a curly quote is part of a title, not a break in it.
    entry = {**OUTCOME, "title": "The " + chr(0xa0) + chr(0x201c) + "Act" + chr(0x201d)}
    (artifact / "out" / "laws_and_vetoes.json").write_text(json.dumps(laws_doc([entry])))
    assert cda.check(artifact, committed) == []


def test_measures_awaiting_the_president_pass(artifact, committed):
    entry = {**AWAITING, "title": None, "congress_gov_url": None, "vote_id": None}
    (artifact / "out" / "laws_and_vetoes.json").write_text(json.dumps(laws_doc([OUTCOME], [AWAITING, entry])))
    assert cda.check(artifact, committed) == []


def test_senate_actions_log_that_isnt_json_is_reported_once(artifact, committed):
    (artifact / "out" / "senate_floor_actions.json").write_text("{")
    problems = cda.check(artifact, committed)
    assert len(problems) == 1 and "not valid JSON" in problems[0]


@pytest.mark.parametrize("name, doc", [
    ("laws_and_vetoes.json", lambda e: laws_doc([e])),
    ("laws_and_vetoes.json", lambda e: laws_doc(awaiting=[{**AWAITING, "vote_id": e["vote_id"]}])),
    ("senate_floor_actions.json", lambda e: {"actions": [e]}),
])
@pytest.mark.parametrize("vote_id, expected", [
    ("h119-2-0001", "vote_id h119-2-0001 isn't a vote on 'H.R. 185'"),   # another measure's vote
    ("h119-2-0999", "vote_id h119-2-0999 has no out/votes/h119-2-0999.json"),
    ("s119-2-0262", "vote_id s119-2-0262 isn't a vote on 'H.R. 185'"),   # a vote file with no measure
    ("h119-2-0002", "vote_id h119-2-0002 isn't a vote on 'H.R. 185'"),   # same number, other bill type
    ("h119-2-0003", "vote_id h119-2-0003 isn't a vote on 'H.R. 185'"),   # a number, not a string
])
def test_a_vote_id_must_be_a_vote_on_the_same_measure(artifact, committed, name, doc, vote_id, expected):
    write_vote(artifact, "h119-2-0001", 119, "hr", "186")
    write_vote(artifact, "h119-2-0002", 119, "s", "185")
    write_vote(artifact, "h119-2-0003", 119, "hr", 185)
    base = OUTCOME if name.startswith("laws") else SENATE_ACTION
    (artifact / "out" / name).write_text(json.dumps(doc({**base, "vote_id": vote_id})))
    problems = cda.check(artifact, committed)
    assert len(problems) == 1 and name in problems[0] and expected in problems[0], problems


def test_a_vote_on_the_same_measure_in_another_congress_fails(artifact, committed):
    write_vote(artifact, "h119-2-0324", 118, "hr", "185")
    problems = cda.check(artifact, committed)
    assert len(problems) == 2 and all("isn't a vote on 'H.R. 185'" in p for p in problems), problems


def test_a_vote_file_must_match_its_row_in_votes_json(artifact, committed):
    # The file and the entry agree on the measure, but votes.json lists the vote differently or not at all.
    path = artifact / "out" / "votes.json"
    row = json.loads(path.read_text())["votes"][0]
    path.write_text(json.dumps({"votes": [{**row, "bill_number": "999"}]}))
    problems = cda.check(artifact, committed)
    assert len(problems) == 2 and all("h119-2-0324.json doesn't match its row in votes.json" in p for p in problems)
    path.write_text(json.dumps({"votes": []}))
    problems = cda.check(artifact, committed)
    assert len(problems) == 2 and all("vote_id h119-2-0324 isn't in votes.json" in p for p in problems)
    # A votes.json that isn't a list of rows can't be compared with, so it fails (once, if it isn't JSON at all).
    path.write_text(json.dumps({"votes": {}}))
    assert cda.check(artifact, committed) == ['votes.json: must be {"votes": [...]}, each row with its own vote ID']
    # A repeated row could hide a forged one from the official check; an ID that isn't a vote ID
    # would be read as a path.
    for rows in ([row, {**row, "yea_count": 1}], [row, {**row, "vote_id": "../votes/h119-2-0324"}]):
        path.write_text(json.dumps({"votes": rows}))
        assert cda.check(artifact, committed) == [
            'votes.json: must be {"votes": [...]}, each row with its own vote ID']
    path.write_text("{")
    problems = cda.check(artifact, committed)
    assert len(problems) == 1 and "not valid JSON" in problems[0], problems


def test_a_null_vote_id_and_an_unreadable_vote_file(artifact, committed):
    (artifact / "out" / "laws_and_vetoes.json").write_text(json.dumps(laws_doc([{**OUTCOME, "vote_id": None}])))
    assert cda.check(artifact, committed) == []
    # An unreadable vote file is reported once, by the JSON check, not again by this one.
    (artifact / "out" / "votes" / "h119-2-0324.json").write_text("[")
    _write_senate_actions(artifact, {"actions": [SENATE_ACTION]})
    problems = cda.check(artifact, committed)
    assert len(problems) == 1 and "not valid JSON" in problems[0], problems


def _committed_senate_actions(tmp_path, monkeypatch, actions):
    (tmp_path / "committed").mkdir(exist_ok=True)
    path = tmp_path / "committed" / "senate_floor_actions.json"
    path.write_text(json.dumps({"actions": actions}))
    monkeypatch.setattr(cda, "COMMITTED_SENATE_ACTIONS", path)


def _action(number, day, **changes):
    """An entry on a measure (H.R. `number`) passed on `day`, with the ID export builds."""
    return {**SENATE_ACTION, "action_id": f"119-hr-{number}:{day}:passed", "action_date": day,
            "bill_number": number, "measure_label": f"H.R. {number}", "vote_id": None, **changes}


def test_senate_actions_keep_committed_entries_except_on_recent_days(artifact, committed, tmp_path, monkeypatch):
    old, recent, newest = _action("1", "2026-08-01"), _action("2", "2026-11-20"), _action("3", "2026-12-08")
    edge = _action("4", "2026-09-09")  # exactly 90 days before the newest: still a recent day
    _committed_senate_actions(tmp_path, monkeypatch, [newest, recent, edge, old])
    # The Senate corrected recent days: those entries are gone, the old one stays.
    _write_senate_actions(artifact, {"actions": [newest, old]})
    assert cda.check(artifact, committed) == []
    # Dropping an old entry fails, and so does emptying the log.
    _write_senate_actions(artifact, {"actions": [newest, recent, edge]})
    problems = cda.check(artifact, committed)
    assert problems == ["senate_floor_actions.json: 1 committed entry from more than 90 days before the "
                        "newest one dropped (e.g. '119-hr-1:2026-08-01:passed')"]
    _write_senate_actions(artifact, {"actions": []})
    assert len(cda.check(artifact, committed)) == 1


def test_an_old_committed_entry_may_only_change_its_vote_id(artifact, committed, tmp_path, monkeypatch):
    old, newest = _action("185", "2026-08-01"), _action("3", "2026-12-08")  # H.R. 185 has a vote on file
    _committed_senate_actions(tmp_path, monkeypatch, [newest, old])
    # Export relinks the measure's latest roll call, so a later vote is fine.
    _write_senate_actions(artifact, {"actions": [newest, {**old, "vote_id": "h119-2-0324"}]})
    assert cda.check(artifact, committed) == []
    # Any other change to an old entry fails, though the log is well formed.
    _write_senate_actions(artifact, {"actions": [newest, {**old, "action_text": "Passed with a changed text."}]})
    assert cda.check(artifact, committed) == ["senate_floor_actions.json: 1 committed entry from more than 90 "
                                              "days before the newest one changed (e.g. '119-hr-185:2026-08-01:passed')"]
    # A recent entry may change: export replaces those from the floor log.
    recent = _action("2", "2026-11-20")
    _committed_senate_actions(tmp_path, monkeypatch, [newest, recent])
    _write_senate_actions(artifact, {"actions": [newest, {**recent, "action_text": "Passed with a corrected text."}]})
    assert cda.check(artifact, committed) == []


def test_a_newer_entry_moves_the_window(artifact, committed, tmp_path, monkeypatch):
    mid = _action("5", "2026-06-01")
    _committed_senate_actions(tmp_path, monkeypatch, [_action("3", "2026-08-01"), mid])
    _write_senate_actions(artifact, {"actions": [_action("3", "2026-08-01")]})
    assert cda.check(artifact, committed) == []  # 61 days back: a recent day
    _write_senate_actions(artifact, {"actions": [_action("6", "2026-09-15")]})
    assert len(cda.check(artifact, committed)) == 1  # the same entry is now 106 days back


def test_a_far_future_entry_cannot_move_the_window(artifact, committed, tmp_path, monkeypatch):
    old, newest = _action("1", "2026-08-01"), _action("3", "2026-12-08")
    _committed_senate_actions(tmp_path, monkeypatch, [newest, old])
    # Without the cap, the 2099 entry would put every committed entry outside the window.
    _write_senate_actions(artifact, {"actions": [_action("9", "2099-01-01")]})
    problems = cda.check(artifact, committed)
    assert len(problems) == 1 and "entry 0: action_date is after tomorrow" in problems[0], problems
    # Tomorrow (UTC) is the latest day let in.
    tomorrow = (dt.datetime.now(dt.timezone.utc).date() + dt.timedelta(days=1)).isoformat()
    _write_senate_actions(artifact, {"actions": [newest, old, _action("9", tomorrow)]})
    assert cda.check(artifact, committed) == []
    # The day after tomorrow is out.
    beyond = (dt.datetime.now(dt.timezone.utc).date() + dt.timedelta(days=2)).isoformat()
    _write_senate_actions(artifact, {"actions": [_action("9", beyond)]})
    problems = cda.check(artifact, committed)
    assert len(problems) == 1 and "action_date is after tomorrow" in problems[0], problems


def test_dropped_and_changed_old_entries_are_both_reported(artifact, committed, tmp_path, monkeypatch):
    dropped, changed, newest = _action("1", "2026-08-01"), _action("2", "2026-08-02"), _action("3", "2026-12-08")
    _committed_senate_actions(tmp_path, monkeypatch, [newest, dropped, changed])
    _write_senate_actions(artifact, {"actions": [newest, {**changed, "title": "Another title"}]})
    problems = cda.check(artifact, committed)
    assert len(problems) == 2 and "dropped" in problems[0] and "changed" in problems[1], problems


def test_a_title_of_the_longest_allowed_length_passes(artifact, committed):
    _write_senate_actions(artifact, {"actions": [{**SENATE_ACTION, "title": "x" * 2000}]})
    assert cda.check(artifact, committed) == []


def test_an_empty_or_unreadable_committed_senate_actions_log(artifact, committed, tmp_path, monkeypatch):
    _committed_senate_actions(tmp_path, monkeypatch, [])
    assert cda.check(artifact, committed) == []
    cda.COMMITTED_SENATE_ACTIONS.write_text("{")
    assert cda.check(artifact, committed) == ["committed senate_floor_actions.json: can't be read"]


def test_a_malformed_committed_senate_actions_log_fails(artifact, committed, tmp_path, monkeypatch):
    _committed_senate_actions(tmp_path, monkeypatch, [{"extra": 1}])
    problems = cda.check(artifact, committed)
    assert len(problems) == 1 and problems[0].startswith("committed senate_floor_actions.json: entry 0")


def _write_session_days(path, house, senate):
    """Writes the log, keeping the Senate sitting the fixture's voice-vote confirmations need."""
    senate = senate + [CONFIRMATION_DAY_SITTING] if not any(
        e["date"] == CONFIRMATION_DAY_SITTING["date"] for e in senate) else senate
    path.write_text(json.dumps({"house": house, "senate": senate}))


def _sitting(day, **changes):
    return {**SITTING, "date": day, "convened_at": f"{day}T12:00:00-05:00", "adjourned_at": None, **changes}


def test_session_days_with_a_still_open_sitting_and_a_pro_forma_flag_pass(artifact, committed):
    _write_session_days(artifact / "out" / "session_days.json", [_sitting("2026-12-15")],
                        [_sitting("2026-12-14", pro_forma=True), _sitting("2026-12-15", pro_forma=False)])
    assert cda.check(artifact, committed) == []


def test_session_days_may_have_a_null_congress_and_two_sittings_on_a_date(artifact, committed):
    # A floor file's unparseable Congress exports as null; the Senate can sit twice on a date.
    _write_session_days(artifact / "out" / "session_days.json", [_sitting("2026-12-14", congress=None)],
                        [_sitting("2026-01-08"), _sitting("2026-01-08", convened_at="2026-01-08T18:00:00-05:00")])
    assert cda.check(artifact, committed) == []


@pytest.mark.parametrize("doc, problem", [
    ({}, "must be"),
    ({"house": [], "senate": [], "extra": []}, "must be"),
    ({"house": {}, "senate": []}, "must be"),
    ([], "must be"),
    ({"house": [{"date": "2026-12-14"}], "senate": []}, "house entry 0: keys must be exactly"),
    ({"house": [], "senate": [{**SITTING, "date": "Dec. 14"}]}, "senate entry 0: date isn't a date"),
    ({"house": [{**SITTING, "congress": True}], "senate": []}, "congress has the wrong type"),
    ({"house": [{**SITTING, "pro_forma": "yes"}], "senate": []}, "pro_forma has the wrong type"),
    ({"house": [{**SITTING, "convened_at": "2026-12-14T12:00:00"}], "senate": []},
     "convened_at isn't a date and time with an offset"),
    ({"house": [{**SITTING, "adjourned_at": "later"}], "senate": []},
     "adjourned_at isn't a date and time with an offset"),
    ({"house": [{**SITTING, "convened_at": "2026-12-14T12:00:00-05:00\n::error::x"}], "senate": []},
     "convened_at isn't a date and time with an offset"),
])
def test_malformed_session_days_fail(artifact, committed, doc, problem):
    (artifact / "out" / "session_days.json").write_text(json.dumps(doc))
    problems = cda.check(artifact, committed)
    assert len(problems) == 1 and problem in problems[0], problems


def _committed_session_days(tmp_path, monkeypatch, house, senate):
    (tmp_path / "committed").mkdir(exist_ok=True)
    path = tmp_path / "committed" / "session_days.json"
    _write_session_days(path, house, senate)
    monkeypatch.setattr(cda, "COMMITTED_SESSION_DAYS", path)


def test_session_days_keep_every_committed_date(artifact, committed, tmp_path, monkeypatch):
    _committed_session_days(tmp_path, monkeypatch, [_sitting("2026-12-10"), _sitting("2026-12-14")],
                            [_sitting("2026-12-14")])
    new = artifact / "out" / "session_days.json"
    # Later dates, and a sitting corrected on a date the files still cover, are fine.
    _write_session_days(new, [_sitting("2026-12-10", adjourned_at="2026-12-10T18:00:00-05:00"),
                              _sitting("2026-12-14"), _sitting("2026-12-15")], [_sitting("2026-12-14")])
    assert cda.check(artifact, committed) == []
    # A dropped date fails, per chamber.
    _write_session_days(new, [_sitting("2026-12-14")], [])
    assert cda.check(artifact, committed) == [
        "session_days.json: 1 committed house date dropped (e.g. 2026-12-10)",
        "session_days.json: 1 committed senate date dropped (e.g. 2026-12-14)",
    ]


def test_an_empty_or_malformed_committed_session_days_log(artifact, committed, tmp_path, monkeypatch):
    _committed_session_days(tmp_path, monkeypatch, [], [])
    assert cda.check(artifact, committed) == []
    cda.COMMITTED_SESSION_DAYS.write_text("{")
    assert cda.check(artifact, committed) == ["committed session_days.json: can't be read"]
    _write_session_days(cda.COMMITTED_SESSION_DAYS, [{"extra": 1}], [])
    problems = cda.check(artifact, committed)
    assert len(problems) == 1 and problems[0].startswith("committed session_days.json: house entry 0")


def test_session_days_out_of_range_fail(artifact, committed):
    tomorrow = (dt.datetime.now(dt.timezone.utc).date() + dt.timedelta(days=1)).isoformat()
    later = (dt.datetime.now(dt.timezone.utc).date() + dt.timedelta(days=2)).isoformat()
    path = artifact / "out" / "session_days.json"
    # The 119th Congress's first day and tomorrow (UTC) are the bounds.
    _write_session_days(path, [_sitting("2025-01-03")], [_sitting(tomorrow)])
    assert cda.check(artifact, committed) == []
    _write_session_days(path, [_sitting("2025-01-02"), _sitting("1789-03-04")], [_sitting(later)])
    assert cda.check(artifact, committed) == [
        "session_days.json: 2 house dates out of range (e.g. 1789-03-04)",
        f"session_days.json: 1 senate date out of range (e.g. {later})",
    ]


def stage(**changes):
    return {**FUNNEL, "stages": [{**FUNNEL_STAGE, **changes}]}


def test_a_bill_funnel_from_before_the_first_download_passes(artifact, committed):
    doc = {"newest_congress": None, "as_of_date": None, "days_into_term": None, "stages": []}
    (artifact / "out" / "bill_funnel.json").write_text(json.dumps(doc))
    assert cda.check(artifact, committed) == []


@pytest.mark.parametrize("doc, problem", [
    ([], "keys must be exactly"),
    ({**FUNNEL, "extra": 1}, "keys must be exactly"),
    ({**FUNNEL, "stages": {}}, "stages a list"),
    ({**FUNNEL, "stages": []}, "newest_congress must be null with no stages"),
    ({**FUNNEL, "newest_congress": None}, "newest_congress has the wrong type"),
    ({**FUNNEL, "days_into_term": True}, "days_into_term has the wrong type"),
    ({**FUNNEL, "as_of_date": "soon"}, "as_of_date isn't a date"),
    ({**FUNNEL, "newest_congress": 120}, "newest_congress has no stages"),
    ({**FUNNEL, "stages": [None]}, "stage 0: keys must be exactly"),
    (stage(measures="10"), "measures has the wrong type"),
    (stage(congress=True), "congress has the wrong type"),
    (stage(measure_group="others"), "measure_group must be one of"),
    (stage(stage="signed"), "stage must be one of"),
    (stage(stage_order=2), "stage_order doesn't match stage"),
    (stage(measure_group="simple_resolutions", stage="became_law", stage_order=5),
     "stage isn't one its measure_group can reach"),
    (stage(measures_at_same_point=-1), "measures_at_same_point is out of range"),
    (stage(measures=10**400), "measures is out of range"),
    (stage(same_point_date="2026-13-01"), "same_point_date isn't a date"),
    (stage(funnel_id="118-bills:introduced"), "funnel_id doesn't match"),
])
def test_a_malformed_bill_funnel_fails(artifact, committed, doc, problem):
    (artifact / "out" / "bill_funnel.json").write_text(json.dumps(doc))
    assert any(problem in p for p in cda.check(artifact, committed))


def trend(**changes):
    return {**TRENDS, "months": [{**TREND_MONTH, **changes}]}


def test_trends_with_no_months_pass(artifact, committed):
    (artifact / "out" / "trends.json").write_text(json.dumps({"months": []}))
    assert cda.check(artifact, committed) == []


@pytest.mark.parametrize("doc, problem", [
    ([], 'must be {"months": [...]}'),
    ({**TRENDS, "extra": 1}, 'must be {"months": [...]}'),
    ({"months": {}}, 'must be {"months": [...]}'),
    ({"months": [None]}, "month 0: keys must be exactly"),
    (trend(roll_calls="30"), "roll_calls has the wrong type"),
    (trend(congress=True), "congress has the wrong type"),
    (trend(month=202603), "month has the wrong type"),
    (trend(chamber="both"), "chamber must be house or senate"),
    (trend(month="2026-03-02"), "month isn't the first day of a month"),
    (trend(month="2026-13-01"), "month isn't the first day of a month"),
    (trend(not_voting_positions=-1), "not_voting_positions is out of range"),
    (trend(member_positions=10**400), "member_positions is out of range"),
    (trend(roll_calls=0, both_majorities_votes=0, majorities_opposed_votes=0, majorities_agreed_votes=0),
     "roll_calls must be at least 1"),
    (trend(both_majorities_votes=31, majorities_agreed_votes=11), "both_majorities_votes is more than roll_calls"),
    (trend(not_voting_positions=13000), "not_voting_positions is more than member_positions"),
    (trend(majorities_agreed_votes=7), "don't add up to both_majorities_votes"),
    (trend(margin_votes=31, margin_over_25_votes=9), "margin_votes is more than roll_calls"),
    (trend(margin_1_votes=4), "the margin ranges don't add up to margin_votes"),
    (trend(margin_6_10_votes=-1), "margin_6_10_votes is out of range"),
    ({"months": [TREND_MONTH, TREND_MONTH]}, "listed more than once"),
])
def test_malformed_trends_fail(artifact, committed, doc, problem):
    (artifact / "out" / "trends.json").write_text(json.dumps(doc))
    assert any(problem in p for p in cda.check(artifact, committed))


@pytest.mark.parametrize("doc, problem", [
    ({"days": [], "extra": 1}, 'must be {"days": [...]}'),
    ({"days": [None]}, "entry 0: keys must be exactly"),
    ({"days": [confirmation_day("2026-11-10", nominees="185")]}, "nominees has the wrong type"),
    ({"days": [confirmation_day("2026-11-10", congress=True)]}, "congress has the wrong type"),
    ({"days": [confirmation_day("2026-11-10", date="Nov. 10")]}, "date isn't a date"),
    ({"days": [confirmation_day("1789-03-04")]}, "date out of range"),
    # Before the count began, though within the 119th Congress.
    ({"days": [confirmation_day("2025-12-18")]}, "date out of range"),
    ({"days": [confirmation_day("2026-11-10", nominations=10_001, nominees=10_001, military_nominations=0,
                                military_nominees=0)]}, "counts don't add up"),
    ({"days": [confirmation_day("2026-11-10", nominees=1_000_001, military_nominees=1_000_000)]},
     "counts don't add up"),
    ({"days": [confirmation_day("2026-11-10", nominations=0, military_nominations=0, military_nominees=0)]},
     "counts don't add up"),
    ({"days": [confirmation_day("2026-11-10", nominees=2)]}, "counts don't add up"),
    ({"days": [confirmation_day("2026-11-10", military_nominations=4)]}, "counts don't add up"),
    # One civilian nomination left, but every person counted as military.
    ({"days": [confirmation_day("2026-11-10", military_nominees=185)]}, "counts don't add up"),
    ({"days": [confirmation_day("2026-11-10", floor_log_url="https://example.com/x")]},
     "floor_log_url isn't the day's senate.gov floor log"),
    ({"days": [confirmation_day("2026-11-10"), confirmation_day("2026-11-10")]}, "a date is listed twice"),
])
def test_a_malformed_voice_confirmations_log_fails(artifact, committed, doc, problem):
    (artifact / "out" / "senate_voice_confirmations.json").write_text(json.dumps(doc))
    assert any(problem in p for p in cda.check(artifact, committed))


def test_voice_confirmations_keep_old_committed_days_unchanged(artifact, committed, tmp_path):
    old = [confirmation_day("2026-11-10"), confirmation_day("2026-06-18"), confirmation_day("2026-05-12"),
           confirmation_day("2026-04-22")]
    path = tmp_path / "committed" / "senate_voice_confirmations.json"
    path.parent.mkdir()
    path.write_text(json.dumps({"days": old}))
    _write_session_days(artifact / "out" / "session_days.json", [],
                        [_sitting(d["date"]) for d in old])
    # Nov. 10 is recent, so the Senate's correction can drop it; June 18 and later are old:
    # May 12 dropped and Apr. 22 changed are flagged.
    new = [confirmation_day("2026-06-18"), confirmation_day("2026-04-22", nominees=186)]
    (artifact / "out" / "senate_voice_confirmations.json").write_text(json.dumps({"days": new}))
    assert cda.check(artifact, committed, committed_confirmations=path) == [
        "senate_voice_confirmations.json: 1 committed day from more than 90 days before the newest one "
        "dropped (e.g. '2026-05-12')",
        "senate_voice_confirmations.json: 1 committed day from more than 90 days before the newest one "
        "changed (e.g. '2026-04-22')",
    ]
    (artifact / "out" / "senate_voice_confirmations.json").write_text(json.dumps({"days": old[1:]}))
    assert cda.check(artifact, committed, committed_confirmations=path) == []


def test_voice_confirmation_days_must_be_senate_sittings(artifact, committed):
    path = artifact / "out" / "senate_voice_confirmations.json"
    # A House sitting on the date doesn't count; only the Senate's do.
    _write_session_days(artifact / "out" / "session_days.json", [_sitting("2026-11-12")], [_sitting("2026-11-10")])
    path.write_text(json.dumps({"days": [confirmation_day("2026-11-10"), confirmation_day("2026-11-12"),
                                         confirmation_day("2026-11-13")]}))
    assert cda.check(artifact, committed) == [
        "senate_voice_confirmations.json: 2 days not a Senate sitting in session_days.json (e.g. '2026-11-12')",
    ]
    path.write_text(json.dumps({"days": [confirmation_day("2026-11-12")]}))
    assert cda.check(artifact, committed) == [
        "senate_voice_confirmations.json: 1 day not a Senate sitting in session_days.json (e.g. '2026-11-12')",
    ]


def test_an_empty_voice_confirmations_log_needs_no_sittings(artifact, committed):
    (artifact / "out" / "senate_voice_confirmations.json").write_text(json.dumps({"days": []}))
    (artifact / "out" / "session_days.json").write_text(json.dumps({"house": [], "senate": []}))
    assert cda.check(artifact, committed) == []


@pytest.mark.parametrize("line", [
    MOTION_LINE, RESULT_LINE,
    {**MOTION_LINE, "measure": None, "motion": "adjourn", "congress": None},
    {**RESULT_LINE, "vote_id": None},
    {**MOTION_LINE, "mover": "Scott, Austin"},
])
def test_house_floor_motion_lines_like_export_writes_pass(artifact, committed, line):
    (artifact / "out" / "house_floor_motions.json").write_text(json.dumps({"lines": [line]}))
    assert cda.check(artifact, committed) == []


@pytest.mark.parametrize("doc, problem", [
    ({"actions": []}, 'house_floor_motions.json: must be {"lines": [...]}'),
    ({"lines": [{**MOTION_LINE, "extra": 1}]}, "house_floor_motions.json: line 0: keys must be exactly "
     "action_id, congress, day, line, measure, motion, mover, time, vote_id"),
    ({"lines": [{**MOTION_LINE, "congress": True}]}, "house_floor_motions.json: line 0: congress has the wrong type"),
    ({"lines": [{**MOTION_LINE, "action_id": "0x1"}]},
     "house_floor_motions.json: line 0: action_id isn't the Clerk's number"),
    ({"lines": [{**MOTION_LINE, "day": "2024-12-31"}]},
     "house_floor_motions.json: line 0: day isn't a date from 2025-01-03 to tomorrow"),
    # A line dated far ahead would move the kept-lines window past every committed line.
    ({"lines": [{**MOTION_LINE, "day": "2099-01-01"}]},
     "house_floor_motions.json: line 0: day isn't a date from 2025-01-03 to tomorrow"),
    ({"lines": [{**MOTION_LINE, "time": "9:59 P.M."}]}, "house_floor_motions.json: line 0: time isn't a date and time"),
    ({"lines": [{**MOTION_LINE, "line": "debate"}]}, "house_floor_motions.json: line 0: line must be motion or result"),
    ({"lines": [{**MOTION_LINE, "motion": "filibuster"}]}, "house_floor_motions.json: line 0: motion must be one of "
     "adjourn, commit, concur, discharge, instruct, recommit, reconsider, refer, rise, suspend, table"),
    ({"lines": [{**MOTION_LINE, "mover": None}]},
     "house_floor_motions.json: line 0: mover must be given on a motion line, and only there"),
    ({"lines": [{**RESULT_LINE, "mover": "Guest"}]},
     "house_floor_motions.json: line 0: mover must be given on a motion line, and only there"),
    ({"lines": [{**MOTION_LINE, "vote_id": "h119-2-0324"}]},
     "house_floor_motions.json: line 0: vote_id must be a House vote ID, on a result line"),
    ({"lines": [{**RESULT_LINE, "vote_id": "s119-2-0262"}]},
     "house_floor_motions.json: line 0: vote_id must be a House vote ID, on a result line"),
    ({"lines": [{**MOTION_LINE, "mover": "Guest\n::warning::x"}]},
     "house_floor_motions.json: line 0: mover must be one line of printable text, at most 60 characters"),
    ({"lines": [MOTION_LINE, MOTION_LINE]}, "house_floor_motions.json: an action_id is listed twice on one day"),
])
def test_malformed_house_floor_motions_fail(artifact, committed, doc, problem):
    (artifact / "out" / "house_floor_motions.json").write_text(json.dumps(doc))
    assert cda.check(artifact, committed) == [problem]


def test_an_action_id_may_come_again_on_another_day(artifact, committed, tmp_path):
    # The Clerk's counter may start again in a new Congress: a line is its day and ID.
    path = tmp_path / "committed" / "house_floor_motions.json"
    path.parent.mkdir()
    old = [_motion("7", "2026-10-01")]
    path.write_text(json.dumps({"lines": old}))
    (artifact / "out" / "house_floor_motions.json").write_text(
        json.dumps({"lines": [old[0], _motion("7", "2026-12-14")]}))
    assert cda.check(artifact, committed, committed_motions=path) == []


def test_house_floor_motions_are_required(artifact, committed):
    (artifact / "out" / "house_floor_motions.json").unlink()
    assert cda.check(artifact, committed) == ["out/house_floor_motions.json: missing"]


def _motion(action_id: str, day: str, **fields) -> dict:
    return {**MOTION_LINE, "action_id": action_id, "day": day, "time": f"{day}T12:00:00", **fields}


def test_house_floor_motions_keep_committed_lines_older_than_the_window(artifact, committed, tmp_path):
    path = tmp_path / "committed" / "house_floor_motions.json"
    path.parent.mkdir()
    old = [_motion("1", "2026-10-01"), _motion("2", "2026-10-02"), _motion("3", "2026-12-01")]
    path.write_text(json.dumps({"lines": old}))
    new = artifact / "out" / "house_floor_motions.json"
    # A line on a recent day can be dropped or changed: export follows the Clerk's file for it.
    new.write_text(json.dumps({"lines": [old[0], old[1], _motion("4", "2026-12-14")]}))
    assert cda.check(artifact, committed, committed_motions=path) == []
    new.write_text(json.dumps({"lines": [_motion("2", "2026-10-02", mover="Guest"), _motion("4", "2026-12-14")]}))
    assert cda.check(artifact, committed, committed_motions=path) == [
        "house_floor_motions.json: 1 committed line from more than 30 days before the newest one dropped (e.g. '1')",
        "house_floor_motions.json: 1 committed line from more than 30 days before the newest one changed (e.g. '2')",
    ]


def _write_vote_doc(artifact, vote_id="h119-2-0324", **fields):
    path = artifact / "out" / "votes" / f"{vote_id}.json"
    doc = json.loads(path.read_text()) if path.exists() else {}
    path.write_text(json.dumps({**doc, **fields}))


MOTION_BY = {"bioguide_id": "C001103", "motion": "suspend", "day": "2026-12-14"}


def test_vote_files_with_the_movers_export_writes_pass(artifact, committed):
    _write_vote_doc(artifact, motion_by=MOTION_BY, amendment_by={"bioguide_id": "R000614"})
    assert cda.check(artifact, committed) == []


@pytest.mark.parametrize("fields, problem", [
    ({"motion_by": {**MOTION_BY, "extra": 1}}, "motion_by: keys must be exactly bioguide_id, day, motion"),
    ({"motion_by": "C001103"}, "motion_by: keys must be exactly bioguide_id, day, motion"),
    ({"amendment_by": {"bioguide_id": "R000614", "day": "2026-12-14"}},
     "amendment_by: keys must be exactly bioguide_id"),
    ({"motion_by": {**MOTION_BY, "bioguide_id": "<b>x</b>"}}, "motion_by: bioguide_id isn't a Bioguide ID"),
    ({"amendment_by": {"bioguide_id": "r000614"}}, "amendment_by: bioguide_id isn't a Bioguide ID"),
    ({"amendment_by": {"bioguide_id": None}}, "amendment_by: bioguide_id isn't a Bioguide ID"),
    ({"motion_by": {**MOTION_BY, "motion": "filibuster"}}, "motion_by: motion must be one of "),
    ({"motion_by": {**MOTION_BY, "motion": ["suspend"]}}, "motion_by: motion must be one of "),
    ({"motion_by": {**MOTION_BY, "motion": {"a": 1}}}, "motion_by: motion must be one of "),
    ({"motion_by": {**MOTION_BY, "day": "2026-13-01"}}, "motion_by: day isn't a date"),
    ({"motion_by": {**MOTION_BY, "day": True}}, "motion_by: day isn't a date"),
    ({"motion_by": {**MOTION_BY, "day": None}}, "motion_by: day isn't a date"),
    ({"motion_by": {**MOTION_BY, "day": "2026-12-13"}},
     "motion_by: the motion line the motions log pairs with this vote is a suspend motion on 2026-12-14"),
    ({"motion_by": {**MOTION_BY, "motion": "adjourn"}},
     "motion_by: the motion line the motions log pairs with this vote is a suspend motion on 2026-12-14"),
])
def test_malformed_or_unsupported_movers_fail(artifact, committed, fields, problem):
    _write_vote_doc(artifact, **fields)
    problems = cda.check(artifact, committed)
    assert len(problems) == 1 and problems[0].startswith(f"h119-2-0324.json: {problem}")


def test_a_motion_by_needs_a_motion_line_paired_with_the_vote(artifact, committed):
    _write_vote_doc(artifact, "h119-2-0325", motion_by=MOTION_BY)
    assert cda.check(artifact, committed) == [
        "h119-2-0325.json: motion_by: the motions log pairs no motion line with this vote"]


def test_a_motion_by_must_be_the_motion_its_vote_decided(artifact, committed):
    # A motion of the same kind, day and measure isn't enough: an earlier roll call (here
    # h119-2-0323) decided it, so export pairs nothing with h119-2-0324.
    decided = {**RESULT_LINE, "action_id": "22790", "time": "2026-12-14T22:00:00", "vote_id": "h119-2-0323"}
    (artifact / "out" / "house_floor_motions.json").write_text(
        json.dumps({"lines": [MOTION_LINE, decided, RESULT_LINE]}))
    _write_vote_doc(artifact, motion_by=MOTION_BY)
    assert cda.check(artifact, committed) == [
        "h119-2-0324.json: motion_by: the motions log pairs no motion line with this vote"]
    # Nor is any motion of the kind: the latest one before the result is the one decided.
    later = {**MOTION_LINE, "action_id": "22791", "day": "2026-12-15", "time": "2026-12-15T10:00:00",
             "mover": "Guest"}
    result = {**RESULT_LINE, "day": "2026-12-15", "time": "2026-12-15T11:00:00"}
    (artifact / "out" / "house_floor_motions.json").write_text(json.dumps({"lines": [MOTION_LINE, later, result]}))
    assert cda.check(artifact, committed) == [
        "h119-2-0324.json: motion_by: the motion line the motions log pairs with this vote is a "
        "suspend motion on 2026-12-15"]


def _line(action_id, line, motion, measure="H.R. 1", vote_id=None, mover="Guest", congress=119, day="2026-12-14"):
    return {"action_id": str(action_id), "congress": congress, "day": day, "time": f"{day}T10:{action_id:02d}:00",
            "measure": measure, "line": line, "motion": motion, "mover": mover if line == "motion" else None,
            "vote_id": vote_id}


def test_the_check_pairs_motions_as_export_does():
    from yan.export.movers import paired_motions
    log = [
        _line(1, "motion", "suspend"),
        _line(2, "result", "suspend"),  # decided by voice vote
        _line(3, "motion", "suspend", mover="Foxx"),
        _line(4, "motion", "recommit", mover="Mills"),
        _line(5, "result", "suspend", vote_id="h119-2-0300"),
        _line(6, "result", "suspend", vote_id="h119-2-0301"),  # nothing open
        _line(7, "motion", "adjourn", measure=None, mover="Mast"),
        _line(8, "result", "recommit", measure="H.R. 2", vote_id="h119-2-0302"),  # another measure
        _line(9, "result", "adjourn", measure=None, vote_id="h119-2-0303"),
        _line(10, "motion", "recommit", congress=120, day="2027-01-10", mover="Lee"),
        _line(11, "result", "recommit", vote_id="h119-2-0304"),
        _line(12, "result", "recommit", congress=120, day="2027-01-10", vote_id="h120-1-0001"),
    ]
    pairs = cda.paired_motion_lines(log)
    assert pairs == paired_motions(log)
    assert {v: m["mover"] for v, m in pairs.items()} == {
        "h119-2-0300": "Foxx", "h119-2-0303": "Mast", "h119-2-0304": "Mills", "h120-1-0001": "Lee"}
    # In export's order whatever the file's: a reordered log can't move a result before its motion.
    assert cda.paired_motion_lines(log[::-1]) == pairs


def test_lines_logged_the_same_second_are_paired_in_the_clerks_order():
    from yan.export.movers import paired_motions
    # By number, not as text: "10" comes after "9".
    log = [_line(9, "motion", "suspend", mover="Foxx"), {**_line(10, "result", "suspend", vote_id="h119-2-0300")}]
    log[1]["time"] = log[0]["time"]
    assert cda.paired_motion_lines(log[::-1]) == paired_motions(log) == {"h119-2-0300": log[0]}


def legislator(bioguide_id, name, state="GA"):
    return (f'<recorded-vote><legislator name-id="{bioguide_id}" sort-field="{name}" unaccented-name="{name}" '
            f'party="R" state="{state}" role="legislator">{name}</legislator><vote>Yea</vote></recorded-vote>')


def test_official_names_are_the_clerks_names_without_accents():
    root = cda.read_official("h119-2-0324", house_xml(legislators=legislator("C001103", "Carter (GA)")
                                                      + legislator("V000081", "Vel\u00e1zquez")))
    assert cda.official_names(root) == {"C001103": "Carter (GA)", "V000081": "Velazquez"}


@pytest.mark.parametrize(("listed", "mover", "same"), [
    ("Carter (GA)", "Carter (GA)", True),
    ("Carter (GA)", "Carter", True),  # a second Carter was sworn in between motion and roll call
    ("Velazquez", "Vel\u00e1zquez", True),
    ("Carter (TX)", "Carter (GA)", False),
    ("Carter (GA)", "Cart", False),
    ("Carter (Georgia)", "Carter", False),
    ("Carter (GA) Jr.", "Carter", False),
    ("Smith", "Carter", False),
    (None, "Carter", False),
])
def test_a_mover_is_the_listed_name_or_that_name_with_a_state_suffix(listed, mover, same):
    assert cda.same_clerk_name(listed, mover) is same


def test_a_motion_by_may_be_listed_with_a_state_suffix_the_motion_line_lacks(artifact, committed, official_files):
    """A second Carter was sworn in between the motion ("Carter") and the roll call ("Carter (GA)")."""
    files, fetched = official_files
    motion = {**MOTION_LINE, "mover": "Carter"}
    (artifact / "out" / "house_floor_motions.json").write_text(json.dumps({"lines": [motion, RESULT_LINE]}))
    _write_vote_doc(artifact, motion_by=MOTION_BY)
    files[HOUSE_324] = house_xml(legislators=legislator("C001103", "Carter (GA)") + legislator("S000001", "Smith (NJ)"))
    files[FLOOR_1214] = floor_xml([motion, RESULT_LINE])  # the motion line is new since main's log
    assert cda.check(artifact, committed) == []
    # A member whose official name isn't "Carter" plus a suffix still fails.
    _write_vote_doc(artifact, motion_by={**MOTION_BY, "bioguide_id": "S000001"})
    assert cda.check(artifact, committed) == [
        "out/votes/h119-2-0324.json: motion_by: the official roll call doesn't list S000001 as "
        "'Carter', the motion line's mover"]


def test_a_new_motion_by_must_be_the_member_the_roll_call_lists_by_the_movers_name(
        artifact, committed, official_files):
    files, fetched = official_files
    _write_vote_doc(artifact, motion_by=MOTION_BY)
    files[HOUSE_324] = house_xml(legislators=legislator("C001103", "Carter (GA)") + legislator("C001051", "Carter (TX)"))
    assert cda.check(artifact, committed) == []
    assert fetched == [HOUSE_324]
    # Another real member, or a member not on the roll call, fails.
    _write_vote_doc(artifact, motion_by={**MOTION_BY, "bioguide_id": "C001051"})
    assert cda.check(artifact, committed) == [
        "out/votes/h119-2-0324.json: motion_by: the official roll call doesn't list C001051 as "
        "'Carter (GA)', the motion line's mover"]
    _write_vote_doc(artifact, motion_by={**MOTION_BY, "bioguide_id": "A000055"})
    assert cda.check(artifact, committed) == [
        "out/votes/h119-2-0324.json: motion_by: the official roll call doesn't list A000055 as "
        "'Carter (GA)', the motion line's mover"]
    # Accents don't count: the floor proceedings drop them.
    files[HOUSE_324] = house_xml(legislators=legislator("A000055", "C\u00e1rter (GA)"))
    assert cda.check(artifact, committed) == []
    # An official file that can't be read is a problem.
    files[HOUSE_324] = OSError("down")
    assert cda.check(artifact, committed) == [
        "out/votes/h119-2-0324.json: h119-2-0324: official file "
        "https://clerk.house.gov/evs/2026/roll324.xml can't be read ('down')"]


def test_an_unchanged_motion_by_isnt_fetched_again(artifact, committed, official_files):
    _, fetched = official_files
    _write_vote_doc(artifact, motion_by=MOTION_BY)
    (cda.COMMITTED_VOTES / "h119-2-0324.json").write_text((artifact / "out/votes/h119-2-0324.json").read_text())
    assert cda.check(artifact, committed) == []
    assert fetched == []


def test_offline_skips_the_motion_by_official_check(artifact, committed, official_files):
    _, fetched = official_files
    _write_vote_doc(artifact, motion_by=MOTION_BY)
    assert cda.check(artifact, committed, offline=True) == []
    assert fetched == []


def _commit_vote_fields(vote_id="h119-2-0324", **fields):
    """Main's committed vote file for `vote_id`, with `fields` set."""
    path = cda.COMMITTED_VOTES / f"{vote_id}.json"
    doc = json.loads(path.read_text()) if path.exists() else {}
    path.write_text(json.dumps({**doc, **fields}))


# A motion_by main committed for both votes, which export since rewrote.
EARLIER_MOTION_BY = {**MOTION_BY, "day": "2026-12-13"}
ROLL_001 = "https://clerk.house.gov/evs/2027/roll001.xml"


def test_only_a_sample_of_changed_motion_bys_on_votes_not_fetched_otherwise_is_checked(
        artifact, committed, official_files, monkeypatch):
    files, fetched = official_files
    monkeypatch.setattr(cda, "MAX_MOVER_CHECKS", 1)
    _commit_vote_fields(motion_by=EARLIER_MOTION_BY)
    _commit_vote_fields("h120-1-0001", motion_by=EARLIER_MOTION_BY)
    second = {**MOTION_LINE, "action_id": "22797", "time": "2026-12-14T22:40:00", "measure": "H.R. 2"}
    second_result = {**RESULT_LINE, "action_id": "22798", "time": "2026-12-14T22:50:00", "measure": "H.R. 2",
                     "vote_id": "h120-1-0001"}
    (artifact / "out" / "house_floor_motions.json").write_text(
        json.dumps({"lines": [MOTION_LINE, RESULT_LINE, second, second_result]}))
    # Main's log has the lines too, so only the roll calls are fetched.
    cda.COMMITTED_MOTIONS.write_text((artifact / "out" / "house_floor_motions.json").read_text())
    _write_vote_doc(artifact, motion_by=MOTION_BY)
    _write_vote_doc(artifact, "h120-1-0001", motion_by=MOTION_BY)
    files[HOUSE_324] = house_xml(legislators=legislator("C001103", "Carter (GA)"))
    files["https://clerk.house.gov/evs/2027/roll001.xml"] = house_xml(
        congress="120", session="1st", roll="1", legislators=legislator("C001103", "Carter (GA)"))
    assert cda.check(artifact, committed) == []
    assert len(fetched) == 1


def test_a_motion_by_on_a_vote_fetched_anyway_is_always_checked(artifact, committed, official_files, monkeypatch):
    files, fetched = official_files
    monkeypatch.setattr(cda, "MAX_MOVER_CHECKS", 0)
    # Same member as main's, a different day: sampled, so with no sample, not checked.
    _commit_vote_fields(motion_by=EARLIER_MOTION_BY)
    _write_vote_doc(artifact, motion_by=MOTION_BY)
    files[HOUSE_324] = house_xml(legislators=legislator("C001103", "Jones"))
    assert cda.check(artifact, committed) == []
    assert fetched == []
    # Its counts changed too, so its file is fetched for them, and the motion_by is checked.
    unlogged_change(artifact, "h119-2-0324", yea_count=216, nay_count=214)
    _commit_vote_fields(motion_by=EARLIER_MOTION_BY)
    assert cda.check(artifact, committed) == [
        "out/votes/h119-2-0324.json: motion_by: the official roll call doesn't list C001103 as "
        "'Carter (GA)', the motion line's mover"]
    assert fetched == [HOUSE_324]


def test_a_senate_vote_has_no_motion_by(artifact, committed):
    _write_vote_doc(artifact, "s119-2-0262", motion_by=MOTION_BY)
    assert cda.check(artifact, committed) == ["s119-2-0262.json: motion_by: only a House vote has one"]


SENATE_POSITIONS = {"W000779": "Yea", "C001047": "Nay"}


def test_a_senate_vote_may_have_an_amendment_by(artifact, committed):
    _write_vote_doc(artifact, "s119-2-0262", positions=SENATE_POSITIONS, amendment_by={"bioguide_id": "W000779"})
    assert cda.check(artifact, committed) == []


@pytest.mark.parametrize("fields", [
    {"positions": SENATE_POSITIONS, "amendment_by": {"bioguide_id": "R000614"}},  # not on the roll call
    {"amendment_by": {"bioguide_id": "W000779"}},                                 # no positions
    {"positions": ["W000779"], "amendment_by": {"bioguide_id": "W000779"}},       # positions not an object
])
def test_a_senate_amendment_by_must_be_a_member_the_roll_call_lists(artifact, committed, fields):
    _write_vote_doc(artifact, "s119-2-0262", **fields)
    assert cda.check(artifact, committed) == [
        "s119-2-0262.json: amendment_by: the roll call doesn't list that member"]
    assert cda.check(artifact, committed, offline=True) == [
        "s119-2-0262.json: amendment_by: the roll call doesn't list that member"]


def test_the_check_reads_amendment_authors_as_export_does():
    from yan.export.movers import _AUTHOR, amendment_author
    from yan.stage.directory import STATES
    assert cda.STATES == STATES
    assert cda.AMENDMENT_AUTHOR.pattern == _AUTHOR.pattern and cda.AMENDMENT_AUTHOR.flags == _AUTHOR.flags
    for author in ["Roy of Texas Amendment No. 6", "Waters of California Part B Amendment No. 3",
                   "Austin Scott of Georgia Amendment", "Norton of District of Columbia Amendment No. 1",
                   "Roy  of\nTexas Amendment", "Roy of Narnia Amendment", "Roy Amendment No. 6", "", None]:
        assert cda.amendment_author(author) == amendment_author(author)


AUTHOR_LEGISLATORS = (
    legislator("R000614", "Roy", "TX") + legislator("R000001", "Roy", "GA")
    + legislator("S001189", "Scott, Austin", "GA") + legislator("S001157", "Scott, David", "GA")
    + legislator("C001051", "Carter (TX)", "TX") + legislator("C001103", "Carter (GA)", "GA")
    + legislator("V000081", "Vel\u00e1zquez", "NY") + legislator("J000001", "Johnson, Dusty (SD)", "SD"))
ROY_ROLL_CALL = house_xml(author="Roy of Texas Amendment No. 6", legislators=AUTHOR_LEGISLATORS)


@pytest.mark.parametrize(("author", "members"), [
    ("Roy of Texas Amendment No. 6", {"R000614"}),  # by state: the Georgia Roy isn't named
    ("Austin Scott of Georgia Amendment", {"S001189"}),
    ("Scott of Georgia Amendment", {"S001189", "S001157"}),  # export matches neither
    ("Carter of Texas Amendment En Bloc No. 2", {"C001051"}),  # the state suffix is dropped
    ("Velazquez of New York Amendment", {"V000081"}),  # accents don't count
    ("Dusty Johnson of South Dakota Amendment", {"J000001"}),  # first name, surname and a suffix
    ("Johnson of South Dakota Amendment", {"J000001"}),
    ("Smith of Texas Amendment", set()),
    ("Roy of Narnia Amendment", None),
    (None, None),
])
def test_an_amendment_author_names_the_members_from_its_state_by_surname(author, members):
    root = cda.read_official("h119-2-0324", house_xml(author=author, legislators=AUTHOR_LEGISLATORS))
    assert cda.authored_by(root) == (author, members)


def test_a_new_house_amendment_by_must_be_the_member_its_roll_call_names(artifact, committed, official_files):
    files, fetched = official_files
    _write_vote_doc(artifact, amendment_by={"bioguide_id": "R000614"})
    files[HOUSE_324] = ROY_ROLL_CALL
    assert cda.check(artifact, committed) == []
    assert fetched == [HOUSE_324]
    # Another member, even one with the author's surname from another state, fails.
    _write_vote_doc(artifact, amendment_by={"bioguide_id": "R000001"})
    assert cda.check(artifact, committed) == [
        "out/votes/h119-2-0324.json: amendment_by: R000001 isn't the one member the official roll call's "
        "amendment author 'Roy of Texas Amendment No. 6' names"]
    # So does a roll call with no amendment author, or one naming two members.
    files[HOUSE_324] = house_xml(legislators=legislator("R000614", "Roy", "TX"))
    _write_vote_doc(artifact, amendment_by={"bioguide_id": "R000614"})
    assert cda.check(artifact, committed) == [
        "out/votes/h119-2-0324.json: amendment_by: R000614 isn't the one member the official roll call's "
        "amendment author None names"]
    files[HOUSE_324] = ROY_ROLL_CALL.replace(b"Roy of Texas", b"Scott of Georgia")
    _write_vote_doc(artifact, amendment_by={"bioguide_id": "S001189"})
    assert cda.check(artifact, committed)[0].startswith(
        "out/votes/h119-2-0324.json: amendment_by: S001189 isn't the one member")


def test_an_unchanged_amendment_by_or_a_senate_one_isnt_fetched(artifact, committed, official_files):
    _, fetched = official_files
    _write_vote_doc(artifact, amendment_by={"bioguide_id": "R000614"})
    (cda.COMMITTED_VOTES / "h119-2-0324.json").write_text((artifact / "out/votes/h119-2-0324.json").read_text())
    # A Senate amendment_by new since main's file (which is the artifact's before this edit).
    _write_vote_doc(artifact, "s119-2-0262", positions=SENATE_POSITIONS, amendment_by={"bioguide_id": "W000779"})
    assert cda.check(artifact, committed) == []
    assert fetched == []
    assert cda.check(artifact, committed, offline=True) == []


def test_a_vote_with_a_new_motion_by_and_amendment_by_is_fetched_once(artifact, committed, official_files):
    files, fetched = official_files
    _write_vote_doc(artifact, motion_by=MOTION_BY, amendment_by={"bioguide_id": "R000001"})
    files[HOUSE_324] = ROY_ROLL_CALL
    assert cda.check(artifact, committed) == [
        "out/votes/h119-2-0324.json: amendment_by: R000001 isn't the one member the official roll call's "
        "amendment author 'Roy of Texas Amendment No. 6' names"]
    assert fetched == [HOUSE_324]


def test_a_motion_by_or_amendment_by_naming_another_member_than_mains_is_always_checked(
        artifact, committed, official_files, monkeypatch):
    # Changes that keep main's member are sampled, so they can't hide a forged member: padding
    # a run with motion_by day changes on many votes still leaves the forged one checked.
    files, fetched = official_files
    monkeypatch.setattr(cda, "MAX_MOVER_CHECKS", 0)
    _commit_vote_fields(motion_by=EARLIER_MOTION_BY)
    _commit_vote_fields("h120-1-0001", amendment_by={"bioguide_id": "R000614"})
    _write_vote_doc(artifact, motion_by=MOTION_BY)
    _write_vote_doc(artifact, "h120-1-0001", amendment_by={"bioguide_id": "R000001"})
    files[ROLL_001] = house_xml(congress="120", session="1st", roll="1", author="Roy of Texas Amendment No. 1",
                                legislators=legislator("R000614", "Roy", "TX"))
    assert cda.check(artifact, committed) == [
        "out/votes/h120-1-0001.json: amendment_by: R000001 isn't the one member the official roll call's "
        "amendment author 'Roy of Texas Amendment No. 1' names"]
    assert fetched == [ROLL_001]
    # Likewise a motion_by naming another member.
    fetched.clear()
    _write_vote_doc(artifact, "h120-1-0001", amendment_by={"bioguide_id": "R000614"})
    _write_vote_doc(artifact, motion_by={**MOTION_BY, "bioguide_id": "A000055"})
    files[HOUSE_324] = house_xml(legislators=legislator("C001103", "Carter (GA)"))
    assert cda.check(artifact, committed) == [
        "out/votes/h119-2-0324.json: motion_by: the official roll call doesn't list A000055 as "
        "'Carter (GA)', the motion line's mover"]
    assert fetched == [HOUSE_324]


def test_motion_by_and_amendment_by_main_has_null_or_cant_read_is_checked(
        artifact, committed, official_files, monkeypatch):
    files, fetched = official_files
    monkeypatch.setattr(cda, "MAX_MOVER_CHECKS", 0)
    _commit_vote_fields(motion_by=None)
    (cda.COMMITTED_VOTES / "h120-1-0001.json").write_text("{not json")
    _write_vote_doc(artifact, motion_by=MOTION_BY)
    _write_vote_doc(artifact, "h120-1-0001", amendment_by={"bioguide_id": "R000614"})
    files[HOUSE_324] = house_xml(legislators=legislator("C001103", "Carter (GA)"))
    files[ROLL_001] = house_xml(congress="120", session="1st", roll="1", author="Roy of Texas Amendment No. 1",
                                legislators=legislator("R000614", "Roy", "TX"))
    assert cda.check(artifact, committed) == []
    assert sorted(fetched) == [HOUSE_324, ROLL_001]


def test_a_senate_amendment_by_isnt_fetched_or_counted_toward_the_limit(
        artifact, committed, official_files, monkeypatch):
    _, fetched = official_files
    monkeypatch.setattr(cda, "MAX_NEW_MEMBER_CHECKS", 0)
    _write_vote_doc(artifact, "s119-2-0262", positions=SENATE_POSITIONS, amendment_by={"bioguide_id": "W000779"})
    (cda.COMMITTED_VOTES / "s119-2-0262.json").write_text(json.dumps({"positions": SENATE_POSITIONS}))
    assert cda.check(artifact, committed) == []
    assert fetched == []


def test_every_motion_by_and_amendment_by_main_doesnt_have_is_checked(
        artifact, committed, official_files, monkeypatch):
    # Dropping them isn't checked, so restoring a dropped batch can't be sampled: a forged
    # value restored among real ones is caught however many there are.
    files, fetched = official_files
    monkeypatch.setattr(cda, "MAX_MOVER_CHECKS", 0)
    _write_vote_doc(artifact, motion_by=MOTION_BY)
    _write_vote_doc(artifact, "h120-1-0001", amendment_by={"bioguide_id": "R000001"})
    files[HOUSE_324] = house_xml(legislators=legislator("C001103", "Carter (GA)"))
    files[ROLL_001] = house_xml(congress="120", session="1st", roll="1", author="Roy of Texas Amendment No. 1",
                                legislators=legislator("R000614", "Roy", "TX"))
    assert cda.check(artifact, committed) == [
        "out/votes/h120-1-0001.json: amendment_by: R000001 isn't the one member the official roll call's "
        "amendment author 'Roy of Texas Amendment No. 1' names"]
    assert sorted(fetched) == [HOUSE_324, ROLL_001]


def test_more_votes_naming_a_member_main_doesnt_than_one_run_confirms_fail(
        artifact, committed, official_files, monkeypatch):
    files, fetched = official_files
    monkeypatch.setattr(cda, "MAX_NEW_MEMBER_CHECKS", 1)
    _write_vote_doc(artifact, motion_by=MOTION_BY)
    _write_vote_doc(artifact, "h120-1-0001", amendment_by={"bioguide_id": "R000614"})
    assert cda.check(artifact, committed) == [
        "motion_by and amendment_by: 2 votes name a member main's vote file doesn't, more than the 1 the "
        "official check confirms in one run"]
    assert fetched == []
    # A vote whose file is fetched anyway doesn't count toward the limit.
    files[HOUSE_324] = house_xml(legislators=legislator("C001103", "Carter (GA)"))
    files[ROLL_001] = house_xml(congress="120", session="1st", roll="1", author="Roy of Texas Amendment No. 1",
                                legislators=legislator("R000614", "Roy", "TX"))
    unlogged_change(artifact, "h119-2-0324", yea_count=216, nay_count=214)
    assert cda.check(artifact, committed) == []
    assert sorted(fetched) == [HOUSE_324, ROLL_001]


def test_a_vote_file_that_isnt_an_object_has_no_movers_to_check(artifact, committed):
    (artifact / "out" / "votes" / "h120-1-0001.json").write_text("[]")
    assert cda.check(artifact, committed) == []


def _floor_action(uid, time, text, item=None, code="H00000"):
    item_el = f"<action_item>{item}</action_item>" if item else ""
    return (f'<floor_action act-id="{code}" unique-id="{uid}"><action_time for-search="{time}">x</action_time>'
            f"{item_el}<action_description>\n{text}\n</action_description></floor_action>")


def _floor_day(date, *actions, congress="119"):
    return (f'<legislative_activity><legislative_day date="{date}"/><legislative_congress congress="{congress}" '
            f'session="1"/><floor_actions>' + "".join(reversed(actions)) + "</floor_actions></legislative_activity>"
            ).encode()


# The Clerk's wordings for each kind of line the log keeps, and lines it leaves out.
CLERK_DAY = _floor_day(
    "20251119",
    _floor_action(1, "20251119T09:00:00", "The House convened, starting a new legislative day.", code="H20100"),
    _floor_action(2, "20251119T10:01:00", 'Mr. Guest moved to suspend the rules and pass the bill, as amended. <a rel="bill" '
            'href="https://www.congress.gov/bill/119th-congress/house-bill/1327">H.R. 1327</a> &#8212; "<b>To '
            'direct ...</b>".', "H.R.  1327"),
    _floor_action(3, "20251119T10:30:00", "On motion to suspend the rules and pass the bill, as amended Agreed to by voice "
            "vote.", "H.R. 1327"),
    _floor_action(4, "20251119T11:00:00", "Ms. Vel\u00e1zquez moved to table the motion.", "H. Res. 893"),
    _floor_action(5, "20251119T11:10:00", "Mr. Scott, Austin moved that the House suspend the rules and pass the bill.",
            "H.R. 4058"),
    _floor_action(6, "20251119T18:00:00", "On motion to suspend the rules and pass the bill Agreed to by the Yeas and Nays: "
            '(2/3 required): 380 - 45 (<a rel="vote" href="https://clerk.house.gov/Votes/2025300">Roll no. 300</a>).',
            "H.R. 4058"),
    _floor_action(7, "20251119T18:30:00", "MOTION TO DISCHARGE COMMITTEE - Pursuant to clause 2 of Rule XV, Mr. Golden (ME) "
            "called up motion No. 3, to discharge the Committee on Rules from further consideration of H. Res. 432.",
            "H. Res. 432"),
    _floor_action(8, "20251119T18:40:00", "Table Motion to Discharge Agreed to by the Yeas and Nays: 213 - 211 (Roll no. "
            "301).", "H. Res. 432"),
    _floor_action(9, "20251119T19:00:00", "Pursuant to the provisions of H. Res. 873, Mr. Cole moved that the House agree "
            "to the Senate amendment to H.R. 5371.", "H.R. 5371"),
    _floor_action(10, "20251119T19:10:00", "On passage Passed by the Yeas and Nays: 237 - 179 (Roll no. 302).", "H.R. 1"),
    _floor_action(11, "2025-11-19 bad", "Mr. Mills moved to refer to Ethics.", "H. Res. 893"),
    _floor_action(12, "20251119T21:59:11", "Mr. Carter (GA) moved that the House do now adjourn."),
    _floor_action(13, "20251119T21:59:21", "On motion to adjourn Agreed to by voice vote."),
)
# Jan. 3, 2025: the 118th's last legislative day and the 119th's first in one file.
CLERK_SESSION_CHANGE_DAY = _floor_day(
    "20250103",
    _floor_action(1, "20250103T11:00:00", "The House convened, starting a new legislative day.", code="H20100"),
    _floor_action(2, "20250103T11:30:00", "Mr. Guest moved that the House do now adjourn."),
    _floor_action(3, "20250103T11:57:00", "On motion to adjourn Agreed to by the Yeas and Nays: 200 - 10 (Roll no. 500)."),
    _floor_action(4, "20250103T12:00:00", "The House convened, starting a new legislative day.", code="H20100"),
    _floor_action(5, "20250103T15:00:00", "Mr. Cole moved that the House do now adjourn."),
    _floor_action(6, "20250103T15:30:00", "On motion to adjourn Agreed to by the Yeas and Nays: 210 - 200 (Roll no. 3)."),
    congress="119:118",
)


@pytest.mark.parametrize("content, day", [(CLERK_DAY, dt.date(2025, 11, 19)),
                                          (CLERK_SESSION_CHANGE_DAY, dt.date(2025, 1, 3)),
                                          (floor_xml([MOTION_LINE, RESULT_LINE]), dt.date(2026, 12, 14))])
def test_the_check_reads_the_clerks_floor_proceedings_as_export_logs_them(content, day):
    from yan.export.movers import _order, merge_motions
    from yan.ingest.house_motions_backfill import mart_rows
    logged = merge_motions([], mart_rows(content, day))
    assert sorted(cda.clerk_motion_lines(day, content), key=_order) == logged
    assert len(logged) > 1


def test_the_check_reads_the_clerks_wordings_as_staging_does():
    from yan.stage import floor
    assert cda.CLERK_MOVER.pattern == floor._MOVER.pattern and cda.CLERK_MOVER.flags == floor._MOVER.flags
    assert cda.CLERK_MOTIONS == floor._MOTIONS
    assert cda.CLERK_ROLL_NUMBER.pattern == floor._ROLL_NUMBER.pattern
    assert cda.HOUSE_CONVENED == floor.HOUSE_CONVENED
    from yan.ingest.floor import HOUSE_DAY_URL
    assert cda.HOUSE_DAY_URL == HOUSE_DAY_URL


def test_the_clerks_floor_proceedings_for_another_day_are_refused():
    with pytest.raises(ValueError, match="isn't the floor proceedings for 2026-12-15"):
        cda.clerk_motion_lines(dt.date(2026, 12, 15), floor_xml([MOTION_LINE]))
    with pytest.raises(ValueError, match="declares entities"):
        cda.clerk_motion_lines(dt.date(2026, 12, 14), b'<!DOCTYPE x [<!ENTITY a "aaaa">]><x>&a;</x>')


def _new_motion_by(artifact, lines, motion_by=MOTION_BY):
    """The artifact's log with `lines` and h119-2-0324's motion_by; main has neither."""
    (artifact / "out" / "house_floor_motions.json").write_text(json.dumps({"lines": lines}))
    _write_vote_doc(artifact, motion_by=motion_by)


def test_a_new_motion_line_must_be_the_clerks(artifact, committed, official_files):
    files, fetched = official_files
    cda.COMMITTED_MOTIONS.write_text(json.dumps({"lines": []}))
    _new_motion_by(artifact, [MOTION_LINE, RESULT_LINE])
    files[HOUSE_324] = house_xml(legislators=legislator("C001103", "Carter (GA)") + legislator("G000591", "Guest"))
    files[FLOOR_1214] = floor_xml([MOTION_LINE, RESULT_LINE])
    assert cda.check(artifact, committed) == []
    assert fetched == [HOUSE_324, FLOOR_1214]
    # The Clerk's file names another mover: the log's line, and the motion_by that matches it, are forged.
    files[FLOOR_1214] = floor_xml([{**MOTION_LINE, "mover": "Guest"}, RESULT_LINE])
    assert cda.check(artifact, committed) == [
        "out/votes/h119-2-0324.json: motion_by: the motions log pairs this vote with a suspend motion by "
        "'Carter (GA)' on 2026-12-14, the Clerk's floor proceedings with a suspend motion by 'Guest' on 2026-12-14"]
    # Or no such motion at all, or a result line for another roll call.
    files[FLOOR_1214] = floor_xml([RESULT_LINE])
    assert cda.check(artifact, committed)[0].endswith("the Clerk's floor proceedings with no motion line")
    files[FLOOR_1214] = floor_xml([MOTION_LINE, {**RESULT_LINE, "vote_id": "h119-2-0325"}])
    assert cda.check(artifact, committed)[0].endswith("the Clerk's floor proceedings with no motion line")


def test_a_motion_line_taken_out_of_the_log_is_caught(artifact, committed, official_files):
    # Main logged two motions to suspend on the measure; the roll call decided the later one,
    # by Guest. Dropping it pairs the vote with Carter's, so the day is read again.
    files, fetched = official_files
    later = {**MOTION_LINE, "action_id": "22795", "time": "2026-12-14T22:00:00", "mover": "Guest"}
    earlier = {**MOTION_LINE, "action_id": "22790", "time": "2026-12-14T21:00:00"}
    voice = {**RESULT_LINE, "action_id": "22791", "time": "2026-12-14T21:30:00", "vote_id": None}
    cda.COMMITTED_MOTIONS.write_text(json.dumps({"lines": [earlier, later, RESULT_LINE]}))
    _new_motion_by(artifact, [earlier, RESULT_LINE])
    files[HOUSE_324] = house_xml(legislators=legislator("C001103", "Carter (GA)"))
    files[FLOOR_1214] = floor_xml([earlier, later, RESULT_LINE])
    assert cda.check(artifact, committed) == [
        "out/votes/h119-2-0324.json: motion_by: the motions log pairs this vote with a suspend motion by "
        "'Carter (GA)' on 2026-12-14, the Clerk's floor proceedings with a suspend motion by 'Guest' on 2026-12-14"]
    assert FLOOR_1214 in fetched
    # With the Clerk's lines, the earlier motion decided by voice vote, it passes.
    files[FLOOR_1214] = floor_xml([earlier, voice, {**later, "mover": "Carter (GA)"}, RESULT_LINE])
    _new_motion_by(artifact, [earlier, voice, {**later, "mover": "Carter (GA)"}, RESULT_LINE])
    assert cda.check(artifact, committed) == []


def test_floor_proceedings_that_cant_be_read_are_a_problem(artifact, committed, official_files):
    files, _ = official_files
    cda.COMMITTED_MOTIONS.unlink()  # none committed: every line is new
    _new_motion_by(artifact, [MOTION_LINE, RESULT_LINE])
    files[HOUSE_324] = house_xml(legislators=legislator("C001103", "Carter (GA)"))
    files[FLOOR_1214] = OSError("down")
    assert cda.check(artifact, committed) == [
        "house_floor_motions.json: official floor proceedings https://clerk.house.gov/floor/20261214.xml "
        "can't be read ('down')"]
    files[FLOOR_1214] = floor_xml([MOTION_LINE, RESULT_LINE], day="20261215")
    assert cda.check(artifact, committed)[0].endswith("(\"isn't the floor proceedings for 2026-12-14\")")


def test_only_the_days_that_decide_a_new_pairing_are_read():
    motion = {**MOTION_LINE, "day": "2026-12-10", "time": "2026-12-10T21:00:00"}
    claim = {"motion": motion, "result": RESULT_LINE}
    other_measure = {**MOTION_LINE, "action_id": "9", "day": "2026-12-11", "time": "2026-12-11T10:00:00",
                     "measure": "H.R. 2"}
    between = {**MOTION_LINE, "action_id": "8", "day": "2026-12-12", "time": "2026-12-12T10:00:00"}
    after = {**MOTION_LINE, "action_id": "7", "day": "2026-12-15", "time": "2026-12-15T10:00:00"}
    before = {**MOTION_LINE, "action_id": "6", "day": "2026-12-09", "time": "2026-12-09T10:00:00"}
    old = [motion, RESULT_LINE]
    # Unchanged from main's log: nothing to read.
    assert cda.motion_days_to_confirm({"v": claim}, old, old) == set()
    # A new result line: its day. A new line of another measure, or before the motion, changes nothing.
    assert cda.motion_days_to_confirm({"v": claim}, old + [other_measure, before], [motion]) == {"2026-12-14"}
    # A line of the motion's kind after the motion, added or dropped, is read, even after the
    # result: the artifact sets the result line's time.
    assert cda.motion_days_to_confirm({"v": claim}, old + [between], old) == {"2026-12-12"}
    assert cda.motion_days_to_confirm({"v": claim}, old, old + [between]) == {"2026-12-12"}
    assert cda.motion_days_to_confirm({"v": claim}, old, old + [after]) == {"2026-12-15"}
    # No main log to read: the motion's, the result's and every line after the motion.
    assert cda.motion_days_to_confirm({"v": claim}, old + [between, after], None) == {
        "2026-12-10", "2026-12-12", "2026-12-14", "2026-12-15"}


def test_a_motion_dropped_after_a_moved_result_line_is_caught(artifact, committed, official_files):
    # Main logged Carter's motion, then Guest's, which the roll call decided. The artifact drops
    # Guest's and moves the vote's result before it, where it pairs with Carter's, with a second
    # result line for the vote on a later day: the drop is outside the motion-to-result window.
    files, fetched = official_files
    carter = {**MOTION_LINE, "action_id": "22780", "day": "2026-12-10", "time": "2026-12-10T21:00:00"}
    guest = {**MOTION_LINE, "mover": "Guest"}
    moved = {**RESULT_LINE, "action_id": "22781", "day": "2026-12-11", "time": "2026-12-11T10:00:00"}
    second = {**RESULT_LINE, "action_id": "22799", "day": "2026-12-15", "time": "2026-12-15T10:00:00"}
    cda.COMMITTED_MOTIONS.write_text(json.dumps({"lines": [carter, guest, RESULT_LINE]}))
    _new_motion_by(artifact, [carter, moved, second], {**MOTION_BY, "day": "2026-12-10"})
    files[HOUSE_324] = house_xml(legislators=legislator("C001103", "Carter (GA)") + legislator("G000591", "Guest"))
    for day, lines in (("20261210", [carter]), ("20261211", []), ("20261214", [guest, RESULT_LINE]),
                       ("20261215", [])):
        files[f"https://clerk.house.gov/floor/{day}.xml"] = floor_xml(lines, day=day)
    assert cda.check(artifact, committed) == [
        "out/votes/h119-2-0324.json: motion_by: the motions log pairs this vote with a suspend motion by "
        "'Carter (GA)' on 2026-12-10, the Clerk's floor proceedings with a suspend motion by 'Guest' on 2026-12-14"]
    assert {FLOOR_1214, "https://clerk.house.gov/floor/20261215.xml"} <= set(fetched)


# Two Carters on the roll call: the motion line's bare "Carter" stood for one of them.
TWO_CARTERS = legislator("C001103", "Carter (GA)") + legislator("C001051", "Carter (TX)", "TX")
ROLL_323 = "https://clerk.house.gov/evs/2026/roll323.xml"
ROLL_322 = "https://clerk.house.gov/evs/2026/roll322.xml"


def _bare_carter(artifact, files, bioguide_id="C001103"):
    motion = {**MOTION_LINE, "mover": "Carter"}
    _new_motion_by(artifact, [motion, RESULT_LINE], {**MOTION_BY, "bioguide_id": bioguide_id})
    files[HOUSE_324] = house_xml(legislators=TWO_CARTERS)
    files[FLOOR_1214] = floor_xml([motion, RESULT_LINE])


def test_a_bare_surname_two_members_share_is_the_member_an_earlier_roll_call_lists_by_it(
        artifact, committed, official_files):
    files, fetched = official_files
    _bare_carter(artifact, files)
    # Roll call 323 came after the second Carter was sworn in; 322, before, lists the first as "Carter".
    files[ROLL_323] = house_xml(roll="323", legislators=TWO_CARTERS)
    files[ROLL_322] = house_xml(roll="322", legislators=legislator("C001103", "Carter"))
    assert cda.check(artifact, committed) == []
    assert fetched == [HOUSE_324, ROLL_323, ROLL_322, FLOOR_1214]
    # The other Carter, also listed with a suffix on the roll call, fails.
    _bare_carter(artifact, files, "C001051")
    assert cda.check(artifact, committed) == [
        "out/votes/h119-2-0324.json: motion_by: C001051 isn't the member official roll call h119-2-0322 lists "
        "as 'Carter', the motion line's mover"]


def test_a_bare_surname_is_looked_up_through_the_days_earlier_roll_calls(artifact, committed, official_files):
    # A series of votes after the swearing-in: the last plain "Carter" is several roll calls back.
    files, fetched = official_files
    _bare_carter(artifact, files)
    for roll in range(318, 324):
        files[f"https://clerk.house.gov/evs/2026/roll{roll}.xml"] = house_xml(roll=str(roll), legislators=TWO_CARTERS)
    files["https://clerk.house.gov/evs/2026/roll317.xml"] = house_xml(
        roll="317", legislators=legislator("C001103", "Carter"))
    assert cda.check(artifact, committed) == []
    assert len(fetched) == 9


def test_a_bare_surname_no_roll_call_that_day_settles_fails(artifact, committed, official_files, monkeypatch):
    # Export matches the name on the vote's date only: a plain "Carter" on an earlier day settles nothing.
    files, fetched = official_files
    _bare_carter(artifact, files)
    files[ROLL_323] = house_xml(roll="323", legislators=TWO_CARTERS)
    files[ROLL_322] = house_xml(roll="322", legislators=legislator("C001103", "Carter"), action_date="11-Dec-2026")
    assert cda.check(artifact, committed) == [
        "out/votes/h119-2-0324.json: motion_by: the official roll call lists more than one member as 'Carter' "
        "with a state suffix, and no earlier roll call on '14-Dec-2026' lists one by that name alone"]
    assert "https://clerk.house.gov/evs/2026/roll321.xml" not in fetched
    # A day with more earlier roll calls than the check reads fails too.
    monkeypatch.setattr(cda, "MAX_NAME_LOOKBACK", 1)
    assert cda.check(artifact, committed) == [
        "out/votes/h119-2-0324.json: motion_by: more than 1 roll calls on '14-Dec-2026' came before this one, "
        "more than the check reads to find whom 'Carter' stood for"]
    files[ROLL_323] = OSError("down")
    assert cda.check(artifact, committed) == [
        "out/votes/h119-2-0324.json: motion_by: official file https://clerk.house.gov/evs/2026/roll323.xml "
        "can't be read ('down')"]


def test_a_bare_surname_only_one_member_has_with_a_suffix_reads_no_earlier_roll_call(
        artifact, committed, official_files):
    files, fetched = official_files
    _bare_carter(artifact, files)
    files[HOUSE_324] = house_xml(legislators=legislator("C001103", "Carter (GA)") + legislator("S000001", "Smith"))
    assert cda.check(artifact, committed) == []
    assert fetched == [HOUSE_324, FLOOR_1214]


def test_an_official_file_is_fetched_once_per_run_and_a_failure_is_tried_again(monkeypatch):
    fetched = []
    answers = [OSError("down"), house_xml(legislators=legislator("C001103", "Carter (GA)"))]

    def fetch(url, deadline):
        fetched.append(url)
        answer = answers.pop(0)
        if isinstance(answer, Exception):
            raise answer
        return answer
    monkeypatch.setattr(cda, "fetch_official", fetch)
    monkeypatch.setattr(cda, "_official_roots", {})
    with pytest.raises(OSError):
        cda.official_root("h119-2-0324", 0)
    first = cda.official_root("h119-2-0324", 0)
    assert cda.official_root("h119-2-0324", 0) is first
    assert fetched == [HOUSE_324, HOUSE_324]


def test_a_vote_read_as_a_lookback_target_and_as_a_vote_to_check_is_fetched_once(
        artifact, committed, official_files):
    # h119-2-0324's bare "Carter" is looked up through the day's earlier roll calls, and
    # h119-2-0323, the first of them, is itself a vote whose motion_by is under check.
    files, fetched = official_files
    _bare_carter(artifact, files)
    earlier_motion = {**MOTION_LINE, "action_id": "22780", "time": "2026-12-14T20:00:00", "measure": "H.R. 99"}
    earlier_result = {**earlier_motion, "action_id": "22781", "time": "2026-12-14T20:30:00", "line": "result",
                      "mover": None, "vote_id": "h119-2-0323"}
    motion = {**MOTION_LINE, "mover": "Carter"}
    _new_motion_by(artifact, [earlier_motion, earlier_result, motion, RESULT_LINE])
    _write_vote_doc(artifact, "h119-2-0323", motion_by=MOTION_BY)
    files[FLOOR_1214] = floor_xml([earlier_motion, earlier_result, motion, RESULT_LINE])
    files[ROLL_323] = house_xml(roll="323", legislators=TWO_CARTERS)
    files[ROLL_322] = house_xml(roll="322", legislators=legislator("C001103", "Carter"))
    assert cda.check(artifact, committed) == []
    assert sorted(fetched) == sorted(set(fetched))
    assert fetched.count(ROLL_323) == 1
