#!/usr/bin/env bash
# =============================================================================
# run_dbt.sh: run any dbt command inside the Airflow container.
# Usage:  bash /opt/cdebite/dbt/run_dbt.sh build
#
# Why a wrapper? dbt needs a private key FILE to log in to Snowflake. We don't
# bake the key into the image or keep it on disk. We fetch it from AWS SSM when
# the task starts, and delete it when the task ends.
# =============================================================================

# -e: stop at the first error. -u: an undefined variable is an error.
# pipefail: a pipe fails if any part of it fails.
set -euo pipefail

SSM_PARAM="${DBT_KEY_SSM_PARAM:-/cdebite/taiye/snowflake/dbt_private_key}"

# mktemp creates a uniquely named file that only our user can read (mode 0600).
# /dev/shm is RAM, so the key is never written to the container's disk.
KEY_FILE="$(mktemp -p /dev/shm dbt_key.XXXXXX)"

# Delete the key whenever this script exits, whether dbt passed or failed.
trap 'rm -f "$KEY_FILE"' EXIT

# Fetch the key. boto3 lives in the ingestion venv, so we borrow that Python.
# It uses AWS_PROFILE / AWS_DEFAULT_REGION from docker-compose.yml.
# The key goes straight into the file: never into an argument, a log or XCom.
"$INGESTION_PYTHON" - "$SSM_PARAM" > "$KEY_FILE" <<'PY'
import sys

import boto3

response = boto3.client("ssm").get_parameter(Name=sys.argv[1], WithDecryption=True)
print(response["Parameter"]["Value"].strip())
PY

# profiles.yml reads this variable.
export DBT_PRIVATE_KEY_PATH="$KEY_FILE"

# Keep container artifacts apart from your laptop's dbt/cdebite/target and logs,
# because the project folder is shared (live-mounted) with your machine.
export DBT_TARGET_PATH=/tmp/dbt_target
export DBT_LOG_PATH=/tmp/dbt_logs

cd "$DBT_PROJECT_DIR"

# "$@" = every argument given to this script, passed on unchanged.
# Don't write `exec` here: exec replaces this shell, so the trap would never run.
"$DBT_BIN" "$@"