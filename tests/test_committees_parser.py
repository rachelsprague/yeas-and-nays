import json

import pytest

from yan.stage.committees import parse_committees, parse_dir, parse_memberships

COMMITTEES = [
    {
        "type": "senate",
        "name": "Senate Committee on Examples",
        "url": "https://www.example.senate.gov/",
        "thomas_id": "SSXX",
        "senate_committee_id": "SSXX",
        "jurisdiction": "Examples of every kind.",
        "jurisdiction_source": "https://www.example.senate.gov/about",
        "subcommittees": [
            {"name": "Small Examples", "thomas_id": "14", "phone": "(202) 224-0000"},
            {"name": "Bad ID", "thomas_id": "4"},
        ],
    },
    {"type": "joint", "name": "Joint Committee on Samples", "thomas_id": "JSXX", "subcommittees": None},
    {"type": "house", "name": "No ID"},
]
ROSTERS = {
    "SSXX": [
        {"name": "Pat Example", "party": "majority", "rank": 1, "title": "Chairman", "bioguide": "X000001"},
        {"name": "Sam Sample", "party": "minority", "rank": 1, "title": "Ranking Member", "bioguide": "X000002"},
    ],
    "SSXX14": [{"name": "Pat Example", "party": "majority", "rank": 1, "bioguide": "X000001"}],
    "JSXX": [{"name": "Sam Sample", "party": "minority", "rank": 1, "bioguide": "X000002", "chamber": "house"}],
}


def test_flattens_committees_and_subcommittees(caplog):
    rows = parse_committees(COMMITTEES)

    assert [(r["committee_id"], r["parent_committee_id"]) for r in rows] == [
        ("SSXX", None), ("SSXX14", "SSXX"), ("JSXX", None)]
    assert rows[0] == {
        "committee_id": "SSXX", "parent_committee_id": None, "committee_type": "senate",
        "name": "Senate Committee on Examples", "url": "https://www.example.senate.gov/",
        "minority_url": None, "jurisdiction": "Examples of every kind.",
        "jurisdiction_source": "https://www.example.senate.gov/about",
    }
    # A subcommittee takes its committee's type and keeps its own name.
    assert rows[1]["committee_type"] == "senate"
    assert rows[1]["name"] == "Small Examples"
    assert "malformed ID '4'" in caplog.text
    assert "malformed ID None" in caplog.text


@pytest.mark.parametrize("thomas_id", ["ssxx", "SSX", "XSXX", "SSXX14", 7, ["SSXX"]])
def test_skips_a_malformed_committee_id(thomas_id, caplog):
    assert parse_committees([{"type": "senate", "name": "Odd", "thomas_id": thomas_id}]) == []
    assert "malformed ID" in caplog.text


def test_skips_items_that_are_not_objects(caplog):
    rows = parse_committees(["SSXX", {"type": "house", "name": "H", "thomas_id": "HSXX", "subcommittees": [1]}])
    assert [r["committee_id"] for r in rows] == ["HSXX"]
    assert caplog.text.count("isn't an object") == 2


def test_flattens_memberships():
    rows = parse_memberships(ROSTERS)

    assert rows[0] == {"committee_id": "SSXX", "bioguide_id": "X000001", "side": "majority",
                       "rank": 1, "title": "Chairman", "chamber": None}
    assert [(r["committee_id"], r["bioguide_id"]) for r in rows] == [
        ("SSXX", "X000001"), ("SSXX", "X000002"), ("SSXX14", "X000001"), ("JSXX", "X000002")]
    assert rows[3]["chamber"] == "house"


@pytest.mark.parametrize("committee_id", ["SSXX1", "ssxx", "SSXX145", "../x"])
def test_skips_members_of_a_malformed_committee_id(committee_id, caplog):
    assert parse_memberships({committee_id: ROSTERS["SSXX"]}) == []
    assert "malformed committee ID" in caplog.text


@pytest.mark.parametrize("bioguide", [None, "x000001", "X00001", 123])
def test_skips_a_member_with_a_missing_or_malformed_bioguide_id(bioguide, caplog):
    member = {"name": "Odd", "party": "majority", "rank": 2, "bioguide": bioguide}
    assert parse_memberships({"SSXX": [member]}) == []
    assert "bioguide ID" in caplog.text


def test_a_rank_of_the_wrong_type_is_staged_as_null(caplog):
    member = {"party": "majority", "rank": "first", "bioguide": "X000001", "title": ["Chair"]}
    [row] = parse_memberships({"SSXX": [member]})
    assert row["rank"] is None
    assert row["title"] is None
    assert caplog.text.count("wrong type") == 2


def test_parse_dir_reads_both_files(tmp_path):
    (tmp_path / "committees-current.json").write_text(json.dumps(COMMITTEES))
    (tmp_path / "committee-membership-current.json").write_text(json.dumps(ROSTERS))
    committees, memberships = parse_dir(tmp_path)
    assert len(committees) == 3
    assert len(memberships) == 4


@pytest.mark.parametrize("missing", ["committees-current.json", "committee-membership-current.json"])
def test_parse_dir_stages_nothing_without_both_files(tmp_path, missing, caplog):
    (tmp_path / "committees-current.json").write_text(json.dumps(COMMITTEES))
    (tmp_path / "committee-membership-current.json").write_text(json.dumps(ROSTERS))
    (tmp_path / missing).unlink()
    assert parse_dir(tmp_path) == ([], [])
    assert "no committees staged" in caplog.text


@pytest.mark.parametrize("name, content", [
    ("committees-current.json", {"SSXX": []}),
    ("committee-membership-current.json", []),
])
def test_parse_dir_fails_on_a_file_of_the_wrong_shape(tmp_path, name, content):
    (tmp_path / "committees-current.json").write_text(json.dumps(COMMITTEES))
    (tmp_path / "committee-membership-current.json").write_text(json.dumps(ROSTERS))
    (tmp_path / name).write_text(json.dumps(content))
    with pytest.raises(ValueError, match=name):
        parse_dir(tmp_path)
