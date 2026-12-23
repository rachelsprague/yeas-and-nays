import json
from pathlib import Path

import pytest

from yan.bot import run as bot
from yan.bot import state as bot_state
from yan.bot.format import (PostTooLong, closing_marks, format_post, party_break_line, party_line, tally_line,
                            vote_page_url)
from yan.bot.rules import decide, measure_label
from yan.config import SITE_URL

FIXTURES = Path(__file__).parent / "fixtures"
# Bot state for the kinds tracked by ID, before the bot first runs with their files.
UNSET = {"laws": None, "corrections": None, "notes": None}


@pytest.fixture(autouse=True)
def no_site_notes(tmp_path, monkeypatch):
    """Runs read the notes in tmp_path, none unless a test writes them, never the site's."""
    from yan.bot import notes as bot_notes

    monkeypatch.setattr(bot_notes, "NOTES_PATH", tmp_path / "notes.yml")


def house_vote(**overrides):
    vote = {
        "vote_id": "h119-2-0317", "chamber": "house", "congress": 119, "session": 2, "roll_number": 317,
        "vote_date": "2026-11-10", "vote_time_et": "2026-11-10T15:00:00",
        "question": "On Motion to Refer", "result": "Passed", "measure_number": "H RES 1655",
        "measure_title": "Impeaching Peter Brian Hegseth, Secretary of Defense, for high crimes and misdemeanors",
        "vote_title": None, "amendment_number": None,
        "yea_count": 211, "nay_count": 204, "present_count": 0, "not_voting_count": 0,
        "tie_breaker_by": None, "tie_breaker_vote": None,
        "source_url": "https://clerk.house.gov/Votes/2026317",
    }
    return {**vote, **overrides}


def senate_vote(**overrides):
    vote = {
        "vote_id": "s119-1-0015", "chamber": "senate", "congress": 119, "session": 1, "roll_number": 15,
        "vote_date": "2025-01-24", "vote_time_et": "2025-01-24T21:00:00",
        "question": "On the Nomination PN11-7", "result": "Nomination Confirmed", "measure_number": "PN11-7",
        "measure_title": "Peter Hegseth, of Tennessee, to be Secretary of Defense",
        "vote_title": "On the Nomination: Peter Hegseth", "amendment_number": None,
        "yea_count": 50, "nay_count": 50, "present_count": 0, "not_voting_count": 0,
        "tie_breaker_by": "Vice President of the United States", "tie_breaker_vote": "Yea",
        "source_url": "https://www.senate.gov/legislative/LIS/roll_call_votes/vote1191/vote_119_1_00015.htm",
    }
    return {**vote, **overrides}


def doc(vote, against=(), positions=None, party_totals=None):
    return {
        "vote": vote,
        "against_party_majority": [{"member_label": label} for label in against],
        "positions": positions or {"A000001": "Yea"},
        "party_totals": party_totals or {"R": {"yes": 1}, "D": {"no": 1}},
    }


# --- which votes get posted ----------------------------------------------

@pytest.mark.parametrize("vote, kind", [
    (house_vote(question="On Passage", measure_number="H R 153"), "passage"),
    (house_vote(question="On Agreeing to the Resolution", measure_number="H CON RES 14"), "passage"),
    (house_vote(question="On Motion to Suspend the Rules and Pass"), "passage"),
    (house_vote(question="Passage, Objections of the President To The Contrary Notwithstanding",
                measure_number="H R 1"), "veto_override"),
    (house_vote(), "disposing_motion"),
    (house_vote(question="On Motion to Table"), "disposing_motion"),
    (house_vote(question="On Agreeing to the Resolution", measure_number="H RES 100", result="Failed",
                measure_title="Expelling Member Name from the House of Representatives"), "expulsion"),
    (senate_vote(question="On the Resolution S.Res. 100", result="Resolution Agreed to", measure_number="S.Res. 100",
                 measure_title="A resolution expelling Member Name from the Senate"), "expulsion"),
    (house_vote(question="Election of the Speaker", result="Johnson (LA)", yea_count=None, measure_number=None,
                measure_title=None), "speaker_election"),
    (senate_vote(), "nomination"),
    (senate_vote(question="On the Cloture Motion PN373", result="Cloture Motion Agreed to"), "cloture"),
    (senate_vote(question="On Passage of the Bill H.R. 1", result="Bill Passed", measure_number="H.R. 1"),
     "passage"),
])
def test_posted(vote, kind):
    decision = decide(vote)
    assert decision.post and decision.kind == kind


@pytest.mark.parametrize("vote, reason", [
    (house_vote(question="On Agreeing to the Resolution", measure_title="Providing for consideration of the bill (H.R. 1)"),
     "rule"),
    (house_vote(question="On Motion to Recommit"), "procedural"),
    (house_vote(question="On Ordering the Previous Question"), "procedural"),
    (house_vote(question="On Agreeing to the Amendment"), "procedural"),
    (house_vote(question="On Motion to Adjourn"), "procedural"),
    (house_vote(question="On Motion to Suspend the Rules and Pass", result="Failed"), "did not pass"),
    (house_vote(question="On Agreeing to the Resolution", measure_number="H RES 189"), "simple resolution"),
    # An expulsion resolution that is tabled follows the disposing-motion rules, not the expulsion rule.
    (house_vote(question="On Motion to Table", result="Failed", measure_number="H RES 100",
                measure_title="Expelling Member Name from the House of Representatives"), "still pending"),
    (house_vote(question="Call of the House", result="Passed", yea_count=None), "not a yea/nay"),
    # Disposing-motion exception applies only when the motion ends consideration.
    (house_vote(question="On Motion to Table", result="Failed"), "still pending"),
    (house_vote(question="On Motion to Table the Motion to Discharge Committee"), "procedural"),
    (senate_vote(question="On the Motion to Table S.J.Res. 49", result="Motion to Table Agreed to",
                 vote_title="Motion to Table the Motion to Reconsider the Vote by which S.J.Res. 49"),
     "amendment, motion"),
    (senate_vote(question="On the Motion to Table S.Amdt. 4236 to H.R. 7148", result="Motion to Table Agreed to",
                 amendment_number="S.Amdt. 4236", vote_title="Motion to Table Lee Amdt. No. 4236"),
     "amendment, motion"),
    (senate_vote(question="On the Resolution S.Res. 1", result="Resolution Agreed to", measure_number="S.Res. 1"),
     "procedural"),
])
def test_skipped(vote, reason):
    decision = decide(vote)
    assert not decision.post
    assert reason in decision.reason


def test_house_measure_numbers_use_citation_form():
    assert measure_label(house_vote(measure_number="H RES 1655")) == "H.Res. 1655"
    assert measure_label(house_vote(measure_number="H J RES 117")) == "H.J.Res. 117"
    assert measure_label(house_vote(measure_number="H R 153")) == "H.R. 153"
    assert measure_label(senate_vote(measure_number="S.J.Res. 49")) == "S.J.Res. 49"


def test_measure_label_leaves_non_ascii_digits_unformatted():
    # Arabic-Indic "153": \d would match it, [0-9] does not.
    number = "H R \u0661\u0665\u0663"
    assert measure_label(house_vote(measure_number=number)) == number


# --- post formatting -----------------------------------------------------

def test_disposing_motion_post_matches_style_example():
    vote = house_vote(not_voting_count=18)
    totals = {"R": {"yes": 210, "no": 1, "not_voting": 7}, "D": {"no": 203, "not_voting": 11}, "I": {"yes": 1}}
    text = format_post(doc(vote, against=["Massie (R-KY-4)"], party_totals=totals), decide(vote))
    assert text == (
        'House agrees to motion to refer H.Res. 1655, "Impeaching Peter Brian Hegseth, '
        'Secretary of Defense, for high crimes and misdemeanors"\n'
        "211 Yea · 204 Nay · 18 Not Voting\n"
        "D 0–203 · I 1–0 · R 210–1\n"
        "Voted against party majority: Massie (R-KY-4)\n"
        "yeasandnaysdata.com/votes/119/house/2/317/"
    )


def test_nomination_post_with_tie_break():
    vote = senate_vote()
    totals = {"R": {"yes": 50, "no": 3}, "D": {"no": 45}, "I": {"no": 2}}
    against = ["Collins (R-ME)", "McConnell (R-KY)", "Murkowski (R-AK)"]
    text = format_post(doc(vote, against=against, party_totals=totals), decide(vote))
    assert text.splitlines() == [
        "Senate confirms Peter Hegseth as Secretary of Defense",
        "50 Yea · 50 Nay · Vice President voted Yea to break the tie",
        "D 0–45 · I 0–2 · R 50–3",
        "Voted against party majority: Collins (R-ME), McConnell (R-KY), Murkowski (R-AK)",
        "yeasandnaysdata.com/votes/119/senate/1/15/",
    ]


@pytest.mark.parametrize("vote_title, expected", [
    ("Motion to Invoke Cloture: Motion to Proceed to S. 5",
     "Senate invokes cloture on Motion to Proceed to S. 5"),
    ("Motion to Invoke Cloture on the Motion to Proceed to H.R. 2347",
     "Senate invokes cloture on Motion to Proceed to H.R. 2347"),
    ("Motion to Invoke Cloture on the Motion to Proceed: H.R. 7008",
     "Senate invokes cloture on Motion to Proceed to H.R. 7008"),
    ("Motion to Invoke Cloture: Motion to proceed to S. 1582",
     "Senate invokes cloture on Motion to Proceed to S. 1582"),
    ("Motion to Invoke Cloture Re: Amdt. No. 4308",
     "Senate invokes cloture on Amdt. No. 4308"),
    ("Upon Reconsideration, Motion to Invoke Cloture Re: Motion to Proceed to H.R. 7147",
     "Senate invokes cloture on Motion to Proceed to H.R. 7147, Upon Reconsideration"),
    ("Upon Reconsideration: Motion to Invoke Cloture on the Motion to Proceed to H.R. 5371",
     "Senate invokes cloture on Motion to Proceed to H.R. 5371, Upon Reconsideration"),
    ("Motion to Invoke Cloture: Motion to Proceed to S. 3012, Upon Reconsideration",
     "Senate invokes cloture on Motion to Proceed to S. 3012, Upon Reconsideration"),
    ("Upon reconsideration, Motion to invoke cloture on the Motion to Proceed to H.R. 1",
     "Senate invokes cloture on Motion to Proceed to H.R. 1, Upon Reconsideration"),
    ("Motion to Invoke Cloture: Todd Blanche to be Attorney General",
     "Senate invokes cloture on Todd Blanche to be Attorney General"),
])
def test_cloture_headline_uses_one_form(vote_title, expected):
    vote = senate_vote(question="On the Cloture Motion", result="Cloture Motion Agreed to",
                       vote_title=vote_title, tie_breaker_by=None, tie_breaker_vote=None)
    assert format_post(doc(vote), decide(vote)).splitlines()[0] == expected


@pytest.mark.parametrize("measure_title, expected", [
    ("  An Act  ", 'House passes H.R. 1, "An Act"'),
    ("   ", "House passes H.R. 1"),
    ("", "House passes H.R. 1"),
    (None, "House passes H.R. 1"),
])
def test_passage_headline_trims_title_and_cites_measure_alone_without_one(measure_title, expected):
    vote = house_vote(question="On Passage", measure_number="H R 1", measure_title=measure_title)
    assert format_post(doc(vote), decide(vote)).splitlines()[0] == expected


def test_cloture_headline_falls_back_to_measure_title_when_vote_title_is_blank():
    vote = senate_vote(question="On the Cloture Motion", result="Cloture Motion Agreed to", vote_title="   ",
                       measure_title=" Peter Hegseth, of Tennessee, to be Secretary of Defense ",
                       tie_breaker_by=None, tie_breaker_vote=None)
    assert format_post(doc(vote), decide(vote)).splitlines()[0] == (
        "Senate invokes cloture on Peter Hegseth, of Tennessee, to be Secretary of Defense")


