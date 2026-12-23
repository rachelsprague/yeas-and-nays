import datetime as dt
import gzip
import io
import json
import os
import time
import zipfile

import httpx
import pytest

from yan.http import Client
from yan.ingest import billstatus as ingest
from yan.stage import billstatus as stage

TODAY = dt.date(2026, 12, 15)


def action(date, code, kind, text, source="9"):
    return (f"<item><actionDate>{date}</actionDate><text>{text}</text><type>{kind}</type>"
            f"<actionCode>{code}</actionCode><sourceSystem><code>{source}</code>"
            f"<name>x</name></sourceSystem></item>")


def bill_xml(congress, bill_type, number, *actions, introduced="2025-01-09", old_schema=False,
             cosponsors=(), policy_area=None):
    """A BILLSTATUS file; old_schema names the number and type as files not reissued in 3.0 do."""
    num, typ = ("billNumber", "billType") if old_schema else ("number", "type")
    intro = f"<introducedDate>{introduced}</introducedDate>" if introduced else ""
    acts = f"<actions>{''.join(actions)}</actions>" if actions else ""
    # A measure CRS hasn't assigned an area yet has no area name.
    area = f"<policyArea><name>{policy_area}</name></policyArea>" if policy_area else "<policyArea/>"
    return (f"<billStatus><bill><{num}>{number}</{num}><{typ}>{bill_type.upper()}</{typ}>{intro}"
            f"<congress>{congress}</congress>{acts}<cosponsors>{''.join(cosponsors)}</cosponsors>"
            f"{area}</bill></billStatus>").encode()


def cosponsor(bioguide_id, date, withdrawn=None):
    end = f"<sponsorshipWithdrawnDate>{withdrawn}</sponsorshipWithdrawnDate>" if withdrawn else ""
    return f"<item><bioguideId>{bioguide_id}</bioguideId><sponsorshipDate>{date}</sponsorshipDate>{end}</item>"


def zip_of(files: dict[str, bytes]) -> bytes:
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w", zipfile.ZIP_DEFLATED) as z:
        for name, data in files.items():
            z.writestr(name, data)
    return buf.getvalue()


INTRO = action("2025-01-09", "1000", "IntroReferral", "Introduced in House")
PASSED = action("2025-03-01", "8000", "Floor", "Passed/agreed to in House: On passage Passed")
CLERK = action("2025-03-01", "H38310", "Floor", "Motion to reconsider laid on the table", source="2")


# Parse


def test_parse_bill_keeps_library_of_congress_actions_in_order():
    bill = ingest.parse_bill(bill_xml(119, "hr", 7, PASSED, CLERK, INTRO), 119, "hr")
    assert bill == {
        "number": "7",
        "introduced_date": "2025-01-09",
        "actions": [["2025-03-01", "8000", "Floor", "Passed/agreed to in House: On passage Passed"],
                    ["2025-01-09", "1000", "IntroReferral", "Introduced in House"]],
        "cosponsors": [],
        "policy_area": None,
    }


def test_parse_bill_keeps_the_policy_area_for_a_congress_on_the_site():
    assert ingest.parse_bill(bill_xml(119, "hr", 7, INTRO, policy_area=" Health "), 119, "hr")["policy_area"] == "Health"
    assert "policy_area" not in ingest.parse_bill(bill_xml(110, "hr", 7, INTRO, policy_area="Health"), 110, "hr")


def test_parse_bill_keeps_cosponsors_who_have_not_withdrawn():
    # B2 withdrew and signed on again, so is listed twice; C3 withdrew.
    data = bill_xml(119, "s", 7, INTRO, cosponsors=[
        cosponsor("A1", "2025-01-09"), cosponsor("B2", "2025-07-10", withdrawn="2025-07-14"),
        cosponsor("B2", "2025-09-18"), cosponsor("C3", "2025-04-09", withdrawn="2026-02-25")])
    assert ingest.parse_bill(data, 119, "s")["cosponsors"] == [["A1", "2025-01-09"], ["B2", "2025-09-18"]]


def test_parse_bill_leaves_out_cosponsors_for_a_congress_not_on_the_site():
    data = bill_xml(110, "s", 7, INTRO, cosponsors=[cosponsor("A1", "2007-01-09")])
    assert "cosponsors" not in ingest.parse_bill(data, 110, "s")


