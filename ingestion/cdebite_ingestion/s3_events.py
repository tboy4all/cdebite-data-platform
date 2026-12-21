"""Copy one day of a source Parquet dataset (course account) into our raw bucket,
adding load metadata. Reads with SOURCE credentials, writes with PLATFORM ones:
the two accounts can't see each other, so no server-side copy is possible."""

import io
from datetime import date

import pyarrow as pa
import pyarrow.parquet as pq

DATASETS = ("app_events", "driver_gps_pings")


def day_prefix(dataset: str, day: date) -> str:
    # Source layout: cdebite/<dataset>/year=YYYY/month=MM/day=DD/part-*.parquet
    return f"cdebite/{dataset}/year={day:%Y}/month={day:%m}/day={day:%d}/"


def extract_day(src_s3, bucket: str, dataset: str, day: date) -> pa.Table | None:
    """Read EVERY Parquet part for the day (today there's one; tomorrow there may be more).
    Returns None if the day doesn't exist in the source (e.g. after Oct 31)."""
    keys = [
        obj["Key"]
        for page in src_s3.get_paginator("list_objects_v2").paginate(
            Bucket=bucket, Prefix=day_prefix(dataset, day)
        )
        for obj in page.get("Contents", [])
        if obj["Key"].endswith(".parquet")
    ]
    if not keys:
        return None
    tables = [
        pq.read_table(
            io.BytesIO(src_s3.get_object(Bucket=bucket, Key=k)["Body"].read())
        )
        for k in sorted(keys)
    ]
    return pa.concat_tables(tables)
