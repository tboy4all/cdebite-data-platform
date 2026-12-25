"""Extract one Supabase table for one Airflow data interval."""

from datetime import datetime, timedelta

import psycopg
import pyarrow as pa
import pyarrow.compute as pc
from psycopg import sql
from psycopg.types.string import TextLoader

SCHEMA = "cde_capstone_project"
# Re-read the hour before the window: catches late commits.
LOOKBACK = timedelta(hours=1)

# Table -> column that tells us a row changed. None = no such column -> full load.
TABLES: dict[str, str | None] = {
    "orders": "updated_at",
    "payments": "updated_at",
    "users": "updated_at",
    "restaurants": "updated_at",
    "order_items": "created_at",  # assumption: line items never change after creation
    "couriers": None,  # no updated_at -> full load + dbt snapshot for history
}

# Postgres type OID -> fixed Arrow type, so every day's file has the SAME schema.
# Any type not listed here is stored as a string.
PG_TO_ARROW = {
    16: pa.bool_(),  # boolean
    21: pa.int64(),  # smallint
    23: pa.int64(),  # integer
    20: pa.int64(),  # bigint
    1700: pa.decimal128(38, 9),  # numeric
    1184: pa.timestamp("us", tz="UTC"),  # timestamp with time zone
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
    """Rows changed in [start - LOOKBACK, end). The upper bound is EXCLUSIVE (<), so
    a row exactly on the boundary belongs to the next window."""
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

    # Take each column's type from Postgres, not from the values.
    with conn.cursor() as cur:
        # Values are passed as parameters: never string-formatted SQL.
        cur.execute(query, params)
        columns = [
            (d.name, PG_TO_ARROW.get(d.type_code, pa.string())) for d in cur.description
        ]
        rows = cur.fetchall()

    return pa.table(
        {
            name: pa.array([r[i] for r in rows], type=arrow_type)
            for i, (name, arrow_type) in enumerate(columns)
        }
    )


def rows_in_window(data: pa.Table, table: str, start: datetime) -> int:
    """How many extracted rows belong to the day itself. extract() also returns rows from
    the LOOKBACK hour (or all history on the first run), and those could hide an empty day."""
    col = TABLES[table]
    if col is None:  # full load: every row counts
        return data.num_rows
    start_value = pa.scalar(start, type=data.schema.field(col).type)
    in_window = pc.greater_equal(data[col], start_value)
    # Summing True/False counts the Trues. The sum of an empty column is None -> 0.
    return pc.sum(in_window).as_py() or 0
