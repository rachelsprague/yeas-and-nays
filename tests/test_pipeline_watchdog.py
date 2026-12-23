import importlib.util
import json
from datetime import datetime, timezone
from pathlib import Path

import pytest
import yaml

ROOT = Path(__file__).resolve().parent.parent
SCRIPT = ROOT / "scripts" / "check_pipeline_freshness.py"
WORKFLOW = ROOT / ".github" / "workflows" / "watchdog.yml"
spec = importlib.util.spec_from_file_location("check_pipeline_freshness", SCRIPT)
cpf = importlib.util.module_from_spec(spec)
spec.loader.exec_module(cpf)

NOW = datetime(2026, 12, 22, 18, 0, tzinfo=timezone.utc)
URL = "https://github.com/example/repo/actions/runs/1"


def run(updated_at):
    return {"updatedAt": updated_at, "url": URL}


@pytest.fixture
def check(tmp_path, monkeypatch, capsys):
    """Run the script over runs; returns its exit code, output and job summary."""
    def check(*runs):
        path = tmp_path / "runs.json"
        path.write_text(json.dumps(list(runs)))
        summary = tmp_path / "summary.md"
        summary.write_text("")
        monkeypatch.setenv("GITHUB_STEP_SUMMARY", str(summary))
        code = cpf.main(str(path), now=NOW)
        return code, capsys.readouterr().out, summary.read_text()
    return check


def test_a_recent_run_passes(check):
    code, out, summary = check(run("2026-12-22T17:05:00Z"))
    assert code == 0
    assert "recent" in out
    assert summary == ""


def test_a_run_exactly_at_the_limit_passes(check):
    code, _, _ = check(run("2026-12-22T12:00:00Z"))
    assert code == 0


def test_an_old_run_fails_with_its_age_and_link(check):
    code, out, summary = check(run("2026-12-22T09:30:00Z"))
    assert code == 1
    assert out.startswith("::error title=Data run stopped::")
    assert "8.5 hours ago" in out
    assert URL in out
    assert "8.5 hours ago" in summary
    assert "Check the cron-job.org dispatch and its GitHub token." in summary


def test_no_runs_fails(check):
    code, out, summary = check()
    assert code == 1
    assert "No successful data run" in out
    assert "No successful data run" in summary


def test_the_newest_of_several_runs_counts():
    runs = [run("2026-12-21T00:00:00Z"), run("2026-12-22T17:00:00Z")]
    assert cpf.problem(runs, NOW) is None


def test_a_percent_or_line_break_cannot_break_the_annotation(check, monkeypatch):
    monkeypatch.setattr(cpf, "problem", lambda runs, now: "50% stale\r\n::warning::x")
    _, out, _ = check(run("2026-12-22T17:00:00Z"))
    assert out.splitlines()[0].endswith("50%25 stale%0D%0A::warning::x")


def workflow():
    return yaml.safe_load(WORKFLOW.read_text())


def test_workflow_runs_on_githubs_schedule_and_on_demand():
    # PyYAML reads the `on` key as True.
    triggers = workflow()[True]
    assert triggers["schedule"] and "workflow_dispatch" in triggers


def test_workflow_token_can_only_read():
    assert workflow()["permissions"] == {"actions": "read", "contents": "read"}


def test_workflow_lists_successful_data_runs_on_main():
    steps = workflow()["jobs"]["check"]["steps"]
    command = next(step["run"] for step in steps if "gh run list" in step.get("run", ""))
    for flag in ("--workflow pipeline.yml", "--branch main", "--status success",
                 "--json updatedAt,url"):
        assert flag in command
    assert any("check_pipeline_freshness.py" in step.get("run", "") for step in steps)
