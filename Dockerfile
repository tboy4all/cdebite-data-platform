# =============================================================================
# Dockerfile: ONE image containing Airflow + our DAGs + ingestion code + dbt.
# This is the image CD pushes to GitHub Container Registry (README requirement).
#
# Key design: THREE separate Python environments inside one image
#   1. Airflow's own env      (from the official image; we don't touch it)
#   2. /opt/venvs/ingestion   (our extractors; built by uv from uv.lock)
#   3. /opt/venvs/dbt         (dbt v2, a self-contained binary; built by uv from uv.lock)
# Why: Airflow and our libraries (pandas/pyarrow/boto3) pin shared packages
# (protobuf, sqlalchemy, ...). Installing them together is the #1 source of broken
# builds. Separate venvs = zero conflicts, and Airflow only ORCHESTRATES:
# it calls `python -m cdebite_ingestion ...` and `dbt build` as commands.
# =============================================================================

# ARGs declared before FROM can be used ONLY in the FROM line.
# Pinned to an exact release for reproducible builds. Upgrade deliberately.
ARG AIRFLOW_VERSION=3.4.1
ARG PYTHON_VERSION=3.12

FROM apache/airflow:${AIRFLOW_VERSION}-python${PYTHON_VERSION}

# Re-declare (no value = inherit the default above). Without this line,
# ${PYTHON_VERSION} would be EMPTY in every instruction below.
ARG PYTHON_VERSION

# uv binary from Astral's official image. Same minor version as local dev (0.13),
# so the image understands the uv.lock your laptop wrote.
COPY --from=ghcr.io/astral-sh/uv:0.13 /uv /uvx /usr/local/bin/

# uv settings for container builds. These MUST come before any `RUN uv ...`,
# because a Dockerfile runs top to bottom and ENV only affects lines below it.
#   UV_PYTHON=3.12              a VERSION request, not a path: uv searches the PATH,
#                               so it works wherever the base image keeps Python
#                               (in Airflow 3.4.1 that's /usr/python/bin)
#   UV_PYTHON_PREFERENCE        use only interpreters already in the image...
#   UV_PYTHON_DOWNLOADS=never   ...and never download one
#   UV_COMPILE_BYTECODE=1       pre-compile .pyc files, so the first run is faster
#   UV_LINK_MODE=copy           copy files instead of hard-linking (layers need it)
ENV UV_PYTHON=${PYTHON_VERSION} \
    UV_PYTHON_PREFERENCE=only-system \
    UV_PYTHON_DOWNLOADS=never \
    UV_COMPILE_BYTECODE=1 \
    UV_LINK_MODE=copy

# Create our folders as root, owned by "airflow" (group 0, as the official image expects).
# Everything after this runs AS airflow, so no expensive `chown -R` is ever needed.
USER root
RUN mkdir -p /opt/venvs /opt/cdebite \
 && chown airflow:0 /opt/venvs /opt/cdebite
USER airflow

WORKDIR /opt/cdebite

# --- Layer 1: dependencies only --------------------------------------------
# Copy ONLY the dependency files first. Docker caches this layer, so editing
# Python code later does NOT reinstall every library (rebuilds take seconds).
COPY --chown=airflow:0 pyproject.toml uv.lock .python-version ./

# --frozen               : use uv.lock exactly; fail if it's out of date
# --no-dev               : skip ruff/pytest (not needed at runtime)
# --no-install-project   : deps only; our code isn't copied yet
# --only-group dbt       : the dbt venv gets ONLY the dbt package
RUN UV_PROJECT_ENVIRONMENT=/opt/venvs/ingestion uv sync --frozen --no-dev --no-install-project \
 && UV_PROJECT_ENVIRONMENT=/opt/venvs/dbt       uv sync --frozen --only-group dbt

# --- Layer 2: our code -------------------------------------------------------
COPY --chown=airflow:0 ingestion/ ./ingestion/
# --no-editable: copy our package INTO the venv (an image must not depend on
# a source folder that may be mounted differently at runtime).
RUN UV_PROJECT_ENVIRONMENT=/opt/venvs/ingestion uv sync --frozen --no-dev --no-editable

COPY --chown=airflow:0 dbt/             /opt/cdebite/dbt/
COPY --chown=airflow:0 airflow/dags/    /opt/airflow/dags/
COPY --chown=airflow:0 airflow/plugins/ /opt/airflow/plugins/

WORKDIR /opt/airflow

# DAGs reference the venvs through these variables, never hard-coded paths.
ENV INGESTION_PYTHON=/opt/venvs/ingestion/bin/python \
    DBT_BIN=/opt/venvs/dbt/bin/dbt \
    DBT_PROJECT_DIR=/opt/cdebite/dbt/cdebite \
    DBT_PROFILES_DIR=/opt/cdebite/dbt/cdebite