def test_parse_bill_reads_a_reserved_number_with_no_actions():
    bill = ingest.parse_bill(bill_xml(119, "hr", 2, introduced="2025-01-03"), 119, "hr")
    assert bill == {"number": "2", "introduced_date": "2025-01-03", "actions": [], "cosponsors": [],
                    "policy_area": None}


def test_parse_bill_reads_the_old_schemas_number_and_type():
    bill = ingest.parse_bill(bill_xml(117, "hr", 9, INTRO, old_schema=True), 117, "hr")
    assert bill["number"] == "9" and len(bill["actions"]) == 1


@pytest.mark.parametrize("data, error", [
    (bill_xml(118, "hr", 1), "for"),
    (bill_xml(119, "s", 1), "for"),
    (bill_xml(119, "hr", "1a"), "number"),
    (bill_xml(119, "hr", "1234567"), "number"),
    (b"<billStatus/>", "no <bill>"),
])
def test_parse_bill_refuses_another_measure_or_a_bad_number(data, error):
    with pytest.raises(ValueError, match=error):
        ingest.parse_bill(data, 119, "hr")


def test_parse_bill_accepts_a_six_digit_number():
    assert ingest.parse_bill(bill_xml(119, "hr", "123456", INTRO), 119, "hr")["number"] == "123456"


def test_parse_zip_reads_every_measure_by_number():
    content = zip_of({f"BILLSTATUS-119hr{n}.xml": bill_xml(119, "hr", n, INTRO) for n in (10, 2, 1)})
    assert [b["number"] for b in ingest.parse_zip(content, 119, "hr")] == ["1", "2", "10"]


@pytest.mark.parametrize("files, error", [
    ({"BILLSTATUS-119hr1.xml": bill_xml(119, "hr", 2)}, "holds measure number"),
    ({"BILLSTATUS-119s1.xml": bill_xml(119, "s", 1)}, "unexpected file"),
    ({"../BILLSTATUS-119hr1.xml": bill_xml(119, "hr", 1)}, "unexpected file"),
    ({"BILLSTATUS-119hr1.xml": bill_xml(119, "s", 1)}, "BILLSTATUS-119hr1.xml: .* for"),
])
def test_parse_zip_refuses_a_file_that_isnt_its_measure(files, error):
    with pytest.raises(ValueError, match=error):
        ingest.parse_zip(zip_of(files), 119, "hr")


def test_parse_zip_refuses_a_zip_over_the_size_caps(monkeypatch):
    content = zip_of({f"BILLSTATUS-119hr{n}.xml": bill_xml(119, "hr", n, INTRO) for n in (1, 2)})
    one = len(bill_xml(119, "hr", 1, INTRO))
    monkeypatch.setattr(ingest, "MAX_FILE_BYTES", one - 1)
    with pytest.raises(ValueError, match=f"over {one - 1} bytes"):
        ingest.parse_zip(content, 119, "hr")
    # The total counts the bytes read: each file fits, both together don't.
    monkeypatch.setattr(ingest, "MAX_FILE_BYTES", one)
    monkeypatch.setattr(ingest, "MAX_UNZIPPED_BYTES", one + 10)
    with pytest.raises(ValueError, match="unzipped"):
        ingest.parse_zip(content, 119, "hr")
    monkeypatch.setattr(ingest, "MAX_UNZIPPED_BYTES", 10 * one)
    monkeypatch.setattr(ingest, "MAX_FILES", 1)
    with pytest.raises(ValueError, match="2 files"):
        ingest.parse_zip(content, 119, "hr")


def test_parse_zip_refuses_a_number_listed_twice():
    content = zip_of({"BILLSTATUS-119hr1.xml": bill_xml(119, "hr", 1, INTRO),
                      "BILLSTATUS-119hr01.xml": bill_xml(119, "hr", "01", INTRO)})
    with pytest.raises(ValueError, match="holds measure number"):
        ingest.parse_zip(content, 119, "hr")


