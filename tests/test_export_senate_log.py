import json

from export_helpers import _warehouse, _senate_action


def test_run_logs_senate_actions_without_a_roll_call_and_marks_the_vote_path(tmp_path):
    import duckdb

    from yan.export.json_export import run

    warehouse = tmp_path / "warehouse.duckdb"
    _warehouse(warehouse, [])
    con = duckdb.connect(str(warehouse))
    for a in (_senate_action("hr", "1", "2025-01-06"), _senate_action("s", "9", "2025-01-06", method="voice_vote"),
              # Congress.gov only: on the vote path, not in the log
              _senate_action("hr", "1", "2025-01-02", kind="agreed_to", source="congress_gov")):
        con.execute("insert into senate_floor_actions values (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                    [a["action_id"], "x", a["congress"], a["bill_type"], a["bill_number"], a["action_date"],
                     a["kind"], a["method"], a["action_text"], a["title"], a["source"], a["congress_gov_url"]])
    con.execute("insert into senate_floor_log_days values (date '2025-01-06')")
    con.close()
    out = tmp_path / "out"
    out.mkdir()
    # Logged by an earlier export, on a day the floor log on hand no longer covers: kept.
    earlier = {**_senate_action("s", "5", "2024-12-20"), "action_date": "2024-12-20"}
    (out / "senate_floor_actions.json").write_text(json.dumps({"actions": [earlier]}))
    run(warehouse, out)

    actions = json.loads((out / "senate_floor_actions.json").read_text())["actions"]
    assert [a["action_id"] for a in actions] == [
        "119-hr-1:2025-01-06:passed", "119-s-9:2025-01-06:passed", "119-s-5:2024-12-20:passed"]
    assert actions[0] == {
        "action_id": "119-hr-1:2025-01-06:passed", "action_date": "2025-01-06", "congress": 119,
        "bill_type": "hr", "bill_number": "1", "measure_label": "H.R. 1", "title": "A title", "kind": "passed",
        "method": "unanimous_consent", "action_text": "Passed Senate without amendment by Unanimous Consent.",
        "congress_gov_url": "https://www.congress.gov/bill/119th-congress/x/1",
        "floor_log_url": "https://www.senate.gov/legislative/LIS/floor_activity/01_06_2025_Senate_Floor.xml",
        "vote_id": "h119-1-0001"}
    assert actions[1]["vote_id"] is None
    path = json.loads((out / "votes" / "h119-1-0001.json").read_text())["path"]
    passed = next(s for s in path["steps"] if s["key"] == "passed_senate")
    assert (passed["date"], passed["method"]) == ("2025-01-06", "unanimous_consent")


def test_run_logs_voice_vote_confirmations_per_day(tmp_path):
    import duckdb

    from yan.export.json_export import run

    warehouse = tmp_path / "warehouse.duckdb"
    _warehouse(warehouse, [])
    con = duckdb.connect(str(warehouse))
    con.execute("""insert into senate_voice_confirmations values
                   ('pn975:2025-01-06', 119, date '2025-01-06', 'PN975', '183 nominations in the Army', 183, true),
                   ('pn1135:2025-01-06', 119, date '2025-01-06', 'PN1135', 'A, in the Army', 1, true),
                   ('pn1255-6:2025-01-06', 119, date '2025-01-06', 'PN1255-6', 'B, to be Ambassador', 1, false)""")
    con.execute("insert into senate_floor_log_days values (date '2025-01-06'), (date '2025-01-07')")
    con.close()
    out = tmp_path / "out"
    out.mkdir()
    # Logged by an earlier export: Dec. 20 is kept, as the floor log on hand no longer covers
    # it; Jan. 7 is covered and now lists none, so it's dropped.
    earlier = {"date": "2024-12-20", "congress": 118, "nominations": 2, "nominees": 2, "military_nominations": 0,
               "military_nominees": 0, "floor_log_url": "https://www.senate.gov/x"}
    (out / "senate_voice_confirmations.json").write_text(json.dumps(
        {"days": [{**earlier, "date": "2025-01-07"}, earlier]}))
    run(warehouse, out)

    assert json.loads((out / "senate_voice_confirmations.json").read_text())["days"] == [
        {"date": "2025-01-06", "congress": 119, "nominations": 3, "nominees": 185, "military_nominations": 2,
         "military_nominees": 184,
         "floor_log_url": "https://www.senate.gov/legislative/LIS/floor_activity/01_06_2025_Senate_Floor.xml"},
        earlier,
    ]


def test_merge_senate_actions_replaces_logged_entries_on_days_the_floor_log_covers():
    from yan.export.senate_log import merge_senate_actions, senate_action_entry

    logged = [senate_action_entry(_senate_action("s", "1", "2026-12-01"), {}),
              senate_action_entry(_senate_action("s", "2", "2026-11-01"), {})]
    # The Dec. 1 log no longer lists S. 1 (corrected): dropped. Nov. 1 is out of the window: kept.
    merged = merge_senate_actions(logged, [_senate_action("s", "3", "2026-12-01")], {"2026-12-01"},
                                  {(119, "s", "2"): "s119-2-0100"})
    assert [(e["bill_number"], e["vote_id"]) for e in merged] == [("3", None), ("2", "s119-2-0100")]


def test_merge_senate_actions_orders_newest_day_first_then_bills_before_resolutions():
    from yan.export.senate_log import merge_senate_actions

    merged = merge_senate_actions(
        [], [_senate_action("sres", "5", "2026-12-01", kind="agreed_to")]
        + [_senate_action("s", n, "2026-12-01") for n in ("10", "9")]
        + [_senate_action("hr", "4", "2026-12-01"), _senate_action("sres", "1", "2026-12-02", kind="agreed_to")],
        {"2026-12-01", "2026-12-02"}, {})
    assert [e["measure_label"] for e in merged] == ["S.Res. 1", "H.R. 4", "S. 9", "S. 10", "S.Res. 5"]


def test_senate_passages_take_the_latest_passage_and_skip_concurrences():
    from yan.export.senate_log import senate_passages

    passages = senate_passages(
        [_senate_action("hr", "1", "2026-03-01", method="voice_vote"),
         _senate_action("hr", "1", "2026-11-01", kind="concurred")],
        [{**_senate_action("hr", "1", "2026-06-01"), "action_date": "2026-06-01"}])
    assert passages == {(119, "hr", "1"): {"date": "2026-06-01", "method": "unanimous_consent", "unamended": True}}
    amended = {**_senate_action("hr", "2", "2026-06-01"), "action_text": "Passed Senate with an amendment by Voice Vote."}
    assert senate_passages([amended], [])[(119, "hr", "2")]["unamended"] is False
    joint = {**_senate_action("hjres", "3", "2026-06-01"), "action_text": "Joint resolution passed Senate without amendment by Voice Vote."}
    assert senate_passages([joint], [])[(119, "hjres", "3")]["unamended"] is True
