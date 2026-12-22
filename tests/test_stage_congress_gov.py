import json

import pytest

from yan.stage.congress_gov import bill_number, member_list_rows, parse_actions, parse_bill, parse_summaries


@pytest.mark.parametrize("value, expected", [(1, "1"), ("1013", "1013"), (999999, "999999")])
def test_bill_number_accepts_one_to_six_ascii_digits(value, expected):
    assert bill_number(value) == expected


@pytest.mark.parametrize("value", [
    "", None, "../1", "1/2", "12a", "-1", "1.5", " 1", "1234567",
    "١٢٣",  # Arabic-Indic digits
    "１２３",  # full-width digits
])
def test_bill_number_rejects_anything_else(value):
    with pytest.raises(ValueError, match="bill number"):
        bill_number(value)


def test_parse_bill_rejects_a_number_that_would_not_be_a_file_name():
    content = json.dumps({"bill": {"congress": 119, "type": "HR", "number": "../x"}}).encode()
    with pytest.raises(ValueError):
        parse_bill(content, "119/bills/hr1.json")


def test_parse_bill_keeps_a_plain_number():
    content = json.dumps({"bill": {"congress": 119, "type": "HR", "number": 12}}).encode()
    assert parse_bill(content, "119/bills/hr12.json")["bill_number"] == "12"


@pytest.mark.parametrize("parse, key", [(parse_summaries, "summaries"), (parse_actions, "actions")])
def test_summaries_and_actions_reject_a_bad_request_number(parse, key):
    content = json.dumps({"request": {"congress": "119", "billType": "hr", "billNumber": "1/../2"},
                          key: [{}]}).encode()
    with pytest.raises(ValueError):
        parse(content, "x.json")


def test_member_list_rows_reject_a_bad_number():
    doc = {"bioguideId": "A1", "sponsoredLegislation": [{"congress": 119, "type": "HR", "number": "x1"}]}
    with pytest.raises(ValueError):
        member_list_rows(doc, "x.json", "sponsoredLegislation")
