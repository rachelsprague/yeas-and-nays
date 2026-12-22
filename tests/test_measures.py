import pytest

from yan.measures import bill_label, parse_amended_measure, parse_measure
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


def test_bill_label_is_the_citation_form():
    assert bill_label("hres", "1655") == "H.Res. 1655"
    assert bill_label("sjres", "98") == "S.J.Res. 98"
    assert bill_label("hr", "1013") == "H.R. 1013"
