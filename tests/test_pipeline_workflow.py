from pathlib import Path

import yaml

WORKFLOW = Path(__file__).resolve().parent.parent / ".github" / "workflows" / "pipeline.yml"


def checkouts():
    jobs = yaml.safe_load(WORKFLOW.read_text())["jobs"]
    for name, job in jobs.items():
        for step in job["steps"]:
            if step.get("uses", "").startswith("actions/checkout@"):
                yield name, step


def test_both_jobs_check_out():
    assert {name for name, _ in checkouts()} == {"update", "commit"}


def test_every_checkout_is_mains_tip():
    # Not the dispatch commit: a run queued behind another must start from,
    # and compare against, the data and bot state that run committed.
    for name, step in checkouts():
        assert step.get("with", {}).get("ref") == "main", name