def test_parse_zip_turns_a_damaged_stream_into_a_value_error():
    content = bytearray(zip_of({"BILLSTATUS-119hr1.xml": bill_xml(119, "hr", 1, INTRO) * 20}))
    # Garble the deflate stream just after the local header and file name.
    start = 30 + len("BILLSTATUS-119hr1.xml")
    content[start:start + 40] = b"\xff" * 40
    with pytest.raises(ValueError, match="can't be unzipped"):
        ingest.parse_zip(bytes(content), 119, "hr")
    with pytest.raises(ValueError, match="can't be unzipped"):
        ingest.parse_zip(b"not a zip", 119, "hr")


# Which files to fetch


@pytest.fixture
def raw(tmp_path, monkeypatch):
    monkeypatch.setattr(ingest, "DIR", tmp_path)
    monkeypatch.setattr(ingest, "CONGRESS", 119)
    monkeypatch.setattr(ingest, "FIRST_CONGRESS", 116)
    return tmp_path


def save(congress, bill_type, age_days=0, empty=False, cosponsors=True, policy_area=True):
    """A saved file, with one measure unless empty, last written age_days ago. cosponsors
    and policy_area: whether it has those fields (a file written before they were kept
    doesn't); policy_area=None writes the field as null (no area assigned yet)."""
    path = ingest.path_for(congress, bill_type)
    path.parent.mkdir(parents=True, exist_ok=True)
    bills = [] if empty else [{"number": "1", "introduced_date": "2025-01-09", "actions": []}]
    if cosponsors and bills:
        bills[0]["cosponsors"] = []
    if policy_area is not False and bills:
        bills[0]["policy_area"] = "Health" if policy_area else None
    path.write_bytes(gzip.compress(json.dumps({"congress": congress, "bill_type": bill_type,
                                               "bills": bills}).encode()))
    then = time.time() - age_days * 86400
    os.utime(path, (then, then))


def test_to_fetch_starts_with_the_current_congress_then_the_newest_missing_one(raw):
    assert ingest.to_fetch(TODAY) == [(119, t) for t in ingest.BILL_TYPES] + [(118, t) for t in ingest.BILL_TYPES]


def test_to_fetch_refetches_the_current_congress_weekly_and_fills_one_past_congress(raw):
    for t in ingest.BILL_TYPES:
        save(119, t, age_days=8 if t == "hr" else 1)
        save(118, t, age_days=400)
    save(117, "hr")
    assert ingest.to_fetch(TODAY) == [(119, "hr")] + [(117, t) for t in ingest.BILL_TYPES if t != "hr"]


def test_to_fetch_is_empty_once_every_congress_is_saved_and_fresh(raw):
    for c in (116, 117, 118, 119):
        for t in ingest.BILL_TYPES:
            save(c, t, age_days=1 if c == 119 else 900)
    assert ingest.to_fetch(TODAY) == []


def test_to_fetch_checks_a_type_saved_empty_daily(raw):
    for t in ingest.BILL_TYPES:
        save(119, t, age_days=2, empty=t == "sjres")
    for c in (116, 117, 118):
        for t in ingest.BILL_TYPES:
            save(c, t, age_days=900)
    assert ingest.to_fetch(TODAY) == [(119, "sjres")]


def test_to_fetch_refetches_a_file_saved_before_cosponsors_were_kept(raw):
    for t in ingest.BILL_TYPES:
        save(119, t, age_days=1, cosponsors=t != "s", empty=t == "sjres")
        # A past Congress that isn't on the site never has them.
        for c in (116, 117, 118):
            save(c, t, age_days=900, cosponsors=False)
    save(119, "sjres", empty=True)
    assert ingest.to_fetch(TODAY) == [(119, "s")]


def test_to_fetch_refetches_a_file_saved_before_policy_areas_were_kept(raw):
    for t in ingest.BILL_TYPES:
        save(119, t, age_days=1, policy_area=t != "hres")
        for c in (116, 117, 118):
            save(c, t, age_days=900, cosponsors=False, policy_area=False)
    assert ingest.to_fetch(TODAY) == [(119, "hres")]


def test_to_fetch_leaves_a_file_whose_measures_have_no_policy_area_yet(raw):
    # Refetched with areas kept, but CRS hasn't assigned one: null, not missing.
    for t in ingest.BILL_TYPES:
        save(119, t, age_days=1, policy_area=None)
        for c in (116, 117, 118):
            save(c, t, age_days=900, cosponsors=False, policy_area=False)
    assert ingest.to_fetch(TODAY) == []


