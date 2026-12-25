"""Malformed floor data must warn, never fail the dbt build: the floor schedule is
secondary, and the hourly run stops before export and the bot if a test fails."""

import json
import os
import shutil
import subprocess
import sys
from pathlib import Path

import pytest

from yan.config import REPO_ROOT
from yan.stage import run as stage

HOUSE_ITEM = {
    "congress": "119", "week_date": "2026-11-09", "category": "Items that may be considered",
    "legis_num": "H.R. 1", "floor_text": "Example Act", "bill_type": "hr", "bill_number": "1",
}
MALFORMED = {
    "house_floor_items": [
        {**HOUSE_ITEM, "item_id": "--"},
        {**HOUSE_ITEM, "item_id": None},
        {**HOUSE_ITEM, "item_id": "7", "category": None, "floor_text": None, "bill_type": "zz"},
        {**HOUSE_ITEM, "item_id": "8", "congress": "next", "week_date": "Nov. 16", "category_order": "second"},
    ],
    "senate_floor_actions": [
        {"activity_date": "2026-11-10", "docnum": "--", "status_order": "0",
         "status_text": "Cloture motion presented in Senate."},
        {"activity_date": "11/12", "docnum": None, "status_order": "first", "status_text": None},
        # A measure passed without a roll call whose Congress and date don't parse:
        # senate_floor_actions drops it rather than failing its not-null tests.
        {"congress": "next", "activity_date": "Dec. 2", "docnum": "S. 5", "bill_type": "s", "bill_number": "5",
         "status_order": "0", "status_text": "Passed Senate without amendment by Unanimous Consent."},
    ],
    "senate_session_days": [{"legislative_day": None, "convene_time": "noon", "next_convene_time": "later"}],
    "house_floor_days": [{"legislative_day": "Nov. 13", "convene_time": "10", "finished": "?"}],
    "house_floor_actions": [
        {"congress": "next", "action_time": "noon", "measure_number": "H.R. 1", "bill_type": "hr", "bill_number": "1",
         "action_text": "On passage Passed by voice vote."},
        {"action_text": None},
    ],
    "house_floor_motions": [
        {"congress": "119", "action_id": "1", "action_time": "20251119T10:00:00", "line": "motion",
         "motion": "suspend", "mover": "Guest", "source_file": "house_days/2025-11-19.xml"},
        # A repeated ID, a time that doesn't parse, an unknown kind, and a motion with no member:
        # staging's tests warn, and the mart drops the rows it can't use.
        {"congress": "119", "action_id": "1", "action_time": "noon", "line": "result", "motion": "filibuster",
         "roll_number": "x", "source_file": "house_days/2025-11-19.xml"},
        {"congress": "next", "action_id": "2", "action_time": "20251119T11:00:00", "line": "motion",
         "motion": "suspend", "source_file": "house_days/today.xml"},
    ],
}


@pytest.fixture
def run_results(monkeypatch, tmp_path):
    """dbt's results for the floor models and what they read, on a copy of the project
    whose staged tables are empty except for MALFORMED."""
    shutil.copytree(REPO_ROOT / "transform", tmp_path / "transform",
                    ignore=shutil.ignore_patterns("target", "logs", "dbt_packages"))
    monkeypatch.setattr(stage, "STAGED_DIR", tmp_path / "data" / "staged")
    for name in stage.SCHEMAS:
        stage.write(name, MALFORMED.get(name, []))
    dbt = subprocess.run(
        [str(Path(sys.executable).with_name("dbt")), "build", "--indirect-selection", "buildable",
         "--select", "+path:models/marts/floor", "+votes"],
        cwd=tmp_path / "transform", capture_output=True, text=True, timeout=120,
        env={**os.environ, "DBT_PROFILES_DIR": ".", "DBT_SEND_ANONYMOUS_USAGE_STATS": "false"},
    )
    assert dbt.returncode == 0, dbt.stdout + dbt.stderr
    results = json.loads((tmp_path / "transform" / "target" / "run_results.json").read_text())["results"]
    return {r["unique_id"]: r for r in results}


def test_malformed_floor_data_warns_and_never_fails_the_build(run_results):
    assert not [uid for uid, r in run_results.items() if r["status"] in ("error", "fail", "skipped")]
    warned = {uid for uid, r in run_results.items() if r["status"] == "warn"}
    assert any("not_null_floor_schedule_title" in uid for uid in warned)
    assert any("accepted_values_floor_schedule_bill_type" in uid for uid in warned)
    assert any("not_null_stg_floor__senate_session_days_convene_time_et" in uid for uid in warned)
    # The House IDs '--' and null, and the Senate docnum '--'.
    # S. 5's line, whose Congress and date don't parse, is dropped, so the mart's
    # not-null tests pass rather than warn or fail.
    not_null = [r for uid, r in run_results.items() if uid.startswith("test.") and "not_null_senate_floor_actions" in uid]
    assert not_null and all(r["status"] == "pass" for r in not_null)
    [ids] = [r for uid, r in run_results.items() if "floor_ids_have_letters_or_digits" in uid]
    assert (ids["status"], ids["failures"]) == ("warn", 3)
    assert any("unique_stg_floor__house_motions_action_id" in uid for uid in warned)
    assert any("accepted_values_stg_floor__house_motions_motion" in uid for uid in warned)
    assert any("not_null_stg_floor__house_motions_action_time_et" in uid for uid in warned)
    # Only the first row is whole: the mart's own tests pass.
    motions = [r for uid, r in run_results.items() if uid.startswith("test.") and "_house_floor_motions_" in uid
               and "stg_" not in uid]
    assert motions and all(r["status"] == "pass" for r in motions)
