"""Extract one Supabase table for one Airflow data interval."""

from datetime import datetime, timedelta

import psycopg
import pyarrow as pa
from psycopg import sql
from psycopg.types.string import TextLoader

SCHEMA = "cde_capstone_project"
LOOKBACK = timedelta(
    hours=1
)  # re-read the hour before the window: catches late commits

# Table -> column that tells us a row changed. None = no such column -> full load.
TABLES: dict[str, str | None] = {
    "orders": "updated_at",
    "payments": "updated_at",
    "users": "updated_at",
    "restaurants": "updated_at",
    "order_items": "created_at",  # assumption: line items never change after creation
    "couriers": None,  # no updated_at -> full load + dbt snapshot for history
}


def connect(creds: dict) -> psycopg.Connection:
    conn = psycopg.connect(
        host=creds["host"],
        port=5432,
        dbname=creds["database_name"],
        user=creds["username"],
        password=creds["password"],
        sslmode="require",
        connect_timeout=15,
    )
    # Return UUID columns as plain strings: pyarrow has no native UUID type.
    conn.adapters.register_loader("uuid", TextLoader)
    return conn


def extract(
    conn: psycopg.Connection,
    table: str,
    start: datetime,
    end: datetime,
    initial_load: bool,
) -> pa.Table:
    """Rows changed in [start - LOOKBACK, end). Upper bound is EXCLUSIVE (<) so
    consecutive windows never overlap on the boundary itself."""
    col = TABLES[table]
    query = sql.SQL("SELECT * FROM {}").format(sql.Identifier(SCHEMA, table))
    params: dict = {}

    if col is not None:
        conditions = [sql.SQL("{} < %(end)s").format(sql.Identifier(col))]
        params["end"] = end
        if not initial_load:  # first run: no lower bound -> picks up all history
            conditions.append(sql.SQL("{} >= %(start)s").format(sql.Identifier(col)))
            params["start"] = start - LOOKBACK
        query += sql.SQL(" WHERE ") + sql.SQL(" AND ").join(conditions)

    with conn.cursor() as cur:
        cur.execute(
            query, params
        )  # values passed as parameters: never string-formatted SQL
        names = [d.name for d in cur.description]
        rows = cur.fetchall()
    return pa.table({name: [r[i] for r in rows] for i, name in enumerate(names)})