def test_cloture_headline_trims_a_padded_vote_title():
    vote = senate_vote(question="On the Cloture Motion", result="Cloture Motion Agreed to",
                       vote_title="  Motion to Invoke Cloture: Motion to Proceed to S. 5  ",
                       tie_breaker_by=None, tie_breaker_vote=None)
    assert format_post(doc(vote), decide(vote)).splitlines()[0] == (
        "Senate invokes cloture on Motion to Proceed to S. 5")


def test_nomination_headline_trims_a_padded_title():
    vote = senate_vote(measure_title="  Peter Hegseth, of Tennessee, to be Secretary of Defense  ")
    assert format_post(doc(vote), decide(vote)).splitlines()[0] == (
        "Senate confirms Peter Hegseth as Secretary of Defense")


@pytest.mark.parametrize("measure_title", ["", "   ", None])
def test_nomination_headline_cites_the_number_without_a_title(measure_title):
    vote = senate_vote(measure_title=measure_title, measure_number=" PN11-7 ")
    assert format_post(doc(vote), decide(vote)).splitlines()[0] == "Senate confirms PN11-7"


def test_cloture_headline_cites_the_measure_without_a_title():
    vote = senate_vote(question="On the Cloture Motion", result="Cloture Motion Agreed to", vote_title=" ",
                       measure_title=None, measure_number="PN11-7", tie_breaker_by=None, tie_breaker_vote=None)
    assert format_post(doc(vote), decide(vote)).splitlines()[0] == "Senate invokes cloture on PN11-7"


@pytest.mark.parametrize("vote", [
    senate_vote(measure_title="  ", measure_number=None),
    senate_vote(measure_title=None, measure_number="  ", vote_title="On the Nomination: Peter Hegseth"),
    senate_vote(question="On the Cloture Motion", result="Cloture Motion Agreed to",
                vote_title=None, measure_title=" ", measure_number=None),
    senate_vote(question="On the Cloture Motion", result="Cloture Motion Agreed to",
                vote_title="Motion to Invoke Cloture: ", measure_title=None, measure_number=None),
    senate_vote(question="On the Cloture Motion", result="Cloture Motion Agreed to",
                vote_title="Upon Reconsideration, Motion to Invoke Cloture:", measure_title=None, measure_number=None),
])
def test_nomination_or_cloture_with_nothing_to_cite_is_skipped(vote):
    decision = decide(vote)
    assert not decision.post
    assert decision.reason.endswith("to cite")


def test_no_party_break_line_when_nobody_broke():
    vote = senate_vote(tie_breaker_by=None, tie_breaker_vote=None, yea_count=51, nay_count=49)
    assert "Voted against" not in format_post(doc(vote), decide(vote))


def test_tally_uses_recorded_terms_and_only_nonzero_present_and_not_voting():
    vote = house_vote(present_count=1, not_voting_count=0)
    assert tally_line(vote, {"A": "Aye", "B": "No"}) == "211 Aye · 204 No · 1 Present"
    assert tally_line(house_vote(not_voting_count=18), {"A": "Yea"}) == "211 Yea · 204 Nay · 18 Not Voting"


def test_party_line_shows_d_and_r_always_and_i_only_when_an_independent_voted():
    assert party_line({"R": {"yes": 211, "not_voting": 7}, "D": {"yes": 83, "no": 128}}) == "D 83–128 · R 211–0"
    assert party_line({"R": {"yes": 1}, "D": {"no": 1}, "I": {"not_voting": 1}}) == "D 0–1 · R 1–0"
    assert party_line({"R": {"yes": 1}, "D": {"no": 1}, "I": {"no": 2}}) == "D 0–1 · I 0–2 · R 1–0"
    assert party_line({}) == "D 0–0 · R 0–0"


def test_party_break_names_only_when_one_to_five_members():
    labels = [f"M{i} (R-TX-{i})" for i in range(1, 7)]
    assert party_break_line([]) is None
    assert party_break_line(labels[:5]) == (
        "Voted against party majority: M1 (R-TX-1), M2 (R-TX-2), M3 (R-TX-3), M4 (R-TX-4), M5 (R-TX-5)"
    )
    assert party_break_line(labels) is None


def test_more_than_five_against_majority_omits_names_line():
    vote = house_vote(question="On Passage", measure_number="H R 1013", measure_title="An Act")
    totals = {"R": {"yes": 211}, "D": {"yes": 83, "no": 128}, "I": {"yes": 1}}
    text = format_post(doc(vote, against=[f"M{i} (D-CA-{i})" for i in range(83)], party_totals=totals),
                       decide(vote))
    assert "Voted against" not in text
    assert text.splitlines()[2] == "D 83–128 · I 1–0 · R 211–0"


def test_long_post_truncates_title_and_keeps_every_other_line():
    vote = house_vote(question="On Passage", measure_number="H R 1", measure_title="An Act " + "word " * 80)
    labels = [f"Member{i} (D-CA-{i})" for i in range(1, 6)]
    text = format_post(doc(vote, against=labels), decide(vote))
    lines = text.splitlines()
    assert len(text) <= 300
    assert lines[0].endswith('…"')
    assert lines[1:] == [
        "211 Yea · 204 Nay",
        "D 0–1 · R 1–0",
        "Voted against party majority: " + ", ".join(labels),
        "yeasandnaysdata.com/votes/119/house/2/317/",
    ]


def test_truncation_cuts_at_a_word_boundary():
    vote = house_vote(question="On Passage", measure_number="H R 1",
                      measure_title="An Act " + "Housing " * 40)
    labels = [f"Member{i} (D-CA-{i})" for i in range(1, 6)]
    headline = format_post(doc(vote, against=labels), decide(vote)).splitlines()[0]
    assert headline.endswith(' Housing…"')


def test_post_that_cannot_fit_raises_instead_of_running_long():
    vote = house_vote(question="On Passage", measure_number="H R 1", measure_title="Word " * 30)
    with pytest.raises(PostTooLong):
        format_post(doc(vote), decide(vote), max_length=41)
    vote = house_vote(question="On Passage", measure_number="H R 1", measure_title="Word Word")
    with pytest.raises(PostTooLong):
        format_post(doc(vote), decide(vote), max_length=60)


def test_one_very_long_word_is_cut_rather_than_rejected():
    vote = house_vote(question="On Passage", measure_number="H R 1", measure_title="A " + "x" * 400)
    text = format_post(doc(vote), decide(vote))
    assert len(text) <= 300 and text.splitlines()[0].endswith('x…"')


def test_cut_just_before_a_comma_keeps_the_whole_word():
    vote = house_vote(question="On Passage", measure_number="H R 1",
                      measure_title="Motion to Proceed to H.R. 5371, and a long tail " + "y" * 300)
    full = format_post(doc(vote), decide(vote), max_length=1000)
    cut_at_comma = len(full) - len(" and a long tail " + "y" * 300) - 1 + len("…")
    headline = format_post(doc(vote), decide(vote), max_length=cut_at_comma).splitlines()[0]
    assert headline.endswith('H.R. 5371…"')


def cut_after(vote, prefix, tail):
    """Headline of `vote` when the post is just long enough to keep `prefix`
    of a title `prefix + tail`, cut mid-word in the word that follows."""
    full = format_post(doc(vote), decide(vote), max_length=1000)
    max_length = len(full) - len(tail) + len("…") + 2
    return format_post(doc(vote), decide(vote), max_length=max_length).splitlines()[0]


def test_cut_drops_a_trailing_small_word():
    prefix, tail = "An Act relating to the Secretary of", " Defense and a long tail " + "y" * 300
    vote = house_vote(question="On Passage", measure_number="H R 1", measure_title=prefix + tail)
    assert cut_after(vote, prefix, tail).endswith(' Secretary…"')


def test_cut_drops_several_trailing_small_words():
    prefix, tail = "An Act to provide funds to the", " States and a long tail " + "y" * 300
    vote = house_vote(question="On Passage", measure_number="H R 1", measure_title=prefix + tail)
    assert cut_after(vote, prefix, tail).endswith(' funds…"')


def test_cut_drops_other_trailing_small_words():
    for word in ("a", "in", "on", "by", "with", "or"):
        prefix, tail = f"An Act to provide funds for the States {word}", " Defense and a long tail " + "y" * 300
        vote = house_vote(question="On Passage", measure_number="H R 1", measure_title=prefix + tail)
        assert cut_after(vote, prefix, tail).endswith(' States…"'), word


def test_expulsion_headline_names_the_resolution_and_result():
    vote = house_vote(question="On Agreeing to the Resolution", measure_number="H RES 100", result="Failed",
                      measure_title="Expelling Member Name from the House of Representatives")
    assert format_post(doc(vote), decide(vote)).splitlines()[0] == (
        'House rejects H.Res. 100, "Expelling Member Name from the House of Representatives"')
    vote = {**vote, "result": "Agreed to"}
    assert format_post(doc(vote), decide(vote)).splitlines()[0].startswith("House agrees to H.Res. 100,")


@pytest.mark.parametrize("prefix", [
    "Medicare Hospital Insurance Part A",
    "Offices of the Federal Courts in Portland, OR",
    "Offices of the Federal Courts in Indianapolis, IN",
])
def test_cut_keeps_a_capital_a_and_state_abbreviations(prefix):
    tail = " Defense and a long tail " + "y" * 300
    vote = house_vote(question="On Passage", measure_number="H R 1", measure_title=prefix + tail)
    assert cut_after(vote, prefix, tail).endswith(prefix.rsplit(" ", 1)[1] + '…"')


def test_small_word_stays_when_dropping_it_leaves_too_little_title():
    prefix, tail = "Housing Supply Act Of", " Housing and a long tail " + "y" * 300
    vote = house_vote(question="On Passage", measure_number="H R 1", measure_title=prefix + tail)
    assert cut_after(vote, prefix, tail).endswith(' Act Of…"')


def cut_at(vote, prefix, tail):
    """Headline of `vote` when the post is just long enough to keep exactly
    `prefix` of a title `prefix + tail` before the ellipsis."""
    full = format_post(doc(vote), decide(vote), max_length=1000)
    max_length = len(full) - len(tail) + len("…")
    text = format_post(doc(vote), decide(vote), max_length=max_length)
    assert len(text) <= max_length
    return text.splitlines()[0]


@pytest.mark.parametrize("prefix, tail, ending", [
    ("Should the Senate concur in the amendment", "? And a long tail ", ' the amendment…"'),
    # Closing the parenthesis takes one more character, so the cut moves back a word.
    ("An Act to amend title 5 (the Housing Act", ") and a long tail ", ' (the Housing…)"'),
    ("An Act relating to benefits for veterans", "’ survivors and a long tail ", ' for veterans…"'),
    # A period mostly ends an abbreviation, so the abbreviated word goes too.
    ("An Act to amend the provisions of H.R", ". 5371 and a long tail ", ' provisions…"'),
    ("An Act relating to Section 5 of the U.S", ". Code and a long tail ", ' Section 5…"'),
    ("To name the post office in Saint Louis and St", ". Louis County and a long tail ", ' Saint Louis…"'),
])
def test_cut_just_before_closing_punctuation_keeps_the_whole_word(prefix, tail, ending):
    tail += "y" * 300
    vote = house_vote(question="On Passage", measure_number="H R 1", measure_title=prefix + tail)
    assert cut_at(vote, prefix, tail).endswith(ending)