def test_to_fetch_after_the_next_congress_convenes(raw, monkeypatch):
    # Jan. 10, 2027, CONGRESS bumped to 120: the 120th has nothing saved, and the 119th
    # (ended Jan. 3) is still refetched weekly.
    monkeypatch.setattr(ingest, "CONGRESS", 120)
    for c in (116, 117, 118):
        for t in ingest.BILL_TYPES:
            save(c, t, age_days=900)
    for t in ingest.BILL_TYPES:
        save(119, t, age_days=8 if t == "hr" else 1)
    assert ingest.to_fetch(dt.date(2027, 1, 10)) == [(119, "hr")] + [(120, t) for t in ingest.BILL_TYPES]


def test_a_congress_that_just_ended_is_still_refetched(raw, monkeypatch):
    monkeypatch.setattr(ingest, "CONGRESS", 120)
    assert ingest.is_current(119, dt.date(2027, 2, 1))
    assert not ingest.is_current(119, dt.date(2027, 3, 5))
    assert not ingest.is_current(118, dt.date(2027, 2, 1))


# Fetch


def transport(responses: dict[str, httpx.Response]):
    seen = []

    def handler(request):
        seen.append(str(request.url))
        return responses.get(str(request.url), httpx.Response(404))

    return httpx.MockTransport(handler), seen


def url(congress, bill_type):
    return ingest.ZIP_URL.format(congress=congress, bill_type=bill_type)


def read_saved(congress, bill_type):
    return json.loads(gzip.decompress(ingest.path_for(congress, bill_type).read_bytes()))


def test_ingest_saves_each_zip_and_a_current_congress_missing_type_as_empty(raw, monkeypatch):
    monkeypatch.setattr(ingest, "FIRST_CONGRESS", 119)
    zipped = zip_of({"BILLSTATUS-119hr1.xml": bill_xml(119, "hr", 1, INTRO)})
    mock, seen = transport({url(119, "hr"): httpx.Response(200, content=zipped)})
    with Client(delay=0, transport=mock) as client:
        ingest.ingest(client, TODAY)
    assert len(seen) == len(ingest.BILL_TYPES)
    assert read_saved(119, "hr")["bills"][0]["number"] == "1"
    assert read_saved(119, "sres") == {"congress": 119, "bill_type": "sres", "bills": []}
    assert not (raw / "failed").exists()


def test_ingest_keeps_saved_files_and_waits_a_day_after_a_failure(raw, monkeypatch):
    monkeypatch.setattr(ingest, "FIRST_CONGRESS", 118)
    for t in ingest.BILL_TYPES:
        save(119, t, age_days=1)
    zipped = zip_of({"BILLSTATUS-118hr1.xml": bill_xml(118, "hr", 1, INTRO)})
    # The 118th's hr zip is fine, but a past Congress's missing zip is an error.
    mock, seen = transport({url(118, "hr"): httpx.Response(200, content=zipped)})
    with Client(delay=0, transport=mock) as client:
        ingest.ingest(client, TODAY)
        assert (raw / "failed").exists()
        assert read_saved(118, "hr")["bills"][0]["number"] == "1"
        assert not ingest.path_for(118, "s").exists()
        seen.clear()
        ingest.ingest(client, TODAY)
    assert seen == []


def test_a_404_for_a_type_saved_with_measures_is_a_failure_that_keeps_the_file(raw, monkeypatch):
    monkeypatch.setattr(ingest, "FIRST_CONGRESS", 119)
    for t in ingest.BILL_TYPES:
        save(119, t, age_days=8, empty=t == "sjres")
    zipped = {t: zip_of({f"BILLSTATUS-119{t}1.xml": bill_xml(119, t, 1, INTRO)})
              for t in ingest.BILL_TYPES if t not in ("hr", "sjres")}
    mock, seen = transport({url(119, t): httpx.Response(200, content=z) for t, z in zipped.items()})
    with Client(delay=0, transport=mock) as client:
        ingest.ingest(client, TODAY)
    # hr 404s with measures saved: a failure; its file is kept, and the others still fetched.
    assert len(seen) == len(ingest.BILL_TYPES)
    assert (raw / "failed").exists()
    assert len(read_saved(119, "hr")["bills"]) == 1
    # sjres was saved empty, so its 404 still means none yet.
    assert read_saved(119, "sjres")["bills"] == []


