"""cdebite_pipeline: every day, for every source: extract -> raw S3 -> Snowflake RAW.
Airflow only ORCHESTRATES. Each task runs our CLI in the isolated ingestion venv
($INGESTION_PYTHON), so this file imports nothing heavy and parses in milliseconds."""

from datetime import date, datetime, timedelta, timezone
from airflow.timetables.interval import CronDataIntervalTimetable

from airflow.sdk import dag, task

PG_TABLES = ["orders", "payments", "users", "restaurants", "order_items", "couriers"]
S3_DATASETS = ["app_events", "driver_gps_pings"]
SHEETS = [
    "courier_shifts_incentives",
    "marketing_campaigns_promos",
    "restaurant_commission_contracts",
    "support_refunds_disputes",
]

START = datetime(2026, 10, 1, tzinfo=timezone.utc)
# The source is a fixed snapshot: events end Oct 31, the last restaurant update is Nov 11.
# In a live system you'd remove END and let the DAG run forever.
END = datetime(2026, 11, 12, tzinfo=timezone.utc)
EVENTS_LAST_DAY = date(2026, 10, 31)

CLI = '"$INGESTION_PYTHON" -m cdebite_ingestion'

default_args = {
    "retries": 2,  # transient failures (DNS, throttling) heal themselves
    "retry_delay": timedelta(minutes=1),
    "retry_exponential_backoff": True,  # 1 min, then ~2 min: give the outage time to pass
}


@dag(
    dag_id="cdebite_pipeline",
    # schedule="@daily",
    # Explicit DATA-INTERVAL timetable: each run covers [00:00, next 00:00) UTC and is named
    # by the interval's start. (Airflow 3's default cron timetable has no interval.)
    schedule=CronDataIntervalTimetable("0 0 * * *", timezone="UTC"),
    start_date=START,
    end_date=END,
    catchup=True,  # create a run for every past day -> this IS our backfill
    max_active_runs=1,  # days run in order: the initial load finishes before day 2 starts
    max_active_tasks=6,  # each task is a Python process; cap RAM use on a laptop
    default_args=default_args,
    tags=["cdebite"],
)
def cdebite_pipeline():
    # @task.bash: the function RETURNS a shell command, and Airflow runs it.
    # Parameters named like context variables (data_interval_start, run_id) are filled in by Airflow.

    @task.bash
    def extract_postgres(table: str, data_interval_start=None, run_id=None):
        # The window is always ONE full day from the interval start. We compute the end
        # ourselves, so a manual or test run (where Airflow 3 gives start == end) can't empty it.
        start = data_interval_start
        end = start + timedelta(days=1)
        cmd = (
            f'{CLI} postgres --table {table} --start "{start.isoformat()}" '
            f'--end "{end.isoformat()}" --run-id "{run_id}"'
        )
        if start == START:
            cmd += " --initial-load"
        return cmd

    @task.bash
    def extract_s3(dataset: str, data_interval_start=None, run_id=None):
        cmd = f'{CLI} s3 --dataset {dataset} --start "{data_interval_start.isoformat()}" --run-id "{run_id}"'
        # Missing files are only OK after the dataset's known end; inside the range they FAIL loudly.
        if data_interval_start.date() > EVENTS_LAST_DAY:
            cmd += " --allow-missing"
        return cmd

    @task.bash
    def extract_sheet(sheet: str, data_interval_start=None, run_id=None):
        return f'{CLI} sheets --sheet {sheet} --start "{data_interval_start.isoformat()}" --run-id "{run_id}"'

    @task.bash
    def load(system: str, dataset: str, data_interval_start=None, run_id=None):
        return (
            f"{CLI} load --system {system} --dataset {dataset} "
            f'--start "{data_interval_start.isoformat()}" --run-id "{run_id}"'
        )

    # One extract -> load chain per dataset. The chains are independent, so they run in parallel.
    # .override(task_id=...) gives each copy of a task a unique, readable name in the UI.
    for t in PG_TABLES:
        extract_postgres.override(task_id=f"extract_postgres_{t}")(t) >> load.override(
            task_id=f"load_postgres_{t}"
        )("postgres", t)
    for d in S3_DATASETS:
        extract_s3.override(task_id=f"extract_s3_{d}")(d) >> load.override(
            task_id=f"load_s3_{d}"
        )("s3", d)
    for s in SHEETS:
        extract_sheet.override(task_id=f"extract_sheets_{s}")(s) >> load.override(
            task_id=f"load_sheets_{s}"
        )("sheets", s)


cdebite_pipeline()
