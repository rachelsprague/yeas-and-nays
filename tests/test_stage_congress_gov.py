import json

import pytest

from yan.stage.congress_gov import bill_number, bill_type, congress_number, member_list_rows, parse_actions, parse_bill, parse_summaries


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


@pytest.mark.parametrize("value, expected", [(1, "1"), ("119", "119")])
def test_congress_number_accepts_one_to_three_ascii_digits(value, expected):
    assert congress_number(value) == expected


@pytest.mark.parametrize("value", ["", None, "../1", "1234", "11a", "١١٩"])
def test_congress_number_rejects_anything_else(value):
    with pytest.raises(ValueError, match="congress"):
        congress_number(value)


@pytest.mark.parametrize("value, expected", [("HR", "hr"), ("sjres", "sjres"), ("HConRes", "hconres")])
def test_bill_type_accepts_ascii_letters_and_lowercases(value, expected):
    assert bill_type(value) == expected


@pytest.mark.parametrize("value", ["", None, "../hr", "h r", "hr1", "abcdefghi", "ｈｒ"])
def test_bill_type_rejects_anything_else(value):
    with pytest.raises(ValueError, match="bill type"):
        bill_type(value)


def test_parse_bill_rejects_a_congress_or_type_that_would_not_be_a_file_name():
    for bill in ({"congress": "../1", "type": "HR", "number": "1"}, {"congress": 119, "type": "h/r", "number": "1"}):
        with pytest.raises(ValueError):
            parse_bill(json.dumps({"bill": bill}).encode(), "x.json")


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


def test_parse_summaries_lowercases_the_bill_type():
    content = json.dumps({"request": {"congress": "119", "billType": "HR", "billNumber": "1"},
                          "summaries": [{}]}).encode()
    assert parse_summaries(content, "x.json")[0]["bill_type"] == "hr"


@pytest.mark.parametrize("parse, key", [(parse_summaries, "summaries"), (parse_actions, "actions")])
@pytest.mark.parametrize("request_fields", [
    {"congress": "../1", "billType": "hr"},
    {"congress": "119", "billType": "h/r"},
])
def test_summaries_and_actions_reject_a_bad_request_congress_or_type(parse, key, request_fields):
    content = json.dumps({"request": {**request_fields, "billNumber": "1"}, key: [{}]}).encode()
    with pytest.raises(ValueError):
        parse(content, "x.json")


@pytest.mark.parametrize("item", [
    {"congress": "../1", "type": "HR", "number": "1"},
    {"congress": 119, "type": "h/r", "number": "1"},
])
def test_member_list_rows_reject_a_bad_congress_or_type(item):
    doc = {"bioguideId": "A1", "sponsoredLegislation": [item]}
    with pytest.raises(ValueError):
        member_list_rows(doc, "x.json", "sponsoredLegislation")


def test_member_list_rows_drops_a_repeat_that_differs_only_in_type_case():
    items = [{"congress": 119, "type": "HR", "number": "1"}, {"congress": 119, "type": "hr", "number": "1"}]
    rows = member_list_rows({"bioguideId": "A1", "sponsoredLegislation": items}, "x.json", "sponsoredLegislation")
    assert [(r["bill_type"], r["bill_number"]) for r in rows] == [("hr", "1")]
