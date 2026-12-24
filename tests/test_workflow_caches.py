"""The site deploy and the data check restore no cache another workflow could save.

The pipeline's update job runs third-party code (ingest, dbt) on main, and code in
a job on main can write cache entries that every workflow on main restores.
"""

from pathlib import Path

import pytest
import yaml

WORKFLOWS = Path(__file__).resolve().parent.parent / ".github" / "workflows"


def steps(workflow):
    jobs = yaml.safe_load((WORKFLOWS / workflow).read_text())["jobs"]
    for spec in jobs.values():
        yield from spec.get("steps", [])


def using(workflow, action):
    return [s for s in steps(workflow) if s.get("uses", "").startswith(f"{action}@")]


@pytest.mark.parametrize("workflow", ["site.yml", "data-check.yml"])
def test_no_gem_cache(workflow):
    [ruby] = using(workflow, "ruby/setup-ruby")
    assert ruby["with"]["bundler-cache"] is False
    assert not using(workflow, "actions/cache")
    assert not using(workflow, "actions/cache/restore")


@pytest.mark.parametrize("workflow", ["site.yml", "data-check.yml"])
def test_gems_install_from_the_lockfile(workflow):
    jobs = yaml.safe_load((WORKFLOWS / workflow).read_text())["jobs"]
    installs = [
        (job, s)
        for job, spec in jobs.items()
        for s in spec.get("steps", [])
        if s.get("run", "").startswith("bundle install")
    ]
    assert installs
    for job, step in installs:
        env = {**jobs[job].get("env", {}), **step.get("env", {})}
        assert env.get("BUNDLE_FROZEN") == "true", job


@pytest.mark.parametrize("workflow", ["site.yml", "data-check.yml"])
def test_no_setup_action_turns_on_a_cache(workflow):
    # setup-node, setup-python and others take a cache input; setup-uv's is enable-cache.
    for step in steps(workflow):
        inputs = step.get("with", {})
        assert "cache" not in inputs, step["uses"]
        assert inputs.get("enable-cache", False) is False, step["uses"]


def test_site_deploy_has_no_uv_cache():
    [uv] = using("site.yml", "astral-sh/setup-uv")
    assert uv["with"]["enable-cache"] is False