def test_cut_inside_a_curly_quoted_name_closes_the_quote():
    prefix, tail = "Disapproving the rule relating to “California State Non", "road Standards” " + "y" * 300
    vote = house_vote(question="On Passage", measure_number="H J RES 1", measure_title=prefix + tail)
    assert cut_at(vote, prefix, tail).endswith(' “California State…”"')


def test_closing_quote_that_does_not_fit_takes_a_shorter_cut():
    # The cut falls exactly at a word end, with no room left for the quote.
    prefix, tail = "Disapproving the rule relating to “California State", " Nonroad Standards” " + "y" * 300
    vote = house_vote(question="On Passage", measure_number="H J RES 1", measure_title=prefix + tail)
    assert cut_at(vote, prefix, tail).endswith(' “California…”"')


@pytest.mark.parametrize("prefix, tail, ending", [
    ("An Act to amend title 5 (the Housing Supp", "ly Act) and ", ' (the Housing…)"'),
    ('Disapproving the rule relating to "California State Non', 'road Standards" ', ' "California State…""'),
    ("An Act to amend title 5 (the “Fair Housing Non", "road Act”) and ", ' (the “Fair Housing…”)"'),
    ("Disapproving the rule relating to ‘California State Non", "road Standards’ ", ' ‘California State…’"'),
])
def test_cut_inside_parentheses_or_quotes_closes_them(prefix, tail, ending):
    tail += "y" * 300
    vote = house_vote(question="On Passage", measure_number="H R 1", measure_title=prefix + tail)
    assert cut_at(vote, prefix, tail).endswith(ending)


@pytest.mark.parametrize("text, marks", [
    ("no marks at all", ""),
    ("closed (marks) and “quotes” and ‘single’ and \"straight\"", ""),
    # Nested marks close innermost first.
    ("(the “Fair ‘Housing", "’”)"),
    ('(a "b', '")'),
    # A closing mark closes the open mark it matches, even past an inner one.
    ("“a (b ” c", ")"),
    ('"a (b " c', ")"),
    ("(a “b ) c", "”"),
    # A stray closing mark is ignored.
    ("1) foo", ""),
    ("“a ’ b) c", "”"),
    # An apostrophe between letters or digits doesn't close a single quote.
    ("the ‘Children’s Act", "’"),
    ("the ‘Children’s Act’ and", ""),
    ("the ‘1990’s Act", "’"),
    # Senate titles quote a short title with doubled marks.
    ("to ‘‘THE ONE, BIG", "’’"),
    ("to ‘‘THE ONE’’ and", ""),
    # One after a plural closes it, as a closing quote would.
    ("the ‘Veterans’ benefits", ""),
])
def test_closing_marks(text, marks):
    assert closing_marks(text) == marks


@pytest.mark.parametrize("prefix, tail, ending", [
    ("An Act to amend the provisions of H.R.", " 5371 and a long tail ", ' provisions…"'),
    # An abbreviation that ends a word cut leaves its period too.
    ("To name the post office in Saint Louis and St. Lou", "is County and a long tail ", ' Saint Louis…"'),
    # Dropping a small word can bare an abbreviation, which goes too.
    ("A bill to amend title 5, U.S.C. and", " so on and a long tail ", ' title 5…"'),
    # A period that ends a sentence goes the same way.
    ("To amend the Internal Revenue Code of 1986.", " And a long tail ", ' Revenue Code…"'),
])
def test_cut_just_after_a_period_drops_the_abbreviated_word(prefix, tail, ending):
    tail += "y" * 300
    vote = house_vote(question="On Passage", measure_number="H R 1", measure_title=prefix + tail)
    assert cut_at(vote, prefix, tail).endswith(ending)


def test_cut_exactly_after_a_small_word_drops_it():
    prefix, tail = "An Act relating to the Secretary of", " Defense and a long tail " + "y" * 300
    vote = house_vote(question="On Passage", measure_number="H R 1", measure_title=prefix + tail)
    assert cut_at(vote, prefix, tail).endswith(' Secretary…"')


def test_small_word_after_a_quote_mark_is_dropped():
    prefix, tail = 'To designate the facility as "The', ' Liberty Building" and a long tail ' + "y" * 300
    vote = house_vote(question="On Passage", measure_number="H R 1", measure_title=prefix + tail)
    assert cut_at(vote, prefix, tail).endswith(' facility as…"')


def test_mid_word_cut_too_short_to_move_back_keeps_a_small_word_start():
    # Moving back to "Housing Supply Act" leaves too little title, so the cut
    # stays inside "forestry", and its "for" is not a small word to drop.
    prefix, tail = "Housing Supply Act for", "estry and a long tail " + "y" * 300
    vote = house_vote(question="On Passage", measure_number="H R 1", measure_title=prefix + tail)
    assert cut_at(vote, prefix, tail).endswith(' Act for…"')


def test_reconsideration_is_dropped_before_the_title_is_cut():
    vote = senate_vote(question="On the Cloture Motion", result="Cloture Motion Rejected",
                       vote_title="Upon Reconsideration, Motion to Invoke Cloture on the Motion to Proceed to H.R. 5371",
                       tie_breaker_by=None, tie_breaker_vote=None)
    labels = [f"Member{i} (D-CA)" for i in range(1, 6)]
    full = format_post(doc(vote, against=labels), decide(vote), max_length=1000)
    text = format_post(doc(vote, against=labels), decide(vote), max_length=len(full) - 1)
    assert text.splitlines()[0] == "Senate fails to invoke cloture on Motion to Proceed to H.R. 5371"


# --- election of the Speaker ---------------------------------------------

def speaker_doc(result, votes_by_party, label=None, present=0, not_voting=0, congress=119, roll=2):
    vote = house_vote(vote_id=f"h{congress}-1-{roll:04}", congress=congress, session=1, roll_number=roll,
                      question="Election of the Speaker", result=result, measure_number=None, measure_title=None,
                      yea_count=None, nay_count=None, present_count=None, not_voting_count=None)
    totals = {party: {"other": sum(votes.values())} for party, votes in votes_by_party.items()}
    totals.setdefault("R", {}).update(present=present, not_voting=not_voting)
    return {**doc(vote, party_totals=totals),
            "speaker_election": {"result_label": label, "votes_by_party": votes_by_party}}


def speaker_post(ballot, **kwargs):
    return format_post(ballot, decide(ballot["vote"]), **kwargs)


# House roll call 2, Jan. 3, 2023.
NO_MAJORITY = speaker_doc("Jeffries", {
    "R": {"McCarthy": 203, "Zeldin": 1, "Biggs": 10, "Jordan": 6, "Donalds": 1, "Banks": 1},
    "D": {"Jeffries": 212},
}, label="Jeffries (D-NY-8)", congress=118)


def test_speaker_post_names_the_member_elected():
    ballot = speaker_doc("Johnson (LA)", {"R": {"Emmer": 1, "Johnson (LA)": 218}, "D": {"Jeffries": 215}},
                         label="Johnson (R-LA-4)")
    assert speaker_post(ballot) == (
        "House elects Johnson (R-LA-4) as Speaker\n"
        "Johnson (LA) 218 · Jeffries 215 · Emmer 1\n"
        "D Jeffries 215\n"
        "R Johnson (LA) 218 · Emmer 1\n"
        "yeasandnaysdata.com/votes/119/house/1/2/"
    )


def test_speaker_ballot_without_a_majority_names_no_winner():
    # The Clerk records "Jeffries", the most votes, as the result though no one was elected.
    assert speaker_post(NO_MAJORITY) == (
        "House ballot for Speaker: no candidate receives a majority\n"
        "Jeffries 212 · McCarthy 203 · Biggs 10 · Jordan 6 · Banks 1 · Donalds 1 · Zeldin 1\n"
        "D Jeffries 212\n"
        "R McCarthy 203 · Biggs 10 · Jordan 6 · Banks 1 · Donalds 1 · Zeldin 1\n"
        "yeasandnaysdata.com/votes/118/house/1/2/"
    )


def test_speaker_majority_leaves_out_present_votes():
    # House roll call 20, Jan. 7, 2023: 216 of the 428 votes for a person, with 6 Present.
    lines = speaker_post(speaker_doc("McCarthy", {"D": {"Jeffries": 212}, "R": {"McCarthy": 216}},
                                     label="McCarthy (R-CA-20)", present=6)).splitlines()
    assert lines[0] == "House elects McCarthy (R-CA-20) as Speaker"
    assert lines[1] == "McCarthy 216 · Jeffries 212 · 6 Present"


def test_exactly_half_the_votes_elects_no_one():
    lines = speaker_post(speaker_doc("One", {"D": {"Two": 215}, "R": {"One": 215}}, not_voting=3)).splitlines()
    assert lines[0] == "House ballot for Speaker: no candidate receives a majority"
    assert lines[1] == "One 215 · Two 215 · 3 Not Voting"


def test_speaker_post_uses_the_clerks_name_without_a_member_and_shows_independents():
    lines = speaker_post(speaker_doc("One", {"R": {"One": 220}, "I": {"Two": 1}, "D": {"Two": 210}})).splitlines()
    assert lines[0] == "House elects One as Speaker"
    assert lines[2:5] == ["D Two 210", "I Two 1", "R One 220"]


def test_long_speaker_post_drops_the_party_lines_and_keeps_the_tally():
    full = speaker_post(NO_MAJORITY)
    lines = full.splitlines()
    assert speaker_post(NO_MAJORITY, max_length=len(full) - 1).splitlines() == [*lines[:2], lines[-1]]
    with pytest.raises(PostTooLong):
        speaker_post(NO_MAJORITY, max_length=100)


@pytest.mark.parametrize("ballot", [
    {**NO_MAJORITY, "speaker_election": None},
    {**NO_MAJORITY, "speaker_election": {"result_label": None, "votes_by_party": {}}},
    {**NO_MAJORITY, "vote": {**NO_MAJORITY["vote"], "result": "McCarthy"}},  # not the most votes
])
def test_speaker_ballot_without_a_clear_tally_is_not_posted(ballot, tmp_path):
    (tmp_path / "votes").mkdir()
    (tmp_path / "votes" / "h118-1-0002.json").write_text(json.dumps(ballot))
    decision, text = bot.render("h118-1-0002", tmp_path)
    assert not decision.post and text is None
    assert "no clear tally" in decision.reason


# --- state: nothing double-posts ----------------------------------------

def test_vote_order_crosses_sessions():
    assert bot_state.is_new("h119-2-0001", "h119-1-0362")
    assert not bot_state.is_new("h119-1-0362", "h119-1-0362")
    assert bot_state.is_new("h119-1-0001", None)


@pytest.fixture
def out_dir(tmp_path):
    votes = [
        house_vote(vote_id="h119-2-0316", roll_number=316, vote_date="2026-11-09", vote_time_et="2026-11-09T18:00:00"),
        house_vote(),
        senate_vote(vote_id="s119-2-0257", session=2, roll_number=257, vote_date="2026-11-09",
                    vote_time_et="2026-11-09T17:00:00"),
    ]
    (tmp_path / "votes").mkdir()
    (tmp_path / "votes.json").write_text(json.dumps({"votes": votes}))
    for v in votes:
        (tmp_path / "votes" / f"{v['vote_id']}.json").write_text(json.dumps(doc(v)))
    return tmp_path


def test_init_marks_latest_vote_per_chamber_and_nothing_is_pending(out_dir, tmp_path):
    state_path = tmp_path / "state.json"
    assert bot.init(state_path, out_dir) == {"house": "h119-2-0317", "senate": "s119-2-0257", **UNSET}
    assert bot.pending(bot_state.load(state_path), out_dir) == []


def test_pending_returns_only_votes_after_state_in_order(out_dir):
    pending = bot.pending({"house": "h119-2-0316", "senate": "s119-2-0257"}, out_dir)
    assert [v["vote_id"] for v in pending] == ["h119-2-0317"]


