"""cdebite_alert_test: one task that always fails, to prove that alerts reach Slack.
No schedule: it only runs when you trigger it (`make alert-test`)."""

from datetime import datetime, timezone

from airflow.sdk import dag, task
from cdebite_alerts import notify_slack_failure


@dag(
    dag_id="cdebite_alert_test",
    schedule=None,
    start_date=datetime(2026, 10, 1, tzinfo=timezone.utc),
    catchup=False,
    default_args={"retries": 0, "on_failure_callback": notify_slack_failure},
    tags=["cdebite", "test"],
)
def cdebite_alert_test():
    @task.bash
    def fail_on_purpose():
        return "echo 'Failing on purpose to test the Slack alert' && exit 1"

    fail_on_purpose()


cdebite_alert_test()
