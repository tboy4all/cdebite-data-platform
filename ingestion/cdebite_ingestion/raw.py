"""Everything about how data lands in the raw bucket, shared by all extractors."""

import io
from datetime import date, datetime, timezone

import pyarrow as pa
import pyarrow.parquet as pq


def raw_key(system: str, dataset: str, dt: date) -> str:
    """Deterministic key: built ONLY from what/which-day, never from 'now'.
    A retry of the same run writes the SAME key and overwrites -> idempotent."""
    return f"{system}/{dataset}/dt={dt.isoformat()}/{dataset}.parquet"


def add_load_metadata(table: pa.Table, source: str, run_id: str) -> pa.Table:
    """Append the 3 lineage columns required by the brief to every row."""
    n = table.num_rows
    now = datetime.now(timezone.utc)
    table = table.append_column(
        "_ingested_at", pa.array([now] * n, pa.timestamp("us", tz="UTC"))
    )
    table = table.append_column("_source", pa.array([source] * n, pa.string()))
    table = table.append_column("_run_id", pa.array([run_id] * n, pa.string()))
    return table


def write_parquet(table: pa.Table, s3_client, bucket: str, key: str) -> None:
    """0 rows -> DELETE the key instead of writing an empty file (empty Parquet has no
    usable column types). Deleting also removes output from an earlier attempt, so a
    rerun that now finds nothing leaves the same state as a first run: idempotent."""
    if table.num_rows == 0:
        s3_client.delete_object(Bucket=bucket, Key=key)
        return
    buf = io.BytesIO()
    pq.write_table(table, buf, compression="snappy")
    s3_client.put_object(Bucket=bucket, Key=key, Body=buf.getvalue())