def test_run_without_state_refuses_rather_than_queueing_everything(out_dir, tmp_path):
    with pytest.raises(SystemExit, match="yan bot init"):
        bot.run(tmp_path / "missing.json", out_dir)


def test_dry_run_does_not_advance_state(out_dir, tmp_path, capsys):
    state_path = tmp_path / "state.json"
    bot_state.save({"house": "h119-2-0316", "senate": "s119-2-0257"}, state_path)
    before = state_path.read_text()
    bot.run(state_path, out_dir)
    assert "h119-2-0317" in capsys.readouterr().out
    assert state_path.read_text() == before


# --- publishing (fake publisher; nothing leaves the test) ----------------

class FakePublisher:
    def __init__(self, already=(), headlines=(), vote_posts=None, texts=()):
        self.posts = []
        self.cards = []
        self.replies = []
        self.already = set(already)
        self.headlines = set(headlines)
        self.vote_posts = vote_posts or {}  # link line -> (uri, cid) of the vote's post
        self.texts = set(texts)

    def recent_links(self):
        return self.already

    def recent_headlines(self):
        return self.headlines

    def recent_texts(self):
        return self.texts

    def find_vote_post(self, links):
        return next((ref for link, ref in self.vote_posts.items() if link in links), None)

    def post(self, text, url, card=None):
        self.posts.append((text, url))
        self.cards.append(card)

    def reply(self, text, url, parent):
        self.replies.append((text, url, parent))


def publish_run(out_dir, state_path, publisher, today="2026-11-11", sleeps=None, page_live=lambda url: True,
                page_missing=lambda url: False, link_card=lambda url: None, page_shows=lambda url, text: True):
    bot.run(state_path, out_dir, publish=True, publisher=publisher,
            sleep=(sleeps.append if sleeps is not None else lambda s: None),
            today=__import__("datetime").date.fromisoformat(today), page_live=page_live,
            page_missing=page_missing, link_card=link_card, page_shows=page_shows)


def test_publish_posts_in_order_and_advances_state(out_dir, tmp_path):
    state_path = tmp_path / "state.json"
    bot_state.save({"house": "h119-2-0300", "senate": "s119-2-0200"}, state_path)
    publisher, sleeps = FakePublisher(), []
    publish_run(out_dir, state_path, publisher, sleeps=sleeps)

    assert [url for _, url in publisher.posts] == [
        "https://yeasandnaysdata.com/votes/119/senate/2/257/",
        "https://yeasandnaysdata.com/votes/119/house/2/316/",
        "https://yeasandnaysdata.com/votes/119/house/2/317/",
    ]
    assert sleeps == [bot.POST_INTERVAL_SECONDS] * 2  # between posts, not before the first
    assert bot_state.load(state_path) == {"house": "h119-2-0317", "senate": "s119-2-0257", **UNSET}

    # A second run has nothing left to post.
    again = FakePublisher()
    publish_run(out_dir, state_path, again)
    assert again.posts == []


def test_publish_posts_a_speaker_ballot_and_advances_state(out_dir, tmp_path):
    ballot = speaker_doc("One", {"D": {"Two": 210}, "R": {"One": 220}}, label="One (R-TX-1)", roll=318)
    vote = ballot["vote"]
    votes = json.loads((out_dir / "votes.json").read_text())["votes"]
    vote.update(vote_id="h119-2-0318", session=2, vote_time_et="2026-11-10T16:00:00")
    (out_dir / "votes.json").write_text(json.dumps({"votes": [*votes, vote]}))
    (out_dir / "votes" / "h119-2-0318.json").write_text(json.dumps(ballot))
    state_path = tmp_path / "state.json"
    bot_state.save({"house": "h119-2-0317", "senate": "s119-2-0257"}, state_path)
    publisher = FakePublisher()
    publish_run(out_dir, state_path, publisher)

    [(text, url)] = publisher.posts
    assert text.startswith("House elects One (R-TX-1) as Speaker\nOne 220 · Two 210\n")
    assert url == "https://yeasandnaysdata.com/votes/119/house/2/318/"
    assert bot_state.load(state_path)["house"] == "h119-2-0318"


def test_publish_skips_votes_already_on_bluesky_but_advances_state(out_dir, tmp_path):
    state_path = tmp_path / "state.json"
    bot_state.save({"house": "h119-2-0316", "senate": "s119-2-0257"}, state_path)
    publisher = FakePublisher(already={"yeasandnaysdata.com/votes/119/house/2/317/"})
    publish_run(out_dir, state_path, publisher)
    assert publisher.posts == []
    assert bot_state.load(state_path)["house"] == "h119-2-0317"


def test_publish_does_not_repost_when_state_was_lost_after_posting(out_dir, tmp_path, monkeypatch):
    """The pipeline's `commit` job can fail after the bot posts, so the saved
    state is behind the account. The next run reads the account's own feed
    (through the real publisher, on a fake client) and posts nothing twice."""
    from types import SimpleNamespace

    from yan.bot.publish import BlueskyPublisher

    class AccountClient:
        """Keeps what is posted and serves it back as the author feed."""

        def __init__(self):
            self.texts = []

        def login(self, handle, password):
            pass

        def send_post(self, builder, langs, **extra):
            self.texts.append(builder.build_text())

        def get_author_feed(self, actor, limit):
            newest_first = reversed(self.texts[-limit:])
            return SimpleNamespace(feed=[SimpleNamespace(post=SimpleNamespace(record=SimpleNamespace(text=t)))
                                         for t in newest_first])

    monkeypatch.setenv("BLUESKY_HANDLE", "example.test")
    monkeypatch.setenv("BLUESKY_APP_PASSWORD", "x")
    account = AccountClient()
    state_path = tmp_path / "state.json"
    started = {"house": "h119-2-0300", "senate": "s119-2-0200"}
    bot_state.save(started, state_path)

    publish_run(out_dir, state_path, BlueskyPublisher(client=account))
    assert len(account.texts) == 3

    # The run's state never reached the repo: the next run starts from the old one.
    bot_state.save(started, state_path)
    publish_run(out_dir, state_path, BlueskyPublisher(client=account))

    assert len(account.texts) == 3
    assert bot_state.load(state_path) == {"house": "h119-2-0317", "senate": "s119-2-0257", **UNSET}


def test_publish_recognizes_earlier_posts_that_linked_the_official_record(out_dir, tmp_path):
    state_path = tmp_path / "state.json"
    bot_state.save({"house": "h119-2-0316", "senate": "s119-2-0257"}, state_path)
    publisher = FakePublisher(already={"clerk.house.gov/Votes/2026317"})
    publish_run(out_dir, state_path, publisher)
    assert publisher.posts == []
    assert bot_state.load(state_path)["house"] == "h119-2-0317"


def test_publish_waits_for_a_vote_page_that_is_not_live_and_keeps_order(out_dir, tmp_path, capsys):
    state_path = tmp_path / "state.json"
    bot_state.save({"house": "h119-2-0300", "senate": "s119-2-0200"}, state_path)
    publisher, checked = FakePublisher(), []

    def page_live(url):
        checked.append(url)
        return "/house/" not in url

    publish_run(out_dir, state_path, publisher, page_live=page_live)

    # The senate vote posts; the House pages aren't deployed yet, so
    # h119-2-0316 and the vote after it wait.
    assert [url for _, url in publisher.posts] == ["https://yeasandnaysdata.com/votes/119/senate/2/257/"]
    assert checked[-2:] == [
        "https://yeasandnaysdata.com/votes/119/house/2/316/",
        "https://yeasandnaysdata.com/votes/119/house/2/317/",
    ]
    assert bot_state.load(state_path) == {"house": "h119-2-0300", "senate": "s119-2-0257", **UNSET}
    assert "page not live yet" in capsys.readouterr().out

    # Once the page is live, the next run picks up where this one stopped.
    later = FakePublisher()
    publish_run(out_dir, state_path, later)
    assert [url for _, url in later.posts] == [
        "https://yeasandnaysdata.com/votes/119/house/2/316/",
        "https://yeasandnaysdata.com/votes/119/house/2/317/",
    ]


def add_later_senate_vote(out_dir):
    senate = senate_vote(vote_id="s119-2-0258", session=2, roll_number=258, vote_date="2026-11-10",
                         vote_time_et="2026-11-10T16:00:00")
    votes = json.loads((out_dir / "votes.json").read_text())["votes"] + [senate]
    (out_dir / "votes.json").write_text(json.dumps({"votes": votes}))
    (out_dir / "votes" / "s119-2-0258.json").write_text(json.dumps(doc(senate)))


def test_a_house_page_not_live_holds_back_a_later_senate_vote_not_yet_deployed(out_dir, tmp_path):
    add_later_senate_vote(out_dir)
    state_path = tmp_path / "state.json"
    bot_state.save({"house": "h119-2-0316", "senate": "s119-2-0257"}, state_path)
    publisher, checked = FakePublisher(), []

    def page_live(url):
        checked.append(url)
        return False

    publish_run(out_dir, state_path, publisher, page_live=page_live)

    # Posts stay in order across chambers: the Senate vote came after
    # h119-2-0317, so it waits too, and neither chamber's state moves.
    assert publisher.posts == []
    assert checked == [
        "https://yeasandnaysdata.com/votes/119/house/2/317/",
        "https://yeasandnaysdata.com/votes/119/senate/2/258/",
    ]
    assert bot_state.load(state_path) == {"house": "h119-2-0316", "senate": "s119-2-0257", **UNSET}


def test_a_page_missing_after_a_later_vote_deployed_is_skipped(out_dir, tmp_path, capsys):
    # The site is up with a later vote's page, so h119-2-0317's page isn't
    # waiting on a deploy; holding it would stall every later post.
    add_later_senate_vote(out_dir)
    state_path = tmp_path / "state.json"
    bot_state.save({"house": "h119-2-0316", "senate": "s119-2-0257"}, state_path)
    publisher, checked = FakePublisher(), []

    def page_missing(url):
        checked.append(url)
        return "/house/" in url

    publish_run(out_dir, state_path, publisher, page_live=lambda url: "/house/" not in url,
                page_missing=page_missing)

    assert [url for _, url in publisher.posts] == ["https://yeasandnaysdata.com/votes/119/senate/2/258/"]
    assert checked == ["https://yeasandnaysdata.com/votes/119/house/2/317/"]
    assert bot_state.load(state_path) == {"house": "h119-2-0317", "senate": "s119-2-0258", **UNSET}
    out = capsys.readouterr().out
    assert "h119-2-0317  page missing" in out
    assert "::warning::Bot skipped h119-2-0317" in out


def test_a_page_check_that_fails_without_a_404_is_held_not_skipped(out_dir, tmp_path):
    # A later vote's page is live, but this page's check failed for another
    # reason (timeout, server error), so the vote waits for the next run
    # instead of being dropped.
    add_later_senate_vote(out_dir)
    state_path = tmp_path / "state.json"
    bot_state.save({"house": "h119-2-0316", "senate": "s119-2-0257"}, state_path)
    publisher = FakePublisher()

    publish_run(out_dir, state_path, publisher, page_live=lambda url: "/house/" not in url,
                page_missing=lambda url: False)

    assert publisher.posts == []
    assert bot_state.load(state_path) == {"house": "h119-2-0316", "senate": "s119-2-0257", **UNSET}


