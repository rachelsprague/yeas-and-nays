"""Fail when the hourly data run has stopped.

Only an external scheduler (cron-job.org) starts the "Update vote data"
workflow, and the data check runs only after it. If the dispatches stop (an
expired token, a lapsed account, an outage there), no workflow runs, nothing
fails, and the site keeps serving older data. The watchdog workflow runs this
on GitHub's own schedule over the newest successful data run on main, as
`gh run list --json updatedAt,url` gives it, and fails when that run finished
more than MAX_AGE ago, or when there is none. It checks the run's age, not the
newest vote's: recesses go days without a roll call while the pipeline is
healthy. Standard library only:

    python3 -I scripts/check_pipeline_freshness.py <runs.json>
"""

import json
import os
import sys
from datetime import datetime, timedelta, timezone
from pathlib import Path

# Loose on purpose: GitHub's own schedule, which starts the watchdog, can run
# hours late, and one missed hourly dispatch isn't a stopped scheduler.
MAX_AGE = timedelta(hours=6)


def parse_time(value: str) -> datetime:
    """An Actions API timestamp, e.g. 2026-12-22T21:04:11Z."""
    return datetime.fromisoformat(value.replace("Z", "+00:00"))


def problem(runs: list[dict], now: datetime) -> str | None:
    """Why the data run looks stopped, or None when it's recent enough."""
    if not runs:
        return "No successful data run on main found."
    newest = max(runs, key=lambda run: parse_time(run["updatedAt"]))
    age = now - parse_time(newest["updatedAt"])
    if age <= MAX_AGE:
        return None
    hours = age.total_seconds() / 3600
    limit = MAX_AGE.total_seconds() / 3600
    return (f"The last successful data run on main finished {hours:.1f} hours ago "
            f"(limit {limit:.0f}): {newest['url']}")


def main(path: str, now: datetime | None = None) -> int:
    runs = json.loads(Path(path).read_text())
    message = problem(runs, now or datetime.now(timezone.utc))
    if message is None:
        print("The data run is recent.")
        return 0
    # Escaped so the message stays one workflow command.
    escaped = message.replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")
    print("::error title=Data run stopped::" + escaped)
    if summary := os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(summary, "a") as f:
            f.write("### Data run stopped\n\n" + message + "\n\n"
                    "Check the cron-job.org dispatch and its GitHub token.\n")
    return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1]))
