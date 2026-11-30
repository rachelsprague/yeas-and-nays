from pathlib import Path

import yaml

WORKFLOW = Path(__file__).resolve().parent.parent / ".github" / "workflows" / "pr-review.yml"


def load():
    workflow = yaml.safe_load(WORKFLOW.read_text())
    # PyYAML reads the bare key `on` as the boolean True.
    return workflow.get("on", workflow.get(True)), workflow["jobs"]["review"]


def test_runs_on_pull_request_only():
    # pull_request_target would hand the repo's secrets to fork PRs.
    triggers, _ = load()
    assert set(triggers) == {"pull_request"}
    # Once per PR: later pushes aren't re-reviewed (CLAUDE.md).
    assert set(triggers["pull_request"]["types"]) == {"opened", "ready_for_review", "reopened"}


def test_skips_forks_drafts_and_dependabot():
    _, job = load()
    clauses = " ".join(job["if"].split()).split(" && ")
    assert clauses == [
        "github.event.pull_request.head.repo.full_name == github.repository",
        "!github.event.pull_request.draft",
        # Dependabot runs get no repo secrets, so the review would fail.
        "github.actor != 'dependabot[bot]'",
    ]