def test_the_newest_vote_page_never_going_live_stalls_the_bot_until_the_backlog_is_too_old(out_dir, tmp_path):
    # No later vote's page shows the site has deployed, so the bot can't tell
    # a missing page from a deploy that hasn't happened, and holds it. If the
    # site never comes back, MAX_BACKLOG_AGE fails the run, which is the alert.
    # h119-2-0317 is from 2026-11-10.
    state_path = tmp_path / "state.json"
    bot_state.save({"house": "h119-2-0316", "senate": "s119-2-0257"}, state_path)
    publisher = FakePublisher()
    for today in ["2026-11-11", "2026-11-12", "2026-11-13"]:
        publish_run(out_dir, state_path, publisher, today=today, page_live=lambda url: False)
    assert publisher.posts == []
    assert bot_state.load(state_path)["house"] == "h119-2-0316"

    with pytest.raises(SystemExit, match="older than 3 days"):
        publish_run(out_dir, state_path, publisher, today="2026-11-14", page_live=lambda url: False)


def test_vote_page_url_matches_the_site_route():
    # The same cases are checked against the site's Yan.vote_url in
    # site/test/yan_data_urls_test.rb, so the bot never links a path the site doesn't build.
    cases = json.loads((FIXTURES / "vote_urls.json").read_text())
    assert cases
    for case in cases:
        assert vote_page_url(case["vote"]) == SITE_URL + case["path"]


def test_is_live_only_for_a_200_and_is_missing_only_for_a_404_on_the_same_host(monkeypatch, capsys):
    import httpx

    # Requested URL -> (status, Location of a redirect).
    responses = {
        "https://a.test/": (200, None),
        "http://a.test/old/": (301, "https://a.test/new/"),
        "https://a.test/new/": (200, None),
        "https://b.test/": (404, None),
        "https://lapsed.test/": (302, "https://parked.test/lander"),
        "https://gone.test/": (302, "https://parked.test/404"),
        "https://busy.test/": (503, None),
        "https://bad.test/": (302, "https://bad.test:abc/"),
        "https://nowhere.test/": (301, None),
    }
    calls = []

    def fake_get(url, **kwargs):
        calls.append((url, kwargs))
        if url not in responses:
            raise httpx.ConnectError("down")
        status, location = responses[url]
        return httpx.Response(status, headers={"location": location} if location else {},
                              request=httpx.Request("GET", url))

    monkeypatch.setattr(httpx, "get", fake_get)
    assert bot.is_live("https://a.test/")
    assert bot.is_live("http://a.test/old/")
    assert not bot.is_live("https://b.test/")
    assert not bot.is_live("https://c.test/")
    assert not bot.is_live("https://lapsed.test/")
    # Only a 404 on the same host reads as missing.
    assert bot.is_missing("https://b.test/")
    assert not bot.is_missing("https://a.test/")
    assert not bot.is_missing("https://c.test/")
    assert not bot.is_missing("https://lapsed.test/")
    assert not bot.is_missing("https://gone.test/")
    assert not bot.is_missing("https://busy.test/")
    # A malformed Location or a redirect with none is a failed check, not a crash.
    assert not bot.is_live("https://bad.test/")
    assert not bot.is_live("https://nowhere.test/")
    # Redirects are followed one hop at a time, and never off the host.
    assert not any(kwargs["follow_redirects"] for _, kwargs in calls)
    assert not any("parked.test" in url for url, _ in calls)
    out = capsys.readouterr().out
    assert "https://b.test/: HTTP 404" in out
    assert "https://lapsed.test/: not following a redirect to https://parked.test" in out
    assert "https://c.test/: ConnectError" in out
    assert "https://bad.test/: RemoteProtocolError" in out
    assert "https://nowhere.test/: HTTP 301" in out


def test_publish_stops_at_post_limit_and_leaves_rest_for_next_run(out_dir, tmp_path, monkeypatch):
    monkeypatch.setattr(bot, "MAX_POSTS_PER_RUN", 1)
    state_path = tmp_path / "state.json"
    bot_state.save({"house": "h119-2-0300", "senate": "s119-2-0200"}, state_path)
    publisher = FakePublisher()
    publish_run(out_dir, state_path, publisher)
    assert len(publisher.posts) == 1
    assert bot_state.load(state_path) == {"house": "h119-2-0300", "senate": "s119-2-0257", **UNSET}


def test_publish_skips_a_vote_too_long_to_post_and_keeps_going(out_dir, tmp_path, capsys):
    # Five long names fill the post, leaving no room for the title.
    long_names = [f"Member{i} " + "x" * 60 for i in range(5)]
    (out_dir / "votes" / "h119-2-0316.json").write_text(json.dumps(doc(
        house_vote(vote_id="h119-2-0316", roll_number=316), against=long_names)))
    state_path = tmp_path / "state.json"
    bot_state.save({"house": "h119-2-0300", "senate": "s119-2-0257"}, state_path)
    publisher = FakePublisher()
    publish_run(out_dir, state_path, publisher)

    assert [url for _, url in publisher.posts] == ["https://yeasandnaysdata.com/votes/119/house/2/317/"]
    assert bot_state.load(state_path)["house"] == "h119-2-0317"
    assert "too long to post in 300 characters" in capsys.readouterr().out


def test_dry_run_shows_a_vote_too_long_to_post_as_skipped(out_dir, tmp_path, capsys):
    long_names = [f"Member{i} " + "x" * 60 for i in range(5)]
    (out_dir / "votes" / "h119-2-0317.json").write_text(json.dumps(doc(house_vote(), against=long_names)))
    state_path = tmp_path / "state.json"
    bot_state.save({"house": "h119-2-0316", "senate": "s119-2-0257"}, state_path)
    bot.run(state_path, out_dir)
    out = capsys.readouterr().out
    assert "[too long to post in 300 characters]\n(skipped)" in out


def test_publish_refuses_a_stale_backlog(out_dir, tmp_path):
    state_path = tmp_path / "state.json"
    bot_state.save({"house": "h119-2-0316", "senate": "s119-2-0257"}, state_path)
    publisher = FakePublisher()
    with pytest.raises(SystemExit, match="yan bot init"):
        publish_run(out_dir, state_path, publisher, today="2026-12-01")
    assert publisher.posts == []


def test_publisher_requires_credentials_and_never_logs_them(monkeypatch):
    from yan.bot.publish import BlueskyPublisher, MissingCredentials

    monkeypatch.delenv("BLUESKY_HANDLE", raising=False)
    monkeypatch.delenv("BLUESKY_APP_PASSWORD", raising=False)
    with pytest.raises(MissingCredentials):
        BlueskyPublisher(client=object())

    class FailingClient:
        def login(self, handle, password):
            raise ValueError(f"bad login for {handle} with {password}")

    monkeypatch.setenv("BLUESKY_HANDLE", "example.test")
    monkeypatch.setenv("BLUESKY_APP_PASSWORD", "secret-value")
    with pytest.raises(RuntimeError) as err:
        BlueskyPublisher(client=FailingClient())
    assert "secret-value" not in str(err.value) and err.value.__cause__ is None


def test_publisher_feed_and_post_errors_give_only_type_and_status(monkeypatch):
    from yan.bot.publish import BlueskyPublisher

    class Response:
        status_code = 502

    class SDKError(Exception):
        response = Response()

    class FailingClient:
        def login(self, handle, password):
            pass

        def get_author_feed(self, actor, limit):
            raise SDKError(f"feed for {actor}: response body")

        def send_post(self, builder, langs):
            raise SDKError(f"rejected {builder.build_text()}: response body")

    monkeypatch.setenv("BLUESKY_HANDLE", "example.test")
    monkeypatch.setenv("BLUESKY_APP_PASSWORD", "x")
    publisher = BlueskyPublisher(client=FailingClient())
    with pytest.raises(RuntimeError) as err:
        publisher.recent_links()
    assert str(err.value) == "Bluesky feed read failed (SDKError, HTTP 502)" and err.value.__cause__ is None
    with pytest.raises(RuntimeError) as err:
        publisher.post("House passes H.R. 1\nclerk.house.gov/Votes/1", "https://clerk.house.gov/Votes/1")
    assert str(err.value) == "Bluesky post failed (SDKError, HTTP 502)" and err.value.__cause__ is None


def test_publisher_links_the_last_line_to_the_full_url(monkeypatch):
    from yan.bot.publish import BlueskyPublisher

    class RecordingClient:
        def login(self, handle, password):
            pass

        def send_post(self, builder, langs):
            self.text, self.facets, self.langs = builder.build_text(), builder.build_facets(), langs

    monkeypatch.setenv("BLUESKY_HANDLE", "example.test")
    monkeypatch.setenv("BLUESKY_APP_PASSWORD", "x")
    client = RecordingClient()
    text = "House passes H.R. 1\n211 Yea · 204 Nay\nclerk.house.gov/Votes/2026317"
    BlueskyPublisher(client=client).post(text, "https://clerk.house.gov/Votes/2026317")

    assert client.text == text
    [facet] = client.facets
    assert facet.features[0].uri == "https://clerk.house.gov/Votes/2026317"
    linked = text.encode()[facet.index.byte_start:facet.index.byte_end].decode()
    assert linked == "clerk.house.gov/Votes/2026317"


# --- link cards ------------------------------------------------------------

def test_publish_attaches_the_link_card_for_each_vote_page(out_dir, tmp_path):
    from yan.bot.card import LinkCard

    state_path = tmp_path / "state.json"
    bot_state.save({"house": "h119-2-0316", "senate": "s119-2-0257"}, state_path)
    publisher = FakePublisher()
    publish_run(out_dir, state_path, publisher, link_card=lambda url: LinkCard(url, "Title", "Desc"))
    assert publisher.cards == [LinkCard("https://yeasandnaysdata.com/votes/119/house/2/317/", "Title", "Desc")]


def test_a_vote_with_no_card_still_posts(out_dir, tmp_path):
    state_path = tmp_path / "state.json"
    bot_state.save({"house": "h119-2-0316", "senate": "s119-2-0257"}, state_path)
    publisher = FakePublisher()
    publish_run(out_dir, state_path, publisher, link_card=lambda url: None)
    assert len(publisher.posts) == 1 and publisher.cards == [None]


def test_open_graph_reads_the_first_of_each_tag_with_entities_decoded():
    from yan.bot.card import open_graph

    html = """<head>
      <meta property="og:site_name" content="Yeas &amp; Nays">
      <meta property="og:title" content=" Senate roll call 257 ">
      <meta property="og:title" content="second">
      <meta name="description" content="not og">
      <meta property="og:image" content="https://a.test/card.png">
    </head>"""
    assert open_graph(html) == {"og:site_name": "Yeas & Nays", "og:title": "Senate roll call 257",
                                "og:image": "https://a.test/card.png"}


PAGE = """<meta property="og:title" content="A bill to amend &quot;Title&quot;">
<meta property="og:description" content="Senate roll call 257, Nov. 9, 2026. Agreed to, 73 Yea · 25 Nay.">
<meta property="og:image" content="{image}">"""


def fake_site(monkeypatch, responses):
    """httpx.get answers from responses: URL -> (status, content type, body, Location)."""
    import httpx

    def fake_get(url, **kwargs):
        if url not in responses:
            raise httpx.ConnectError("down")
        status, ctype, body, location = responses[url]
        content = body.encode() if isinstance(body, str) else body
        headers = {"content-type": ctype, **({"location": location} if location else {})}
        return httpx.Response(status, headers=headers, content=content, request=httpx.Request("GET", url))

    monkeypatch.setattr(httpx, "get", fake_get)


def test_fetch_card_reads_the_page_tags_and_image(monkeypatch):
    from yan.bot.card import LinkCard, fetch_card

    page, image = "https://a.test/votes/1/", "https://a.test/cards/1.png"
    fake_site(monkeypatch, {page: (200, "text/html", PAGE.format(image=image), None),
                            image: (200, "image/png", b"\x89PNG", None)})
    assert fetch_card(page) == LinkCard(page, 'A bill to amend "Title"',
                                        "Senate roll call 257, Nov. 9, 2026. Agreed to, 73 Yea · 25 Nay.",
                                        b"\x89PNG")


