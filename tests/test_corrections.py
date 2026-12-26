import datetime as dt
import importlib.util
import json
import shutil
from pathlib import Path

import duckdb

from export_helpers import _warehouse
from yan.export import corrections
from yan.export.json_export import dumps, merge_corrections, run

# The commit job's data check, a standalone script.
_spec = importlib.util.spec_from_file_location(
    "check_data_artifact", Path(__file__).resolve().parent.parent / "scripts" / "check_data_artifact.py")
check_data_artifact = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(check_data_artifact)
# No network in tests: the check's official-file fetch is tested in test_check_data_artifact.py.
check_data_artifact.check_official = lambda entries, movers=None: []


def check_export(out, committed, committed_votes):
    """The data check's problems with export's corrections in `out`, against `committed` and
    the vote files in `committed_votes`."""
    log, vote_files = out / "corrections.json", sorted((out / "votes").glob("*.json"))
    problems, _ = check_data_artifact.check_corrections(log, committed, {p.stem: p for p in vote_files},
                                                       committed_votes)
    return problems + check_data_artifact.check_vote_corrections(log, vote_files)


def commit(out, committed, committed_votes):
    """What the commit job leaves on main: the corrections log and the vote files."""
    committed.write_bytes((out / "corrections.json").read_bytes())
    shutil.rmtree(committed_votes, ignore_errors=True)
    shutil.copytree(out / "votes", committed_votes)


def doc(positions, **vote):
    counts = {"result": "Passed", "yea_count": 2, "nay_count": 1, "present_count": 0, "not_voting_count": 0}
    return {"vote": {"vote_id": "s119-1-0201", **counts, **vote}, "positions": positions}


BEFORE = {"A": "Yea", "B": "Yea", "C": "Nay"}


def test_an_unchanged_vote_is_not_a_correction():
    # Fields outside the official record (here the bot flag) don't count.
    assert corrections.compare(doc(BEFORE), doc(dict(BEFORE), bot_posts=True)) is None


def test_a_changed_tally_and_position_are_kept_old_and_new():
    after = {**BEFORE, "B": "Nay"}
    assert corrections.compare(doc(BEFORE), doc(after, yea_count=1, nay_count=2, result="Failed")) == {
        "fields": {"result": ["Passed", "Failed"], "yea_count": [2, 1], "nay_count": [1, 2]},
        "positions": {"B": ["Yea", "Nay"]},
    }


def test_a_member_in_only_one_file_counts_only_with_a_changed_tally():
    swapped = {"A": "Yea", "D": "Yea", "C": "Nay"}  # B's ID mapped to D on our side
    assert corrections.compare(doc(BEFORE), doc(swapped)) is None
    added = {**BEFORE, "D": "Nay"}
    assert corrections.compare(doc(BEFORE), doc(added, nay_count=2)) == {
        "fields": {"nay_count": [1, 2]}, "positions": {"D": [None, "Nay"]},
    }


def test_find_skips_new_votes_and_dates_what_changed(tmp_path):
    (tmp_path / "s119-1-0201.json").write_text(dumps(doc(BEFORE)))
    docs = {"s119-1-0201": doc({**BEFORE, "C": "Yea"}), "s119-1-0202": doc(BEFORE)}
    assert corrections.find(tmp_path, docs, "2026-11-28") == [
        {"vote_id": "s119-1-0201", "seen_on": "2026-11-28", "fields": {}, "positions": {"C": ["Nay", "Yea"]}},
    ]


def test_find_logs_nothing_and_warns_when_too_many_votes_changed(tmp_path, capsys):
    docs = {}
    for roll in range(corrections.MAX_VOTES + 1):
        vote_id = f"s119-1-{roll:04d}"
        (tmp_path / f"{vote_id}.json").write_text(dumps(doc(BEFORE)))
        docs[vote_id] = doc({**BEFORE, "C": "Yea"})
    assert corrections.find(tmp_path, docs, "2026-11-28") == []
    assert capsys.readouterr().out.startswith("::warning title=Corrections not logged::6 votes changed")
    # At the limit, all are logged.
    del docs["s119-1-0000"]
    assert len(corrections.find(tmp_path, docs, "2026-11-28")) == corrections.MAX_VOTES


