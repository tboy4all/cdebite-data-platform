"""Load ONE raw file from the external stage into RAW.<SYSTEM>_<DATASET>, idempotently.
Runs as LOADER_SVC / role LOADER: the only identity allowed to write to RAW."""

import snowflake.connector
from cryptography.hazmat.primitives import serialization

STAGE = "CDEBITE.RAW.RAW_S3_STAGE"
FILE_FORMAT = "CDEBITE.RAW.PARQUET_FORMAT"


def connect(s, private_key_pem: str, run_id: str):
    # The connector wants the key as DER bytes; SSM stores PEM text. Convert in memory.
    key = serialization.load_pem_private_key(private_key_pem.encode(), password=None)
    der = key.private_bytes(
        serialization.Encoding.DER,
        serialization.PrivateFormat.PKCS8,
        serialization.NoEncryption(),
    )
    return snowflake.connector.connect(
        account=s.snowflake_account,
        user=s.snowflake_loader_user,
        role=s.snowflake_loader_role,
        warehouse=s.snowflake_warehouse,
        database=s.snowflake_database,
        schema="RAW",
        private_key=der,
        # Sync queries only: log out cleanly on close.
        enable_server_session_keep_alive_auto_detection=False,
        # QUERY_TAG labels every query with the Airflow run -> traceable in QUERY_HISTORY.
        session_parameters={"QUERY_TAG": f"cdebite-loader:{run_id}"},
    )


def table_name(system: str, dataset: str) -> str:
    """e.g. POSTGRES_ORDERS. SQL can't take a table name as a parameter, so we must put it
    in the text ourselves. Allowing only letters, digits and _ makes SQL injection impossible."""
    name = f"{system}_{dataset}"
    if not (name.isascii() and name.isidentifier()):
        raise ValueError(f"Not a valid table name: {name!r}")
    return name.upper()


def load_file(conn, system: str, dataset: str, key: str) -> dict:
    table = table_name(system, dataset)
    location = f"@{STAGE}/{key}"
    cur = conn.cursor()

    exists = cur.execute(
        "SELECT COUNT(*) FROM INFORMATION_SCHEMA.TABLES "
        "WHERE TABLE_SCHEMA = 'RAW' AND TABLE_NAME = %s",
        (table,),
    ).fetchone()[0]
    file_present = bool(cur.execute(f"LIST {location}").fetchall())

    if not exists:
        if not file_present:
            return {
                "table": table,
                "rows_loaded": 0,
                "note": "no file and no table yet",
            }
        # Create the table from the file's own schema. IGNORE_CASE => TRUE gives UPPERCASE
        # column names, so SQL and dbt never need "quoted" lowercase identifiers.
        # Rule S608 (SQL injection) is fine here: table_name() has already checked the name.
        create_sql = f"""
            CREATE TABLE {table} USING TEMPLATE (
              SELECT ARRAY_AGG(OBJECT_CONSTRUCT(*)) WITHIN GROUP (ORDER BY ORDER_ID)
              FROM TABLE(INFER_SCHEMA(
                LOCATION => '{location}', FILE_FORMAT => '{FILE_FORMAT}', IGNORE_CASE => TRUE)))
            """  # noqa: S608
        cur.execute(create_sql)
        cur.execute(f"ALTER TABLE {table} ADD COLUMN _SOURCE_FILE VARCHAR")
        # New source columns get added automatically on later COPYs, instead of failing.
        cur.execute(f"ALTER TABLE {table} SET ENABLE_SCHEMA_EVOLUTION = TRUE")

    # Idempotent replace: both statements commit together, or neither does.
    delete_sql = f"DELETE FROM {table} WHERE _SOURCE_FILE = %s"  # noqa: S608
    cur.execute("BEGIN")
    try:
        deleted = cur.execute(delete_sql, (key,)).fetchone()[0]
        loaded = 0
        if file_present:
            cur.execute(f"""
                COPY INTO {table} FROM {location}
                FILE_FORMAT = (FORMAT_NAME = '{FILE_FORMAT}')
                MATCH_BY_COLUMN_NAME = CASE_INSENSITIVE
                INCLUDE_METADATA = (_SOURCE_FILE = METADATA$FILENAME)
                FORCE = TRUE""")
            cols = [d[0].lower() for d in cur.description]
            if "rows_loaded" in cols:
                i = cols.index("rows_loaded")
                loaded = sum(row[i] for row in cur.fetchall())
        cur.execute("COMMIT")
    except Exception:
        cur.execute("ROLLBACK")  # leave the table exactly as it was
        raise
    return {"table": table, "rows_deleted": deleted, "rows_loaded": loaded, "key": key}