@pytest.mark.parametrize("image, response, warning", [
    ("https://other.test/1.png", None, "is not on a.test"),
    ("/cards/1.png", None, "is not on a.test"),
    ("https://a.test/\x00.png", None, "is malformed"),
    ("https://a.test/1.png", (200, "text/html", "<html>", None), "is not an image"),
    ("https://a.test/1.png", (200, "image/png", b"x" * 1_000_001, None), "over 1000000 bytes"),
    ("https://a.test/1.png", (404, "text/html", "", None), "HTTP 404"),
    ("https://a.test/1.png", None, "ConnectError"),
    ("https://a.test/1.png", (302, "text/html", "", "https://other.test/1.png"),
     "not following a redirect to https://other.test"),
])
def test_fetch_card_leaves_off_a_thumbnail_it_cannot_use(monkeypatch, capsys, image, response, warning):
    from yan.bot.card import fetch_card

    page = "https://a.test/votes/1/"
    responses = {page: (200, "text/html", PAGE.format(image=image), None)}
    if response:
        responses[image] = response
    fake_site(monkeypatch, responses)
    card = fetch_card(page)
    assert card.title == 'A bill to amend "Title"' and card.thumb is None
    assert "::warning::" in (out := capsys.readouterr().out) and warning in out


def test_fetch_card_gives_no_card_without_a_page_or_a_title(monkeypatch, capsys):
    from yan.bot.card import fetch_card

    fake_site(monkeypatch, {
        "https://a.test/untitled/": (200, "text/html", "<p>no tags</p>", None),
        "https://a.test/moved/": (301, "text/html", "", "https://parked.test/"),
        "https://parked.test/": (200, "text/html", PAGE, None),
        "https://a.test/error/": (503, "text/html", "", None),
    })
    assert fetch_card("https://a.test/untitled/") is None
    assert fetch_card("https://a.test/moved/") is None
    assert fetch_card("https://a.test/error/") is None
    assert fetch_card("https://a.test/down/") is None
    out = capsys.readouterr().out
    assert "no og:title" in out and "not following a redirect to https://parked.test" in out and "HTTP 503" in out
    assert "ConnectError" in out


class CardClient:
    """Records send_post; upload_blob returns a blob ref, or raises if fail_upload."""

    def __init__(self, fail_upload=False):
        self.fail_upload, self.uploads = fail_upload, []

    def login(self, handle, password):
        pass

    def upload_blob(self, data):
        from atproto import models
        from atproto_client.models.blob_ref import BlobRef, IpldLink

        if self.fail_upload:
            raise ValueError("upload rejected: response body")
        self.uploads.append(data)
        blob = BlobRef(mime_type="image/png", size=len(data), ref=IpldLink(link="bafkreie"))
        return models.ComAtprotoRepoUploadBlob.Response(blob=blob)

    def send_post(self, builder, langs, **kwargs):
        self.text, self.kwargs = builder.build_text(), kwargs


def card_publisher(monkeypatch, client):
    from yan.bot.publish import BlueskyPublisher

    monkeypatch.setenv("BLUESKY_HANDLE", "example.test")
    monkeypatch.setenv("BLUESKY_APP_PASSWORD", "x")
    return BlueskyPublisher(client=client)


def test_publisher_sends_the_card_as_an_external_embed_with_its_thumbnail(monkeypatch):
    from yan.bot.card import LinkCard

    client = CardClient()
    url = "https://yeasandnaysdata.com/votes/119/house/2/317/"
    card_publisher(monkeypatch, client).post("House passes H.R. 1\n" + url[8:], url,
                                             LinkCard(url, "Title", "Desc", b"\x89PNG"))
    external = client.kwargs["embed"].external
    assert (external.uri, external.title, external.description) == (url, "Title", "Desc")
    assert client.uploads == [b"\x89PNG"] and external.thumb.size == 4


def test_publisher_posts_the_card_without_a_thumbnail_that_fails_to_upload(monkeypatch, capsys):
    from yan.bot.card import LinkCard

    client = CardClient(fail_upload=True)
    url = "https://yeasandnaysdata.com/votes/119/house/2/317/"
    card_publisher(monkeypatch, client).post("House passes H.R. 1\n" + url[8:], url,
                                             LinkCard(url, "Title", "Desc", b"\x89PNG"))
    assert client.kwargs["embed"].external.thumb is None
    out = capsys.readouterr().out
    assert "::warning::Bluesky thumbnail upload failed (ValueError)" in out and "response body" not in out


def test_publisher_sends_no_embed_without_a_card(monkeypatch):
    client = CardClient()
    url = "https://yeasandnaysdata.com/votes/119/house/2/317/"
    card_publisher(monkeypatch, client).post("House passes H.R. 1\n" + url[8:], url)
    assert client.kwargs == {}


# --- laws and vetoes -------------------------------------------------------

def outcome(outcome_id="119-hres-1655:became_law", **overrides):
    entry = {
        "outcome_id": outcome_id, "outcome": "became_law", "outcome_date": "2026-11-10", "congress": 119,
        "bill_type": "hr", "bill_number": "185", "measure_label": "H.R. 185",
        "title": "Epstein Files Transparency Act II", "law_type": "public", "law_number": "119-45",
        "over_veto": False, "congress_gov_url": "https://www.congress.gov/bill/119th-congress/house-bill/185",
        "vote_id": "h119-2-0317",
    }
    return {**entry, **overrides}


LAW_URL = "https://yeasandnaysdata.com/votes/119/house/2/317/"


@pytest.mark.parametrize("overrides, first_line", [
    ({}, 'H.R. 185, "Epstein Files Transparency Act II" became Public Law 119-45 on Nov. 10, 2026'),
    ({"law_type": "private", "law_number": "119-1"},
     'H.R. 185, "Epstein Files Transparency Act II" became Private Law 119-1 on Nov. 10, 2026'),
    ({"law_type": None, "law_number": None},
     'H.R. 185, "Epstein Files Transparency Act II" became law on Nov. 10, 2026'),
    ({"over_veto": True},
     "H.R. 185, \"Epstein Files Transparency Act II\" became Public Law 119-45 over the President's veto "
     "on Nov. 10, 2026"),
    ({"outcome": "vetoed", "law_type": None, "law_number": None, "outcome_date": "2026-09-05"},
     'The President vetoed H.R. 185, "Epstein Files Transparency Act II" on Sept. 5, 2026'),
    ({"outcome": "pocket_vetoed", "law_type": None, "law_number": None},
     'H.R. 185, "Epstein Files Transparency Act II" was pocket vetoed on Nov. 10, 2026'),
    # No title: the measure is cited alone; a padded one is trimmed.
    ({"title": None}, "H.R. 185 became Public Law 119-45 on Nov. 10, 2026"),
    ({"title": "  An Act  "}, 'H.R. 185, "An Act" became Public Law 119-45 on Nov. 10, 2026'),
])
def test_law_post_follows_the_template(overrides, first_line):
    from yan.bot.laws import format_outcome_post

    assert format_outcome_post(outcome(**overrides), LAW_URL) == first_line + "\nyeasandnaysdata.com/votes/119/house/2/317/"


def test_long_law_post_cuts_only_the_title():
    from yan.bot.laws import format_outcome_post

    text = format_outcome_post(outcome(title="To amend title 10, United States Code, " * 12), LAW_URL)
    first, link = text.split("\n")
    assert len(text) <= 300
    assert first.endswith('…" became Public Law 119-45 on Nov. 10, 2026')
    assert link == "yeasandnaysdata.com/votes/119/house/2/317/"


def test_law_skips_with_no_vote_page_or_when_first_seen_late():
    import datetime as dt

    from yan.bot.laws import skip_reason

    today = dt.date(2026, 11, 11)
    assert skip_reason(outcome(), LAW_URL, today) is None
    assert skip_reason(outcome(), None, today) == "no roll call on the site to link"
    assert skip_reason(outcome(outcome_date="2026-10-12"), LAW_URL, today) is None  # 30 days
    assert skip_reason(outcome(outcome_date="2026-10-11"), LAW_URL, today) == "more than 30 days old when first seen"
    for title in ("An Act\nA second line", "An Act" + chr(0x2028), "An Act" + chr(0x202e)):
        assert skip_reason(outcome(title=title), LAW_URL, today) == "title or measure isn't one line of text"
    assert skip_reason(outcome(title="The" + chr(0xa0) + "Act"), LAW_URL, today) is None


def write_outcomes(out_dir, outcomes):
    """laws_and_vetoes.json as export writes it, newest first."""
    ordered = sorted(outcomes, key=lambda o: o["outcome_date"], reverse=True)
    (out_dir / "laws_and_vetoes.json").write_text(json.dumps({"outcomes": ordered}))


VOTED = {"house": "h119-2-0317", "senate": "s119-2-0257"}


def test_state_keeps_the_laws_handled_and_reads_a_file_without_them(tmp_path):
    path = tmp_path / "state.json"
    path.write_text(json.dumps({"house": {"last_vote_id": "h119-2-0317"}, "senate": {"last_vote_id": None}}))
    assert bot_state.load(path) == {"house": "h119-2-0317", "senate": None, **UNSET}
    bot_state.save({**VOTED, "laws": ["b", "a", "a"]}, path)
    assert json.loads(path.read_text())["laws"] == {"handled": ["a", "b"]}
    assert bot_state.load(path)["laws"] == ["a", "b"]


def test_init_marks_the_laws_on_file_handled_or_leaves_them_unset_without_a_file(out_dir, tmp_path):
    state_path = tmp_path / "state.json"
    assert bot.init(state_path, out_dir)["laws"] is None
    write_outcomes(out_dir, [outcome()])
    assert bot.init(state_path, out_dir)["laws"] == ["119-hres-1655:became_law"]


def test_first_run_with_laws_marks_those_on_file_handled_without_posting(out_dir, tmp_path):
    state_path = tmp_path / "state.json"
    bot_state.save(VOTED, state_path)
    write_outcomes(out_dir, [outcome()])
    publisher = FakePublisher()
    publish_run(out_dir, state_path, publisher)
    assert publisher.posts == []
    assert bot_state.load(state_path)["laws"] == ["119-hres-1655:became_law"]


def test_dry_run_with_no_law_state_posts_nothing_and_saves_nothing(out_dir, tmp_path, capsys):
    state_path = tmp_path / "state.json"
    bot_state.save(VOTED, state_path)
    write_outcomes(out_dir, [outcome()])
    before = state_path.read_text()
    bot.run(state_path, out_dir)
    assert "publishing would mark the 1 laws and vetoes on file as handled" in capsys.readouterr().out
    assert state_path.read_text() == before


def test_a_new_law_posts_after_the_votes_and_is_handled(out_dir, tmp_path):
    state_path = tmp_path / "state.json"
    bot_state.save({"house": "h119-2-0316", "senate": "s119-2-0257", "laws": []}, state_path)
    write_outcomes(out_dir, [outcome(), outcome("119-hr-9:vetoed", outcome="vetoed", law_number=None,
                                                 law_type=None, outcome_date="2026-11-09",
                                                 vote_id="h119-2-0316")])
    publisher, sleeps = FakePublisher(), []
    publish_run(out_dir, state_path, publisher, sleeps=sleeps)

    assert [text.split("\n")[0] for text, _ in publisher.posts] == [
        "House agrees to motion to refer H.Res. 1655, \"Impeaching Peter Brian Hegseth, Secretary of Defense, "
        "for high crimes and misdemeanors\"",
        'The President vetoed H.R. 185, "Epstein Files Transparency Act II" on Nov. 9, 2026',
        'H.R. 185, "Epstein Files Transparency Act II" became Public Law 119-45 on Nov. 10, 2026',
    ]
    assert [url for _, url in publisher.posts][1:] == ["https://yeasandnaysdata.com/votes/119/house/2/316/", LAW_URL]
    assert sleeps == [bot.POST_INTERVAL_SECONDS] * 2
    assert bot_state.load(state_path) == {"house": "h119-2-0317", "senate": "s119-2-0257",
                                          "laws": ["119-hr-9:vetoed", "119-hres-1655:became_law"],
                                          "corrections": None, "notes": None}
    again = FakePublisher()
    publish_run(out_dir, state_path, again)
    assert again.posts == []


