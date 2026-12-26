"""Failure alerts. Airflow calls notify_slack_failure when a task fails for good.
Airflow puts the plugins folder on Python's path, so any DAG can import this file."""

import logging
import os
import subprocess

log = logging.getLogger(__name__)


def _escape(text: str) -> str:
    # Slack treats & < > as special characters.
    return text.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")


def notify_slack_failure(context) -> None:
    """`context` is a dict Airflow passes in: which task, which run, which error."""
    ti = context["task_instance"]
    interval_start = context.get("data_interval_start")
    day = interval_start.date().isoformat() if interval_start else "n/a"
    error = _escape(str(context.get("exception") or "unknown"))[:300]

    lines = [
        f":red_circle: *{ti.dag_id}* failed",
        f"*Task:* `{ti.task_id}`  (attempt {ti.try_number})",
        f"*Data day:* {day}",
        f"*Error:* {error}",
    ]
    log_url = getattr(ti, "log_url", None)
    if log_url:
        lines.append(f"<{log_url}|Open the task log>")

    # Our CLI does the sending: it already knows how to read secrets from SSM.
    # A list of arguments (no shell) means odd characters in the error can't run as commands.
    # Rule S603 is fine here: the program and command are fixed; only the message text varies.
    try:
        subprocess.run(  # noqa: S603
            [
                os.environ["INGESTION_PYTHON"],
                "-m",
                "cdebite_ingestion",
                "notify",
                "--text",
                "\n".join(lines),
            ],
            check=True,
            capture_output=True,
            text=True,
            timeout=90,
        )
        log.info("Slack alert sent")
    except subprocess.CalledProcessError as exc:
        # A broken alert must not hide the original failure: log it and move on.
        log.error("Slack alert failed: %s", exc.stderr[-1000:])
    except Exception:
        log.exception("Slack alert failed")
