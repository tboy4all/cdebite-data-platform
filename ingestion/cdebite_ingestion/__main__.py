"""CLI entry point. Airflow runs:  $INGESTION_PYTHON -m cdebite_ingestion <command> ...
Airflow passes the window in; the script never calls 'now' to decide what to load."""

import argparse
import json
from datetime import datetime

from . import aws, postgres, raw, s3_events, sheets, slack, snowflake_loader
from .config import Settings


def run_postgres(args, s: Settings) -> dict:
    creds = aws.get_json_secret(s.supabase_ssm_param, s.source_profile, s.source_region)
    start, end = datetime.fromisoformat(args.start), datetime.fromisoformat(args.end)
    with postgres.connect(creds) as conn:
        table = postgres.extract(conn, args.table, start, end, args.initial_load)
    # Count the day's own rows, and stop BEFORE writing if there must be some.
    window_rows = postgres.rows_in_window(table, args.table, start)
    if args.require_rows:
        raw.require_rows(window_rows, f"postgres.{args.table}", start.date())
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
        "rows_in_window": window_rows,
        "key": key,
        "initial_load": args.initial_load,
    }


def run_s3(args, s: Settings) -> dict:
    day = datetime.fromisoformat(args.start).date()
    src_s3 = aws.client("s3", s.source_profile, s.source_region)
    table = s3_events.extract_day(src_s3, s.source_bucket, args.dataset, day)
    if table is None:
        if not args.allow_missing:
            # Missing data inside the expected range = upstream problem -> fail loudly, Airflow alerts.
            raise FileNotFoundError(f"No source files for {args.dataset} on {day}")
        return {
            "dataset": args.dataset,
            "rows": 0,
            "key": None,
            "note": "no source files (allowed)",
        }
    if not args.allow_missing:
        # The files exist but could still be empty: that is just as wrong as no files.
        raw.require_rows(table.num_rows, f"s3.{args.dataset}", day)
    table = raw.add_load_metadata(
        table, source=f"s3.{args.dataset}", run_id=args.run_id
    )
    key = raw.raw_key("s3", args.dataset, day)
    raw.write_parquet(
        table,
        aws.client("s3", s.platform_profile, s.platform_region),
        s.raw_bucket,
        key,
    )
    return {"dataset": args.dataset, "rows": table.num_rows, "key": key}


def run_sheets(args, s: Settings) -> dict:
    sa_info = aws.get_json_secret(
        f"{s.ssm_prefix}/google/service_account_json",
        s.platform_profile,
        s.platform_region,
    )
    day = datetime.fromisoformat(args.start).date()
    table = sheets.extract(sa_info, args.sheet)
    # A full load of a reference sheet is never legitimately empty, so no flag is needed.
    raw.require_rows(table.num_rows, f"sheets.{args.sheet}", day)
    table = raw.add_load_metadata(
        table, source=f"sheets.{args.sheet}", run_id=args.run_id
    )
    key = raw.raw_key("sheets", args.sheet, day)
    raw.write_parquet(
        table,
        aws.client("s3", s.platform_profile, s.platform_region),
        s.raw_bucket,
        key,
    )
    return {"sheet": args.sheet, "rows": table.num_rows, "key": key}


def run_load(args, s: Settings) -> dict:
    pem = aws.get_secret(
        f"{s.ssm_prefix}/snowflake/loader_private_key",
        s.platform_profile,
        s.platform_region,
    )
    key = raw.raw_key(
        args.system, args.dataset, datetime.fromisoformat(args.start).date()
    )
    with snowflake_loader.connect(s, pem, args.run_id) as conn:
        return snowflake_loader.load_file(conn, args.system, args.dataset, key)


def run_notify(args, s: Settings) -> dict:
    url = aws.get_secret(
        f"{s.ssm_prefix}/slack/webhook_url", s.platform_profile, s.platform_region
    )
    slack.send(url.strip(), args.text)
    return {"slack": "sent"}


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
    pg.add_argument(
        "--require-rows",
        action="store_true",
        help="fail, writing nothing, if the window itself has 0 rows",
    )
    pg.set_defaults(func=run_postgres)

    s3 = sub.add_parser("s3", help="copy one day of a source Parquet dataset")
    s3.add_argument("--dataset", required=True, choices=s3_events.DATASETS)
    s3.add_argument(
        "--start", required=True, help="interval start; only its DATE is used"
    )
    s3.add_argument("--run-id", required=True)
    s3.add_argument(
        "--allow-missing",
        action="store_true",
        help="succeed with 0 rows if the day has no source files",
    )
    s3.set_defaults(func=run_s3)

    sh = sub.add_parser("sheets", help="full load of one Google Sheet")
    sh.add_argument("--sheet", required=True, choices=sorted(sheets.SHEETS))
    sh.add_argument(
        "--start", required=True, help="interval start; its DATE goes in the raw key"
    )
    sh.add_argument("--run-id", required=True)
    sh.set_defaults(func=run_sheets)

    ld = sub.add_parser(
        "load", help="COPY one raw file into Snowflake RAW (idempotent)"
    )
    ld.add_argument("--system", required=True, choices=["postgres", "s3", "sheets"])
    ld.add_argument("--dataset", required=True)
    ld.add_argument(
        "--start", required=True, help="interval start; its DATE selects the file"
    )
    ld.add_argument("--run-id", required=True)
    ld.set_defaults(func=run_load)

    nt = sub.add_parser("notify", help="send one message to the Slack alert channel")
    nt.add_argument("--text", required=True)
    nt.set_defaults(func=run_notify)

    args = parser.parse_args()
    print(
        json.dumps(args.func(args, Settings.from_env()))
    )  # one JSON line for Airflow logs


if __name__ == "__main__":
    main()