def test_a_law_already_on_bluesky_or_with_no_vote_page_is_handled_without_posting(out_dir, tmp_path):
    state_path = tmp_path / "state.json"
    bot_state.save({**VOTED, "laws": []}, state_path)
    write_outcomes(out_dir, [outcome(), outcome("119-s-5:became_law", measure_label="S. 5", vote_id=None)])
    headline = 'H.R. 185, "Epstein Files Transparency Act II" became Public Law 119-45 on Nov. 10, 2026'
    # The vote's own post links the same page: that alone doesn't count as posted.
    publisher = FakePublisher(already={"yeasandnaysdata.com/votes/119/house/2/317/"}, headlines={headline})
    publish_run(out_dir, state_path, publisher)
    assert publisher.posts == []
    assert bot_state.load(state_path)["laws"] == ["119-hres-1655:became_law", "119-s-5:became_law"]


def test_a_law_whose_page_is_not_live_waits_and_later_ones_still_post(out_dir, tmp_path):
    state_path = tmp_path / "state.json"
    bot_state.save({**VOTED, "laws": []}, state_path)
    write_outcomes(out_dir, [outcome(vote_id="h119-2-0316", outcome_date="2026-11-09"),
                             outcome("119-hr-9:became_law", measure_label="H.R. 9")])
    publisher = FakePublisher()
    publish_run(out_dir, state_path, publisher, page_live=lambda url: not url.endswith("/316/"))
    assert [url for _, url in publisher.posts] == [LAW_URL]
    assert bot_state.load(state_path)["laws"] == ["119-hr-9:became_law"]


def test_a_law_waits_while_its_vote_is_not_posted_yet(out_dir, tmp_path):
    # H.R. 316's page isn't live, so it and the later vote 317 wait; a law linking 317's page
    # would make the next run take 317 as already posted.
    state_path = tmp_path / "state.json"
    bot_state.save({"house": "h119-2-0300", "senate": "s119-2-0257", "laws": []}, state_path)
    write_outcomes(out_dir, [outcome()])
    publisher = FakePublisher()
    publish_run(out_dir, state_path, publisher, page_live=lambda url: not url.endswith("/316/"))
    assert publisher.posts == []
    assert bot_state.load(state_path)["laws"] == []

    # Once the votes are posted, the law follows.
    later = FakePublisher()
    publish_run(out_dir, state_path, later)
    assert [url for _, url in later.posts] == [
        "https://yeasandnaysdata.com/votes/119/house/2/316/", LAW_URL, LAW_URL]
    assert later.posts[2][0].startswith('H.R. 185, "Epstein Files')


def test_law_posts_share_the_runs_post_limit(out_dir, tmp_path, monkeypatch):
    monkeypatch.setattr(bot, "MAX_POSTS_PER_RUN", 1)
    state_path = tmp_path / "state.json"
    bot_state.save({"house": "h119-2-0316", "senate": "s119-2-0257", "laws": []}, state_path)
    write_outcomes(out_dir, [outcome()])
    publisher = FakePublisher()
    publish_run(out_dir, state_path, publisher)
    assert [url for _, url in publisher.posts] == [LAW_URL]  # the vote's post
    assert bot_state.load(state_path)["laws"] == []


def test_dry_run_prints_new_law_posts_without_saving(out_dir, tmp_path, capsys):
    state_path = tmp_path / "state.json"
    bot_state.save({**VOTED, "laws": []}, state_path)
    write_outcomes(out_dir, [outcome()])
    before = state_path.read_text()
    bot.run(state_path, out_dir, today=__import__("datetime").date(2026, 11, 11))
    assert "became Public Law 119-45 on Nov. 10, 2026\nyeasandnaysdata.com/votes/119/house/2/317/" in (
        capsys.readouterr().out)
    assert state_path.read_text() == before


def test_publisher_reads_the_feed_once_for_links_and_headlines(monkeypatch):
    from types import SimpleNamespace

    from yan.bot.publish import BlueskyPublisher

    class FeedClient:
        reads = 0

        def login(self, handle, password):
            pass

        def get_author_feed(self, actor, limit):
            FeedClient.reads += 1
            post = SimpleNamespace(record=SimpleNamespace(text="H.R. 1 became law on Nov. 1, 2026\nexample.test/x"))
            return SimpleNamespace(feed=[SimpleNamespace(post=post)])

    monkeypatch.setenv("BLUESKY_HANDLE", "example.test")
    monkeypatch.setenv("BLUESKY_APP_PASSWORD", "x")
    publisher = BlueskyPublisher(client=FeedClient())
    assert publisher.recent_links() == {"example.test/x"}
    assert publisher.recent_headlines() == {"H.R. 1 became law on Nov. 1, 2026"}
    assert FeedClient.reads == 1


# --- corrections -----------------------------------------------------------

VOTE_317_LINK = "yeasandnaysdata.com/votes/119/house/2/317/"
VOTE_317_POST = ("at://did:plc:bot/app.bsky.feed.post/317", "bafy317")


def correction(**overrides):
    """A correction to h119-2-0317, whose file (out_dir) has the new values: Passed, 211-204."""
    entry = {"vote_id": "h119-2-0317", "seen_on": "2026-11-11",
             "fields": {"yea_count": [212, 211], "nay_count": [203, 204]}, "positions": {"A000001": ["Nay", "Yea"]}}
    return {**entry, **overrides}


def write_corrections(out_dir, entries):
    (out_dir / "corrections.json").write_text(json.dumps({"corrections": entries}))


def test_correction_reply_gives_the_new_tally_with_the_old_and_the_party_line():
    from yan.bot.corrections import format_reply

    assert format_reply(correction(), doc(house_vote())) == (
        "Correction to the official record of this vote, seen Nov. 11\n"
        "211 Yea · 204 Nay (previously 212 Yea · 203 Nay)\n"
        "D 0–1 · R 1–0\n"
        "yeasandnaysdata.com/votes/119/house/2/317/")


def test_correction_reply_shows_a_changed_result_and_only_nonzero_present_and_not_voting():
    from yan.bot.corrections import format_reply

    vote = house_vote(result="Failed", yea_count=204, nay_count=211, not_voting_count=1)
    fix = correction(fields={"result": ["Passed", "Failed"], "yea_count": [211, 204], "nay_count": [204, 211],
                             "not_voting_count": [0, 1]})
    lines = format_reply(fix, doc(vote)).split("\n")
    assert lines[1] == "Result: Failed (previously Passed)"
    assert lines[2] == "204 Yea · 211 Nay · 1 Not Voting (previously 211 Yea · 204 Nay)"


def test_correction_reply_leaves_the_current_tie_break_out_of_the_old_tally():
    from yan.bot.corrections import format_reply

    fix = correction(vote_id="s119-1-0015", fields={"yea_count": [49, 50], "nay_count": [51, 50]})
    tally = format_reply(fix, doc(senate_vote())).split("\n")[1]
    assert tally == ("50 Yea · 50 Nay · Vice President voted Yea to break the tie "
                     "(previously 49 Yea · 51 Nay)")


def test_correction_skips_positions_only_speaker_ballots_and_old_ones():
    import datetime as dt

    from yan.bot.corrections import skip_reason

    today = dt.date(2026, 11, 11)
    assert skip_reason(correction(), doc(house_vote()), today) is None
    assert skip_reason(correction(seen_on="2026-11-08"), doc(house_vote()), today) is None  # 3 days
    assert skip_reason(correction(seen_on="2026-11-07"), doc(house_vote()), today) == (
        "first seen more than 3 days ago")
    assert skip_reason(correction(fields={}), doc(house_vote()), today) == (
        "positions only; the post's result and counts still stand")
    assert skip_reason(correction(), None, today) == "no vote file"
    assert skip_reason(correction(fields={"yea_count": [None, 211]}), doc(house_vote()), today) == (
        "a value is missing from the old or new record")
    assert skip_reason(correction(fields={"result": ["Passed", "Failed\nExtra line"]}), doc(house_vote()), today) == (
        "result isn't one line of text")
    ballot = speaker_doc("One", {"R": {"One": 220}, "D": {"Two": 210}})
    assert skip_reason(correction(), ballot, today) == "Speaker ballot; its post is tallied by candidate"


def test_a_correction_replies_under_the_votes_post_once(out_dir, tmp_path):
    state_path = tmp_path / "state.json"
    bot_state.save({**VOTED, "corrections": []}, state_path)
    write_corrections(out_dir, [correction()])
    publisher = FakePublisher(vote_posts={VOTE_317_LINK: VOTE_317_POST})
    publish_run(out_dir, state_path, publisher)

    [(text, url, parent)] = publisher.replies
    assert text.startswith("Correction to the official record of this vote, seen Nov. 11\n")
    assert (url, parent) == (LAW_URL, VOTE_317_POST)
    assert publisher.posts == []
    assert bot_state.load(state_path)["corrections"] == ["h119-2-0317:2026-11-11"]

    again = FakePublisher(vote_posts={VOTE_317_LINK: VOTE_317_POST})
    publish_run(out_dir, state_path, again)
    assert again.replies == []


def test_a_correction_with_no_post_found_or_already_replied_is_handled_without_a_reply(out_dir, tmp_path):
    from yan.bot.corrections import format_reply

    state_path = tmp_path / "state.json"
    bot_state.save({**VOTED, "corrections": []}, state_path)
    write_corrections(out_dir, [correction()])
    publisher = FakePublisher()  # the vote was never posted, or is too far back
    publish_run(out_dir, state_path, publisher)
    assert publisher.replies == []
    assert bot_state.load(state_path)["corrections"] == ["h119-2-0317:2026-11-11"]

    bot_state.save({**VOTED, "corrections": []}, state_path)
    reply = format_reply(correction(), doc(house_vote()))
    publisher = FakePublisher(vote_posts={VOTE_317_LINK: VOTE_317_POST}, texts={reply})
    publish_run(out_dir, state_path, publisher)
    assert publisher.replies == []
    assert bot_state.load(state_path)["corrections"] == ["h119-2-0317:2026-11-11"]


def test_a_second_correction_to_a_vote_the_same_day_gets_its_own_reply(out_dir, tmp_path):
    state_path = tmp_path / "state.json"
    first = correction(fields={"yea_count": [213, 212], "nay_count": [202, 203]})
    write_corrections(out_dir, [first])
    bot_state.save({**VOTED, "corrections": []}, state_path)
    publish_run(out_dir, state_path, FakePublisher(vote_posts={VOTE_317_LINK: VOTE_317_POST}))
    assert bot_state.load(state_path)["corrections"] == ["h119-2-0317:2026-11-11"]

    write_corrections(out_dir, [first, correction()])  # a later run the same day
    publisher = FakePublisher(vote_posts={VOTE_317_LINK: VOTE_317_POST})
    publish_run(out_dir, state_path, publisher)
    [(text, _, parent)] = publisher.replies
    assert "211 Yea · 204 Nay (previously 212 Yea · 203 Nay)" in text and parent == VOTE_317_POST
    assert bot_state.load(state_path)["corrections"] == ["h119-2-0317:2026-11-11", "h119-2-0317:2026-11-11:2"]


