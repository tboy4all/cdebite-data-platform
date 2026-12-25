"""Read-only check: on which days does each Postgres table really have changes?
We use the answer to decide which tables the 0-row guard may cover, and until when.
Run with `make source-check` (it executes inside the Airflow container)."""

from datetime import date, timedelta

from cdebite_ingestion import aws, postgres
from cdebite_ingestion.config import Settings
from psycopg import sql

FIRST, LAST = date(2026, 10, 1), date(2026, 10, 31)
october = [FIRST + timedelta(days=i) for i in range((LAST - FIRST).days + 1)]

s = Settings.from_env()
creds = aws.get_json_secret(s.supabase_ssm_param, s.source_profile, s.source_region)

with postgres.connect(creds) as conn:
    for table, col in postgres.TABLES.items():
        if col is None:
            continue  # couriers: full load, no change column
        query = sql.SQL(
            "SELECT ({c} AT TIME ZONE 'UTC')::date, COUNT(*) FROM {t} GROUP BY 1"
        ).format(c=sql.Identifier(col), t=sql.Identifier(postgres.SCHEMA, table))
        per_day = dict(conn.execute(query).fetchall())
        days = [d for d in per_day if d is not None]
        empty = [d.isoformat() for d in october if d not in per_day]
        print(
            f"{table:12} first={min(days)} last={max(days)} "
            f"lowest October day={min(per_day.get(d, 0) for d in october)} "
            f"empty October days={empty or 'none'}"
        )