def test_ingest_stops_starting_downloads_when_out_of_time(raw, monkeypatch):
    monkeypatch.setattr(ingest, "FIRST_CONGRESS", 119)
    monkeypatch.setattr(ingest, "RUN_SECONDS", -1)
    mock, seen = transport({})
    with Client(delay=0, transport=mock) as client:
        ingest.ingest(client, TODAY)
    assert seen == []
    assert not (raw / "failed").exists()


def test_ingest_refuses_an_empty_zip_for_a_past_congress(raw, monkeypatch):
    monkeypatch.setattr(ingest, "FIRST_CONGRESS", 118)
    for t in ingest.BILL_TYPES:
        save(119, t, age_days=1)
    mock, _ = transport({url(118, "hr"): httpx.Response(200, content=zip_of({}))})
    with Client(delay=0, transport=mock) as client:
        ingest.ingest(client, TODAY)
    assert (raw / "failed").exists()
    assert not ingest.path_for(118, "hr").exists()


# Stage


def test_stage_reads_measures_and_actions(raw, monkeypatch):
    monkeypatch.setattr(ingest, "FIRST_CONGRESS", 119)
    zipped = zip_of({
        "BILLSTATUS-119hr1.xml": bill_xml(119, "hr", 1, PASSED, INTRO, cosponsors=[cosponsor("A1", "2025-02-03")],
                                          policy_area="Taxation"),
        "BILLSTATUS-119hr2.xml": bill_xml(119, "hr", 2, introduced="2025-01-03"),
    })
    mock, _ = transport({url(119, "hr"): httpx.Response(200, content=zipped)})
    with Client(delay=0, transport=mock) as client:
        ingest.ingest(client, TODAY)
    bills, actions, cosponsors = stage.parse_dir(raw)
    assert bills == [
        {"source_file": "119/hr.json.gz", "congress": "119", "bill_type": "hr", "bill_number": "1",
         "introduced_date": "2025-01-09", "policy_area": "Taxation", "has_policy_areas": True},
        {"source_file": "119/hr.json.gz", "congress": "119", "bill_type": "hr", "bill_number": "2",
         "introduced_date": "2025-01-03", "policy_area": None, "has_policy_areas": True},
    ]
    assert [(a["bill_number"], a["action_code"], a["action_date"]) for a in actions] == [
        ("1", "8000", "2025-03-01"), ("1", "1000", "2025-01-09")]
    assert cosponsors == [{"source_file": "119/hr.json.gz", "congress": "119", "bill_type": "hr",
                           "bill_number": "1", "bioguide_id": "A1", "cosponsored_date": "2025-02-03"}]


@pytest.mark.parametrize("doc, error", [
    ({"congress": "1190", "bill_type": "hr"}, "congress '1190'"),
    ({"congress": "119", "bill_type": "h r"}, "bill type 'h r'"),
    ({"congress": "119", "bill_type": None}, "bill type 'None'"),
])
def test_stage_refuses_a_saved_file_with_a_bad_congress_or_type_and_names_it(raw, doc, error):
    path = raw / "119" / "hr.json.gz"
    path.parent.mkdir()
    path.write_bytes(gzip.compress(json.dumps({**doc, "bills": []}).encode()))
    with pytest.raises(ValueError, match=rf"119/hr\.json\.gz: .*{error}"):
        stage.parse_dir(raw)


@pytest.mark.parametrize("number", ["1234567", "1/2", "", None])
def test_stage_refuses_a_saved_file_with_a_bad_bill_number_and_names_it(raw, number):
    path = raw / "119" / "hr.json.gz"
    path.parent.mkdir()
    doc = {"congress": "119", "bill_type": "hr", "bills": [{"number": number, "introduced_date": "2025-01-09",
                                                           "actions": []}]}
    path.write_bytes(gzip.compress(json.dumps(doc).encode()))
    with pytest.raises(ValueError, match=r"119/hr\.json\.gz: .*bill number"):
        stage.parse_dir(raw)


@pytest.mark.parametrize("congress, bill_type", [("118", "hr"), ("119", "s")])
def test_stage_refuses_a_saved_file_that_disagrees_with_its_path_and_names_it(raw, congress, bill_type):
    path = raw / "119" / "hr.json.gz"
    path.parent.mkdir()
    path.write_bytes(gzip.compress(json.dumps({"congress": congress, "bill_type": bill_type, "bills": []}).encode()))
    with pytest.raises(ValueError, match=r"119/hr\.json\.gz: holds congress"):
        stage.parse_dir(raw)


