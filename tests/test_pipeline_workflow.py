from pathlib import Path

import yaml

WORKFLOW = Path(__file__).resolve().parent.parent / ".github" / "workflows" / "pipeline.yml"
JOBS = yaml.safe_load(WORKFLOW.read_text())["jobs"]
BOT_SECRETS = ("BLUESKY_HANDLE", "BLUESKY_APP_PASSWORD")


def steps_using(action, job=None):
    for name, spec in JOBS.items():
        if job is None or name == job:
            for step in spec["steps"]:
                if step.get("uses", "").startswith(f"{action}@"):
                    yield name, step


def checkouts():
    return steps_using("actions/checkout")


def test_every_job_checks_out():
    assert {name for name, _ in checkouts()} == {"update", "verify", "post", "commit"}


def test_every_checkout_is_mains_tip():
    # Not the dispatch commit: a run queued behind another must start from,
    # and compare against, the data and bot state that run committed.
    for name, step in checkouts():
        assert step.get("with", {}).get("ref") == "main", name


def test_only_commit_can_write():
    assert yaml.safe_load(WORKFLOW.read_text())["permissions"] == {"contents": "read"}
    assert {name for name, spec in JOBS.items() if "permissions" in spec} == {"commit"}
    for name, step in checkouts():
        if name != "commit":
            assert step["with"].get("persist-credentials") is False, name


def test_the_bot_runs_only_in_the_post_job_after_verify():
    text = {name: yaml.safe_dump(spec) for name, spec in JOBS.items()}
    for name in JOBS:
        has_bot = "yan bot run" in text[name] or any(secret in text[name] for secret in BOT_SECRETS)
        assert has_bot == (name == "post"), name
    assert "verify" in JOBS["post"]["needs"]


def test_commit_needs_verify_to_pass():
    assert JOBS["commit"]["if"].endswith("needs.verify.result == 'success'")
    assert set(JOBS["commit"]["needs"]) == {"update", "verify", "post"}


def test_data_is_downloaded_by_the_update_jobs_artifact_id():
    # By ID, so a later job's upload under the same name can't stand in for what verify checked.
    downloads = list(steps_using("actions/download-artifact"))
    assert {name for name, _ in downloads} == {"verify", "post", "commit"}
    for name, step in downloads:
        assert "name" not in step["with"], name
        ids = step["with"]["artifact-ids"]
        assert ids in ("${{ needs.update.outputs.artifact-id }}", "${{ needs.post.outputs.state-artifact-id }}")
        if ids.startswith("${{ needs.post"):
            assert name == "commit" and step["with"]["path"].endswith("/data/bot")


def test_commit_checks_offline():
    runs = [step.get("run", "") for step in JOBS["commit"]["steps"]]
    assert any("check_data_artifact.py --offline" in run for run in runs)
    runs = [step.get("run", "") for step in JOBS["verify"]["steps"]]
    assert any("check_data_artifact.py \"$DATA\"" in run for run in runs)


def test_the_state_is_saved_whenever_the_bot_started():
    # Even if the bot failed, or the job was cancelled or timed out partway: posts already made
    # must not be posted again.
    [upload] = [step for step in JOBS["post"]["steps"] if step.get("name") == "Upload state"]
    assert upload["if"] == "always() && steps.bot.outcome != 'skipped'"


def test_commit_takes_only_a_numeric_state_artifact_id():
    steps = JOBS["commit"]["steps"]
    names = [step.get("name") for step in steps]
    check = steps[names.index("Check state artifact ID")]
    assert names.index("Check state artifact ID") < names.index("Download state")
    assert check["env"]["STATE_ID"] == "${{ needs.post.outputs.state-artifact-id }}"
    # Passed through the environment, never interpolated into the script.
    assert "${{" not in check["run"] and "^[0-9]+$" in check["run"]


def test_the_post_job_runs_the_lockfile_as_is():
    assert JOBS["post"]["env"] == {"UV_NO_DEV": "1", "UV_NO_GROUP": "pipeline", "UV_LOCKED": "1"}


def test_the_pipeline_group_is_installed_by_default_but_not_by_the_post_job():
    # Everything but the bot's own dependencies is in the pipeline group, which a plain `uv sync`
    # (update job, tests, site build) still installs; the post job, which holds the Bluesky
    # credentials, leaves it out through UV_NO_GROUP.
    import tomllib
    from pathlib import Path

    project = tomllib.loads((Path(__file__).parent.parent / "pyproject.toml").read_text())
    assert "pipeline" in project["tool"]["uv"]["default-groups"]
    assert not any(dep.startswith(("dbt", "duckdb", "pyarrow", "defusedxml")) for dep in project["project"]["dependencies"])
    assert JOBS["post"]["env"]["UV_NO_GROUP"] == "pipeline"


def test_the_post_job_restores_no_cache():
    # The update job runs third-party code and saves the uv cache the post job would restore.
    [(_, uv)] = steps_using("astral-sh/setup-uv", "post")
    assert uv["with"]["enable-cache"] is False
    assert not list(steps_using("actions/cache/restore", "post"))
