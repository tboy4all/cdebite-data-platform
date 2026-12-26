#!/usr/bin/env bash
# =============================================================================
# smoke_test.sh: does the Docker image basically work? Runs in a few seconds and
# needs no secrets, AWS or Snowflake. cd.yml runs it before publishing.
# Usage:  bash scripts/smoke_test.sh [image]     (default: your local image)
# =============================================================================
set -euo pipefail

IMAGE="${1:-cdebite-airflow:local}"
echo "Testing $IMAGE"

# --rm: delete the container afterwards.
# --entrypoint bash: run our checks instead of starting Airflow.
# Everything between the single quotes runs INSIDE the container.
docker run --rm --entrypoint bash "$IMAGE" -c '
set -euo pipefail

echo "1/4 The ingestion program starts"
"$INGESTION_PYTHON" -m cdebite_ingestion --help > /dev/null

echo "2/4 dbt starts"
"$DBT_BIN" --version

echo "3/4 Airflow can read every DAG file"
for dag_file in /opt/airflow/dags/*.py; do
  echo "    $dag_file"
  PYTHONPATH=/opt/airflow/plugins python "$dag_file"
done

echo "4/4 No secret files inside the image"
found="$(find /opt/cdebite /opt/airflow/dags /opt/airflow/plugins \
  \( -name ".env" -o -name "*.p8" -o -name "*.pem" -o -name "*service_account*.json" \) -print)"
if [ -n "$found" ]; then
  echo "SECRET FILES FOUND:"
  echo "$found"
  exit 1
fi
'

echo "Smoke test passed"
