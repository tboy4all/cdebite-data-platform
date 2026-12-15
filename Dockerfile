# =============================================================================
# Dockerfile: ONE image containing Airflow + our DAGs + ingestion code + dbt.
# This is the image CD pushes to Docker Hub (README requirement).
#
# Key design: THREE separate Python environments inside one image
#   1. Airflow's own env      (from the official image; we don't touch it)
#   2. /opt/venvs/ingestion   (our extractors; built by uv from uv.lock)
#   3. /opt/venvs/dbt         (dbt-core + dbt-snowflake; built by uv from uv.lock)
# Why: Airflow, dbt and pandas/pyarrow all pin shared libraries (protobuf,
# sqlalchemy, ...). Installing them together is the #1 source of broken
# builds. Separate venvs = zero conflicts, and Airflow only ORCHESTRATES:
# it calls `python -m cdebite_ingestion ...` and `dbt build` as commands.
# =============================================================================

# ARGs declared before FROM can be used in the FROM line.
# Check https://airflow.apache.org/docs/ for the latest 3.x patch and pin it.
ARG AIRFLOW_VERSION=3.1.0
ARG PYTHON_VERSION=3.12

FROM apache/airflow:${AIRFLOW_VERSION}-python${PYTHON_VERSION}

# Copy the uv binary from Astral's official image (tiny, pinned minor version).
COPY --from=ghcr.io/astral-sh/uv:0.9 /uv /uvx /usr/local/bin/

USER root

# uv settings for container builds:
#   UV_PYTHON            use the image's Python, never download another one
#   UV_COMPILE_BYTECODE  pre-compile .pyc files, so the first run is faster
#   UV_LINK_MODE=copy    copy files instead of hard-linking (layers need it)
ENV UV_PYTHON=/usr/local/bin/python${PYTHON_VERSION} \
    UV_PYTHON_DOWNLOADS=never \
    UV_COMPILE_BYTECODE=1 \
    UV_LINK_MODE=copy

WORKDIR /opt/cdebite

# --- Layer 1: dependencies only --------------------------------------------
# Copy ONLY the dependency files first. Docker caches this layer, so editing
# Python code later does NOT reinstall every library (rebuilds take seconds).
COPY pyproject.toml uv.lock .python-version ./

# --frozen               : use uv.lock exactly; fail if it's out of date
# --no-dev               : skip ruff/pytest (not needed at runtime)
# --no-install-project   : deps only; our code isn't copied yet
# --only-group dbt       : the dbt venv gets ONLY dbt packages
RUN UV_PROJECT_ENVIRONMENT=/opt/venvs/ingestion uv sync --frozen --no-dev --no-install-project \
 && UV_PROJECT_ENVIRONMENT=/opt/venvs/dbt       uv sync --frozen --only-group dbt

# --- Layer 2: our code -------------------------------------------------------
COPY ingestion/ ./ingestion/
# --no-editable: copy our package INTO the venv (an image must not depend on
# a source folder that may be mounted differently at runtime).
RUN UV_PROJECT_ENVIRONMENT=/opt/venvs/ingestion uv sync --frozen --no-dev --no-editable

COPY dbt/            /opt/cdebite/dbt/
COPY airflow/dags/    /opt/airflow/dags/
COPY airflow/plugins/ /opt/airflow/plugins/

# The official image runs as user "airflow" (group 0). Give it ownership.
RUN chown -R airflow:0 /opt/venvs /opt/cdebite /opt/airflow/dags /opt/airflow/plugins

USER airflow
WORKDIR /opt/airflow

# DAGs reference the venvs through these variables, never hard-coded paths.
ENV INGESTION_PYTHON=/opt/venvs/ingestion/bin/python \
    DBT_BIN=/opt/venvs/dbt/bin/dbt \
    DBT_PROJECT_DIR=/opt/cdebite/dbt/cdebite \
    DBT_PROFILES_DIR=/opt/cdebite/dbt/cdebite