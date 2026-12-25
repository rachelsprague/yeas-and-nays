import pytest

from yan.measures import bill_label, find_measures, parse_amended_measure, parse_measure
from yan.stage.run import with_bill


@pytest.mark.parametrize("recorded, expected", [
    ("H R 1013", ("hr", "1013")),
    ("H RES 1655", ("hres", "1655")),
    ("H J RES 7", ("hjres", "7")),
    ("H CON RES 14", ("hconres", "14")),
    ("H.R. 2347", ("hr", "2347")),
    ("S. 5", ("s", "5")),
    ("S 5", ("s", "5")),
    ("S.J.Res. 98", ("sjres", "98")),
    ("S.Con.Res. 7", ("sconres", "7")),
    ("S.Res. 412", ("sres", "412")),
    ("H.R. 999999", ("hr", "999999")),  # six digits is the longest accepted
    ("H R 0001", ("hr", "1")),  # leading zeros dropped: same file name as "H R 1"
    ("S. 007", ("s", "7")),
])
def test_bills_and_resolutions(recorded, expected):
    assert parse_measure(recorded) == expected


@pytest.mark.parametrize("recorded", [
    "PN1129", "PN11-22", "QUORUM", "ADJOURN", "", None,
    "H R ١٢٣",  # Arabic-Indic digits
    "H.R. １２３",  # full-width digits
    "H.R. 1234567",  # longer than any bill number
])
def test_nominations_and_non_measures_have_no_bill(recorded):
    assert parse_measure(recorded) is None


def test_stage_adds_bill_columns_and_keeps_the_recorded_measure():
    votes = with_bill([{"legis_num": "H RES 1655"}, {"legis_num": "QUORUM"}], "legis_num")
    assert votes == [
        {"legis_num": "H RES 1655", "bill_type": "hres", "bill_number": "1655"},
        {"legis_num": "QUORUM", "bill_type": None, "bill_number": None},
    ]


@pytest.mark.parametrize("listed, expected", [
    ("Senate amendment to H.R. 2347", ("hr", "2347")),
    ("Senate Amendment to H.R.1520", ("hr", "1520")),
    ("Senate Amendments to H.R. 4", ("hr", "4")),
    ("House amendment to S. 5", ("s", "5")),
    ("House Amendment to the Senate Amendment to H.R. 1", ("hr", "1")),
    ("Senate amendment to the House amendment to the Senate amendment to S.J.Res. 9", ("sjres", "9")),
])
def test_amendment_between_the_houses_gets_the_bill_it_amends(listed, expected):
    assert parse_amended_measure(listed) == expected


@pytest.mark.parametrize("listed", [
    "H.R. 2347", "S.Amdt. 6883", "Senate amendment to PN1129", "amendment", "", None,
    "Senate amendment to H.R. 1234567",  # number too long
    "Senate amendment to H.R. １２３",  # full-width digits
])
def test_anything_else_is_not_an_amended_measure(listed):
    assert parse_amended_measure(listed) is None


def test_only_floor_items_are_staged_with_the_bill_an_amendment_amends():
    item = {"legis_num": "Senate amendment to H.R. 2347"}
    assert with_bill([dict(item)], "legis_num") == [{**item, "bill_type": None, "bill_number": None}]
    assert with_bill([dict(item)], "legis_num", amended=True) == [{**item, "bill_type": "hr", "bill_number": "2347"}]


@pytest.mark.parametrize("text, expected", [
    # The ways lobbying reports write numbers (examples from LDA filings).
    ("H.R. 1897, The Endangered Species Amendment Act;", [("hr", "1897", None)]),
    ("funding for kidney research H.R.10282 - Expanding Support", [("hr", "10282", None)]),
    ("(HR3149 App Store Accountability Act, HR 6333 Parents Over Platforms Act, S.4349 - Pa",
     [("hr", "3149", None), ("hr", "6333", None), ("s", "4349", None)]),
    ("H.R. 717/S. 4953, the Wildlife Movement", [("hr", "717", None), ("s", "4953", None)]),
    ("HR-349, S-1538 / HR 3112, 2026 Farm Bill", [("hr", "349", None), ("s", "1538", None), ("hr", "3112", None)]),
    ("SECURE Act (H. R. 1777), SECURE Act (S.1561)", [("hr", "1777", None), ("s", "1561", None)]),
    ("Elections Act (HR 8988/S 4666)", [("hr", "8988", None), ("s", "4666", None)]),
    ("issues related to H.R 1 provisions", [("hr", "1", None)]),
    # A possessive "'s 10" isn't S. 10.
    ("provisions of H.R. 1's 10 year schedule", [("hr", "1", None)]),
    ("H.Con.Res. 14, the Resolution on the Budget", [("hconres", "14", None)]),
    ("pursuant to title II of H. Con. Res. 1", [("hconres", "1", None)]),
    ("H.J. Res. 61, which seeks", [("hjres", "61", None)]),
    ("S.J.Res. 7; H.Res. 12; S.Res. 9", [("sjres", "7", None), ("hres", "12", None), ("sres", "9", None)]),
    ("HRES 5 and SCONRES 3", [("hres", "5", None), ("sconres", "3", None)]),
    # Each once, in order of first mention.
    ("H.R. 1; HR 1; S. 2; H.R.1", [("hr", "1", None), ("s", "2", None)]),
    # A Congress named right after the number goes with it.
    ("H.R. 5376 (117th Congress) and H.R. 5376", [("hr", "5376", 117), ("hr", "5376", None)]),
    ("S. 12, 118th Congress", [("s", "12", 118)]),
    # Only the number right after a prefix.
    ("H.R. 1, 2 and 3", [("hr", "1", None)]),
    # A comma or period after the number ends it when no digit follows.
    ("see H.R. 12. Also S. 7, S.8", [("hr", "12", None), ("s", "7", None), ("s", "8", None)]),
    ("H.R. 007", [("hr", "7", None)]),
])
def test_find_measures_reads_numbers_as_filers_write_them(text, expected):
    assert find_measures(text) == expected


@pytest.mark.parametrize("text", [
    "numerical cap on H-2B temporary worker visas",  # letter-hyphen forms are left alone
    "H-1477",
    "under 26 U.S.C. 45 and U.S. 1",  # S after a period
    "Form S-1 registration statements; Forms S-3",  # securities filings
    "s. 12 and hr 5",  # lower case
    "H.R. 123456",  # longer than any bill number
    "H.R. 12a",  # followed by a letter
    "S 1,000 members",  # a figure with a thousands comma
    "HR 1.5 percent",  # a decimal
    "H.R. １２３",  # full-width digits
    "SS 12, US 5, HRS 7",
    "", None,
])
def test_find_measures_skips_what_isnt_a_measure(text):
    assert find_measures(text) == []


def test_bill_label_is_the_citation_form():
    assert bill_label("hres", "1655") == "H.Res. 1655"
    assert bill_label("sjres", "98") == "S.J.Res. 98"
    assert bill_label("hr", "1013") == "H.R. 1013"