BILL = {"number": "1", "introduced_date": "2025-01-09", "actions": []}


@pytest.mark.parametrize("doc, error", [
    ([], "the file is not an object"),
    ({"bill_type": "hr", "bills": []}, "the file is missing congress"),
    ({"congress": "119", "bill_type": "hr"}, "the file is missing bills"),
    ({"congress": "119", "bill_type": "hr", "bills": ["1"]}, "a bill is not an object"),
    ({"congress": "119", "bill_type": "hr", "bills": [{"introduced_date": "2025-01-09", "actions": []}]},
     "a bill is missing number"),
    ({"congress": "119", "bill_type": "hr", "bills": None}, "bills is not a list"),
    ({"congress": "119", "bill_type": "hr", "bills": {"1": {}}}, "bills is not a list"),
    ({"congress": "119", "bill_type": "hr", "bills": [BILL | {"actions": None}]}, "a bill's actions is not a list"),
    ({"congress": "119", "bill_type": "hr", "bills": [BILL | {"actions": [["d", "c", "k"]]}]},
     "a bill's actions has an entry that is not a list of 4 values"),
    ({"congress": "119", "bill_type": "hr", "bills": [BILL | {"actions": [5]}]},
     "a bill's actions has an entry that is not a list of 4 values"),
    ({"congress": "119", "bill_type": "hr", "bills": [BILL | {"cosponsors": None}]},
     "a bill's cosponsors is not a list"),
    ({"congress": "119", "bill_type": "hr", "bills": [BILL | {"cosponsors": [["A1"]]}]},
     "a bill's cosponsors has an entry that is not a list of 2 values"),
])
def test_stage_names_the_file_when_a_required_field_is_missing(raw, doc, error):
    path = raw / "119" / "hr.json.gz"
    path.parent.mkdir()
    path.write_bytes(gzip.compress(json.dumps(doc).encode()))
    with pytest.raises(ValueError, match=rf"119/hr\.json\.gz: {error}"):
        stage.parse_dir(raw)


@pytest.mark.parametrize("content", [
    b"not gzip at all",
    gzip.compress(b'{"congress": "119"')[:-8],  # truncated gzip stream
    gzip.compress(b"x" * 50)[:10] + b"\x00\x00\x00garbage" * 3,  # valid header, damaged deflate stream
    gzip.compress(b"{not json"),
    gzip.compress(b""),
])
def test_stage_names_the_file_when_it_is_corrupt_or_not_json(raw, content):
    path = raw / "119" / "hr.json.gz"
    path.parent.mkdir()
    path.write_bytes(content)
    with pytest.raises(ValueError, match=r"119/hr\.json\.gz: can't read the file"):
        stage.parse_dir(raw)


def test_stage_names_the_file_when_a_later_bill_has_a_bad_number(raw):
    path = raw / "119" / "hr.json.gz"
    path.parent.mkdir()
    bills = [{"number": number, "introduced_date": "2025-01-09", "actions": []} for number in ("1", "1/2")]
    path.write_bytes(gzip.compress(json.dumps({"congress": "119", "bill_type": "hr", "bills": bills}).encode()))
    with pytest.raises(ValueError, match=r"119/hr\.json\.gz: .*bill number '1/2'"):
        stage.parse_dir(raw)


def test_stage_refuses_a_file_whose_name_is_not_its_lowercase_type(raw):
    path = raw / "119" / "HR.json.gz"
    path.parent.mkdir()
    path.write_bytes(gzip.compress(json.dumps({"congress": "119", "bill_type": "hr", "bills": []}).encode()))
    with pytest.raises(ValueError, match=r"119/HR\.json\.gz: holds congress"):
        stage.parse_dir(raw)


def test_stage_reads_a_file_saved_without_cosponsors(raw):
    save(118, "hr", cosponsors=False, policy_area=False)
    bills, _, cosponsors = stage.parse_dir(raw)
    assert len(bills) == 1 and cosponsors == []
    assert (bills[0]["policy_area"], bills[0]["has_policy_areas"]) == (None, False)
