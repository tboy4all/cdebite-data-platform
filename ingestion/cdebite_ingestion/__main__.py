"""CLI entry point. Airflow runs:  $INGESTION_PYTHON -m cdebite_ingestion postgres ...
Airflow passes the window in; the script never calls 'now' to decide what to load.
That's what makes reruns and backfills reproducible."""

import argparse
import json
from datetime import datetime

from . import aws, postgres, raw
from .config import Settings


def run_postgres(args, s: Settings) -> dict:
    creds = aws.get_json_secret(s.supabase_ssm_param, s.source_profile, s.source_region)
    start, end = datetime.fromisoformat(args.start), datetime.fromisoformat(args.end)
    with postgres.connect(creds) as conn:
        table = postgres.extract(conn, args.table, start, end, args.initial_load)
    table = raw.add_load_metadata(
        table, source=f"postgres.{args.table}", run_id=args.run_id
    )
    key = raw.raw_key("postgres", args.table, start.date())
    raw.write_parquet(
        table,
        aws.client("s3", s.platform_profile, s.platform_region),
        s.raw_bucket,
        key,
    )
    return {
        "table": args.table,
        "rows": table.num_rows,
        "key": key,
        "initial_load": args.initial_load,
    }


def main() -> None:
    parser = argparse.ArgumentParser(prog="cdebite_ingestion")
    sub = parser.add_subparsers(dest="command", required=True)

    pg = sub.add_parser("postgres", help="extract one Supabase table for one interval")
    pg.add_argument("--table", required=True, choices=sorted(postgres.TABLES))
    pg.add_argument(
        "--start", required=True, help="ISO timestamp, e.g. 2026-10-02T00:00:00+00:00"
    )
    pg.add_argument("--end", required=True)
    pg.add_argument("--run-id", required=True)
    pg.add_argument("--initial-load", action="store_true")

    args = parser.parse_args()
    result = run_postgres(args, Settings.from_env())
    print(json.dumps(result))  # one JSON line: easy to read in Airflow logs


if __name__ == "__main__":
    main()
