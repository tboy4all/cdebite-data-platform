"""cdebite_pipeline: every day, for every source: extract -> raw S3 -> Snowflake RAW,
then, once ALL loads succeed: dbt source freshness -> dbt build.
Airflow only ORCHESTRATES. Ingestion tasks run our CLI in the isolated ingestion venv
($INGESTION_PYTHON) and dbt tasks run in the isolated dbt venv, so this file imports
nothing heavy and parses in milliseconds."""

from datetime import UTC, date, datetime, timedelta

from airflow.sdk import dag, task
from airflow.timetables.interval import CronDataIntervalTimetable
from cdebite_alerts import notify_slack_failure  # airflow/plugins/cdebite_alerts.py

PG_TABLES = ["orders", "payments", "users", "restaurants", "order_items", "couriers"]
S3_DATASETS = ["app_events", "driver_gps_pings"]
SHEETS = [
    "courier_shifts_incentives",
    "marketing_campaigns_promos",
    "restaurant_commission_contracts",
    "support_refunds_disputes",
]

START = datetime(2026, 10, 1, tzinfo=UTC)
# The source is a fixed snapshot: events end Oct 31, the last restaurant update is Nov 11.
# In a live system you'd remove END and let the DAG run forever.
END = datetime(2026, 11, 12, tzinfo=UTC)
EVENTS_LAST_DAY = date(2026, 10, 31)

# 0-row guard. These tables get new rows every trading day, so an empty day means something
# broke. users and restaurants are NOT here: a day without changes is normal for them.
DAILY_TABLES = {"orders", "payments", "order_items"}
# Reloaded in full every day, so never legitimately empty, whatever the date.
FULL_LOAD_TABLES = {"couriers"}

CLI = '"$INGESTION_PYTHON" -m cdebite_ingestion'
# Fetches the Snowflake key from SSM, runs dbt, deletes the key. See dbt/run_dbt.sh.
DBT = "bash /opt/cdebite/dbt/run_dbt.sh"

default_args = {
    "retries": 2,  # transient failures (DNS, throttling) heal themselves
    "retry_delay": timedelta(minutes=1),
    "retry_exponential_backoff": True,  # 1 min, then ~2 min: give the outage time to pass
    # Runs only when a task has used up ALL its retries, so self-healed blips stay quiet.
    "on_failure_callback": notify_slack_failure,
}


@dag(
    dag_id="cdebite_pipeline",
    # Explicit DATA-INTERVAL timetable: each run covers [00:00, next 00:00) UTC and is named
    # by the interval's start. (Airflow 3's default cron timetable has no interval.)
    schedule=CronDataIntervalTimetable("0 0 * * *", timezone="UTC"),
    start_date=START,
    end_date=END,
    catchup=True,  # create a run for every past day -> this IS our backfill
    # Days run in order, and two dbt builds can never rebuild the same tables at once.
    max_active_runs=1,
    max_active_tasks=6,  # each task is a Python process; cap RAM use on a laptop
    default_args=default_args,
    tags=["cdebite"],
)
def cdebite_pipeline():
    # @task.bash: the function RETURNS a shell command, and Airflow runs it.
    # Airflow fills in parameters named like context variables (data_interval_start, run_id).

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
        must_have_rows = table in FULL_LOAD_TABLES or (
            table in DAILY_TABLES and start.date() <= EVENTS_LAST_DAY
        )
        if must_have_rows:
            cmd += " --require-rows"
        return cmd

    @task.bash
    def extract_s3(dataset: str, data_interval_start=None, run_id=None):
        cmd = (
            f"{CLI} s3 --dataset {dataset} "
            f'--start "{data_interval_start.isoformat()}" --run-id "{run_id}"'
        )
        # Missing files are only OK after the dataset's known end; before it they FAIL loudly.
        if data_interval_start.date() > EVENTS_LAST_DAY:
            cmd += " --allow-missing"
        return cmd

    @task.bash
    def extract_sheet(sheet: str, data_interval_start=None, run_id=None):
        return (
            f"{CLI} sheets --sheet {sheet} "
            f'--start "{data_interval_start.isoformat()}" --run-id "{run_id}"'
        )

    @task.bash
    def load(system: str, dataset: str, data_interval_start=None, run_id=None):
        return (
            f"{CLI} load --system {system} --dataset {dataset} "
            f'--start "{data_interval_start.isoformat()}" --run-id "{run_id}"'
        )

    # retries=1: one retry covers a network blip. A failed data test fails again every time,
    # so more retries would only burn Snowflake credits.
    # execution_timeout: with max_active_runs=1, one hung task would block every later day.
    @task.bash(retries=1, execution_timeout=timedelta(minutes=30))
    def dbt(command: str):
        return f"{DBT} {command}"

    # One extract -> load chain per dataset. The chains are independent, so they run in parallel.
    # .override(task_id=...) gives each copy of a task a unique, readable name in the UI.
    # We collect every load task, because dbt must wait for all of them.
    loads = []

    for t in PG_TABLES:
        extracted = extract_postgres.override(task_id=f"extract_postgres_{t}")(t)
        loaded = load.override(task_id=f"load_postgres_{t}")("postgres", t)
        extracted >> loaded
        loads.append(loaded)

    for d in S3_DATASETS:
        extracted = extract_s3.override(task_id=f"extract_s3_{d}")(d)
        loaded = load.override(task_id=f"load_s3_{d}")("s3", d)
        extracted >> loaded
        loads.append(loaded)

    for s in SHEETS:
        extracted = extract_sheet.override(task_id=f"extract_sheets_{s}")(s)
        loaded = load.override(task_id=f"load_sheets_{s}")("sheets", s)
        extracted >> loaded
        loads.append(loaded)

    freshness = dbt.override(task_id="dbt_source_freshness")("source freshness")
    # `build` runs models, snapshots and tests together in dependency order, so
    # snap_couriers runs here every day. No separate `dbt snapshot` task is needed.
    build = dbt.override(task_id="dbt_build")("build")

    # Fan-in. The default trigger rule is all_success: if even one load fails, dbt does not
    # run, and the marts keep yesterday's complete data instead of mixing old and new.
    loads >> freshness >> build


cdebite_pipeline()