def test_merge_keeps_the_first_date_of_a_change_seen_again():
    first = {"vote_id": "s119-1-0201", "seen_on": "2026-11-28", "fields": {}, "positions": {"C": ["Nay", "Yea"]}}
    again = {**first, "seen_on": "2026-11-29"}
    back = {**first, "seen_on": "2026-12-01", "positions": {"C": ["Yea", "Nay"]}}
    assert merge_corrections([first], [again]) == [first]
    assert merge_corrections([first], [back]) == [first, back]
    # The first change made again after it was undone is a new correction.
    repeat = {**first, "seen_on": "2026-12-02"}
    assert merge_corrections([first, back], [repeat]) == [first, back, repeat]


def test_run_over_the_limit_logs_nothing_and_still_updates_the_files(tmp_path, capsys):
    warehouse, out = tmp_path / "warehouse.duckdb", tmp_path / "out"
    _warehouse(warehouse, [])
    con = duckdb.connect(str(warehouse))
    con.execute(f"""insert into votes (vote_id, chamber, session, roll_number, vote_date, vote_time_et,
                    question, result, yea_count, congress)
                    select 'h119-1-' || lpad(cast(r as varchar), 4, '0'), 'house', 1, r, date '2025-01-03',
                           timestamp '2025-01-03 12:00', 'On Passage', 'Passed', 1, 119
                    from range(2, {corrections.MAX_VOTES + 2}) t(r)""")
    con.close()
    run(warehouse, out, today=dt.date(2026, 11, 27))

    con = duckdb.connect(str(warehouse))
    con.execute("update votes set yea_count = 2")
    con.close()
    run(warehouse, out, today=dt.date(2026, 11, 28))
    assert "Corrections not logged::6 votes changed" in capsys.readouterr().out
    assert json.loads((out / "corrections.json").read_text()) == {"corrections": []}
    assert json.loads((out / "votes" / "h119-1-0001.json").read_text())["vote"]["yea_count"] == 2


def test_run_logs_a_correction_and_keeps_it_on_later_runs(tmp_path):
    warehouse, out = tmp_path / "warehouse.duckdb", tmp_path / "out"
    _warehouse(warehouse, [])
    run(warehouse, out, today=dt.date(2026, 11, 27))
    vote_file = out / "votes" / "h119-1-0001.json"
    assert "corrections" not in json.loads(vote_file.read_text())
    assert json.loads((out / "corrections.json").read_text()) == {"corrections": []}
    committed, committed_votes = tmp_path / "committed_corrections.json", tmp_path / "committed_votes"
    commit(out, committed, committed_votes)

    con = duckdb.connect(str(warehouse))
    con.execute("update votes set result = 'Failed', yea_count = 0")
    con.execute("update positions set position_raw = 'Nay', position = 'no'")
    con.close()
    run(warehouse, out, today=dt.date(2026, 11, 28))
    entry = {"seen_on": "2026-11-28", "fields": {"result": ["Passed", "Failed"], "yea_count": [1, 0]},
             "positions": {"A000001": ["Yea", "Nay"]}}
    assert json.loads(vote_file.read_text())["corrections"] == [entry]
    assert json.loads((out / "corrections.json").read_text()) == {"corrections": [{"vote_id": "h119-1-0001", **entry}]}
    # The commit job's check passes what export writes: the shape, appended to the
    # committed file, each vote file's own entries, and the values the entry records.
    assert check_export(out, committed, committed_votes) == []
    commit(out, committed, committed_votes)

    # A run with nothing new changes no file.
    before = {p: p.read_bytes() for p in out.rglob("*.json")}
    run(warehouse, out, today=dt.date(2026, 11, 29))
    assert {p: p.read_bytes() for p in out.rglob("*.json")} == before
    assert check_export(out, committed, committed_votes) == []