def test_init_marks_each_of_a_votes_same_day_corrections_handled(out_dir, tmp_path):
    write_corrections(out_dir, [correction(fields={"yea_count": [213, 212], "nay_count": [202, 203]}), correction()])
    assert bot.init(tmp_path / "state.json", out_dir)["corrections"] == [
        "h119-2-0317:2026-11-11", "h119-2-0317:2026-11-11:2"]


def test_corrections_share_the_runs_post_limit_and_pacing(out_dir, tmp_path, monkeypatch):
    monkeypatch.setattr(bot, "MAX_POSTS_PER_RUN", 1)
    state_path = tmp_path / "state.json"
    bot_state.save({"house": "h119-2-0316", "senate": "s119-2-0257", "corrections": []}, state_path)
    write_corrections(out_dir, [correction()])
    publisher = FakePublisher(vote_posts={VOTE_317_LINK: VOTE_317_POST})
    publish_run(out_dir, state_path, publisher)
    assert len(publisher.posts) == 1 and publisher.replies == []  # the vote's post first
    assert bot_state.load(state_path)["corrections"] == []

    monkeypatch.setattr(bot, "MAX_POSTS_PER_RUN", 5)
    bot_state.save({"house": "h119-2-0316", "senate": "s119-2-0257", "corrections": []}, state_path)
    publisher, sleeps = FakePublisher(vote_posts={VOTE_317_LINK: VOTE_317_POST}), []
    publish_run(out_dir, state_path, publisher, sleeps=sleeps)
    assert len(publisher.posts) == 1 and len(publisher.replies) == 1
    assert sleeps == [bot.POST_INTERVAL_SECONDS]


def test_first_run_with_corrections_marks_those_on_file_handled_and_dry_runs_save_nothing(out_dir, tmp_path, capsys):
    state_path = tmp_path / "state.json"
    bot_state.save(VOTED, state_path)
    write_corrections(out_dir, [correction()])
    before = state_path.read_text()
    bot.run(state_path, out_dir, today=__import__("datetime").date(2026, 11, 11))
    assert "publishing would mark the 1 corrections on file as handled" in capsys.readouterr().out
    assert state_path.read_text() == before

    publisher = FakePublisher(vote_posts={VOTE_317_LINK: VOTE_317_POST})
    publish_run(out_dir, state_path, publisher)
    assert publisher.replies == []
    assert bot_state.load(state_path)["corrections"] == ["h119-2-0317:2026-11-11"]


def test_dry_run_prints_a_correction_reply(out_dir, tmp_path, capsys):
    state_path = tmp_path / "state.json"
    bot_state.save({**VOTED, "corrections": []}, state_path)
    write_corrections(out_dir, [correction()])
    bot.run(state_path, out_dir, today=__import__("datetime").date(2026, 11, 11))
    assert "211 Yea · 204 Nay (previously 212 Yea · 203 Nay)" in capsys.readouterr().out
    assert bot_state.load(state_path)["corrections"] == []


def feed_post(text, uri, reply=None):
    from types import SimpleNamespace

    return SimpleNamespace(post=SimpleNamespace(uri=uri, cid=uri + "-cid",
                                                record=SimpleNamespace(text=text, reply=reply)))


def test_publisher_finds_the_votes_own_post_and_replies_under_it(monkeypatch):
    from types import SimpleNamespace

    from yan.bot.publish import BlueskyPublisher

    link = VOTE_317_LINK
    feed = [  # newest first
        feed_post(f"Correction to the official record of this vote, seen Nov. 11\n211 Yea · 204 Nay\n{link}",
                  "at://reply", reply=object()),
        feed_post(f"H.R. 185 became law on Nov. 10, 2026\n{link}", "at://law"),
        feed_post(f"House passes H.R. 185\n211 Yea · 204 Nay\nD 0–1 · R 1–0\n{link}", "at://vote"),
    ]

    class Client:
        def login(self, handle, password):
            pass

        def get_author_feed(self, actor, limit):
            return SimpleNamespace(feed=feed)

        def send_post(self, builder, langs, **kwargs):
            self.text, self.kwargs = builder.build_text(), kwargs

    monkeypatch.setenv("BLUESKY_HANDLE", "example.test")
    monkeypatch.setenv("BLUESKY_APP_PASSWORD", "x")
    client = Client()
    publisher = BlueskyPublisher(client=client)
    parent = publisher.find_vote_post({link})
    assert parent == ("at://vote", "at://vote-cid")
    assert publisher.find_vote_post({"yeasandnaysdata.com/votes/119/house/2/1/"}) is None

    publisher.reply(f"Correction\n211 Yea · 204 Nay\n{link}", LAW_URL, parent)
    reply_to = client.kwargs["reply_to"]
    assert (reply_to.parent.uri, reply_to.parent.cid) == parent
    assert (reply_to.root.uri, reply_to.root.cid) == parent
    assert "embed" not in client.kwargs


# --- notes -------------------------------------------------------------------

NOTE = {"date": "2026-11-11", "until": "2026-11-30", "chamber": "house",
        "text": "The House is not scheduled to meet the week of Nov. 23.",
        "source": "House majority leader's floor schedule", "url": "https://www.majorityleader.gov/schedule"}


def write_notes(tmp_path, notes):
    import yaml

    (tmp_path / "notes.yml").write_text(yaml.safe_dump(notes))


def load_note(**overrides):
    import datetime as dt

    note = {**NOTE, **overrides}
    return {**note, "date": dt.date.fromisoformat(note["date"]), "until": dt.date.fromisoformat(note["until"])}


def test_note_post_follows_the_template():
    from yan.bot.notes import format_note_post

    assert format_note_post(load_note()) == (
        "The House is not scheduled to meet the week of Nov. 23.\n"
        "Source: House majority leader's floor schedule\n"
        "yeasandnaysdata.com/notes/")
    assert format_note_post(load_note(text="x" * 260)) is None


def test_notes_load_dates_and_leave_out_malformed_entries(tmp_path):
    from yan.bot.notes import load_notes

    assert load_notes(tmp_path / "missing.yml") is None
    (tmp_path / "notes.yml").write_text("# only comments\n")
    assert load_notes(tmp_path / "notes.yml") == []
    write_notes(tmp_path, [{**NOTE, "date": "2026-11-12"}, NOTE, {**NOTE, "source": " "},
                           {**NOTE, "until": "soon"}, "text"])
    assert [n["date"].isoformat() for n in load_notes(tmp_path / "notes.yml")] == ["2026-11-11", "2026-11-12"]


def test_note_id_leaves_out_the_text_so_a_fixed_typo_is_not_posted_again():
    from yan.bot.notes import note_id

    assert note_id(load_note()) == "2026-11-11:house:https://www.majorityleader.gov/schedule"
    assert note_id(load_note(text="Fixed.")) == note_id(load_note())
    assert note_id(load_note(chamber=None)) == "2026-11-11:both:https://www.majorityleader.gov/schedule"


def test_note_skips_when_old_past_until_or_not_one_line_and_waits_before_its_date():
    import datetime as dt

    from yan.bot.notes import skip_reason, waiting

    today = dt.date(2026, 11, 11)
    assert skip_reason(load_note(), today) is None
    assert skip_reason(load_note(date="2026-11-09"), today) is None  # 2 days
    assert skip_reason(load_note(date="2026-11-08"), today) == "more than 2 days old when first seen"
    assert skip_reason(load_note(date="2026-11-10", until="2026-11-10"), today) == "past its until date"
    assert skip_reason(load_note(text="One.\nTwo."), today) == "text or source isn't one line of text"
    assert waiting(load_note(date="2026-11-12"), today) and not waiting(load_note(), today)


def test_a_new_note_posts_once_linking_the_notes_page(out_dir, tmp_path):
    state_path = tmp_path / "state.json"
    bot_state.save({**VOTED, "notes": []}, state_path)
    write_notes(tmp_path, [NOTE, {**NOTE, "date": "2026-11-12", "text": "Tomorrow's note."}])
    publisher = FakePublisher()
    publish_run(out_dir, state_path, publisher, link_card=lambda url: f"card for {url}")

    assert publisher.posts == [(
        "The House is not scheduled to meet the week of Nov. 23.\nSource: House majority leader's floor schedule\n"
        "yeasandnaysdata.com/notes/", "https://yeasandnaysdata.com/notes/")]
    assert publisher.cards == ["card for https://yeasandnaysdata.com/notes/"]
    assert bot_state.load(state_path)["notes"] == ["2026-11-11:house:https://www.majorityleader.gov/schedule"]

    # Its text fixed later: not posted again. Tomorrow's note waits for its date.
    write_notes(tmp_path, [{**NOTE, "text": "The House is not scheduled to meet the week of Nov. 23, 2026."},
                           {**NOTE, "date": "2026-11-12", "text": "Tomorrow's note."}])
    again = FakePublisher()
    publish_run(out_dir, state_path, again)
    assert again.posts == []
    publish_run(out_dir, state_path, again, today="2026-11-12")
    assert [text.split("\n")[0] for text, _ in again.posts] == ["Tomorrow's note."]


def test_a_note_waits_until_the_notes_page_shows_it(out_dir, tmp_path):
    state_path = tmp_path / "state.json"
    bot_state.save({**VOTED, "notes": []}, state_path)
    write_notes(tmp_path, [NOTE])
    seen = []
    publisher = FakePublisher()
    publish_run(out_dir, state_path, publisher, page_shows=lambda url, text: seen.append((url, text)) and False)
    assert publisher.posts == []
    assert seen == [("https://yeasandnaysdata.com/notes/", NOTE["text"])]
    assert bot_state.load(state_path)["notes"] == []


def test_a_note_already_on_bluesky_or_too_old_is_handled_without_posting(out_dir, tmp_path):
    state_path = tmp_path / "state.json"
    bot_state.save({**VOTED, "notes": []}, state_path)
    write_notes(tmp_path, [NOTE, {**NOTE, "date": "2026-11-01", "url": "https://www.senate.gov/"}])
    publisher = FakePublisher(headlines={NOTE["text"]})
    publish_run(out_dir, state_path, publisher)
    assert publisher.posts == []
    assert bot_state.load(state_path)["notes"] == ["2026-11-01:house:https://www.senate.gov/",
                                                   "2026-11-11:house:https://www.majorityleader.gov/schedule"]


def test_first_run_with_notes_marks_those_on_file_handled(out_dir, tmp_path):
    state_path = tmp_path / "state.json"
    bot_state.save(VOTED, state_path)
    write_notes(tmp_path, [NOTE])
    publisher = FakePublisher()
    publish_run(out_dir, state_path, publisher)
    assert publisher.posts == []
    assert bot_state.load(state_path)["notes"] == ["2026-11-11:house:https://www.majorityleader.gov/schedule"]
    assert bot.init(state_path, out_dir)["notes"] == ["2026-11-11:house:https://www.majorityleader.gov/schedule"]


def test_page_has_reads_the_page_with_entities_decoded(monkeypatch, capsys):
    import httpx

    import yan.http

    pages = {"https://yeasandnaysdata.com/notes/": (200, "<p>The House&#39;s schedule &amp; more</p>"),
             "https://yeasandnaysdata.com/missing/": (404, "")}
    monkeypatch.setattr(yan.http, "get_on_host", lambda url, **kw: httpx.Response(
        pages[url][0], text=pages[url][1], request=httpx.Request("GET", url)))
    assert bot.page_has("https://yeasandnaysdata.com/notes/", "The House's schedule & more")
    assert not bot.page_has("https://yeasandnaysdata.com/notes/", "Another note")
    assert not bot.page_has("https://yeasandnaysdata.com/missing/", "anything")
    assert "HTTP 404" in capsys.readouterr().out
