# =============================================================================
# Makefile: short, documented shortcuts for the commands we run often.
# Run `make` (or `make help`) to list them.
# IMPORTANT: lines under a target MUST start with a TAB, not spaces.
# We add targets for later steps (dbt, extract) as we build them.
# =============================================================================

# These names are commands, not files. Without .PHONY, a file called "test"
# in the folder would make `make test` print "up to date" and do nothing.
.PHONY: help setup lock upgrade lint format test build init up down logs ps \
        tf-init tf-fmt tf-validate tf-plan tf-apply tf-output \
        dbt dbt-debug dbt-freshness dbt-build \
        dag-dbt-debug dag-test source-check slack-test alert-test

# Typing plain `make` runs `help`.
.DEFAULT_GOAL := help

# Which Terraform folder the tf-* targets act on. "?=" means "use this unless
# overridden", e.g.  make tf-plan TF_DIR=terraform/bootstrap
TF_DIR ?= terraform/platform

help: ## show available commands
	@grep -E '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  %-14s %s\n", $$1, $$2}'

# ---------- Python (uv) ----------
setup: ## create .venv with main + dev + dbt deps from uv.lock
	uv sync --all-groups

lock: ## Re-resolve dependencies into uv.lock (run after editing pyproject.toml)
	uv lock

upgrade: ## Upgrade every dependency to the newest allowed version, then install
	uv lock --upgrade
	uv sync --all-groups

lint: ## check Python (ruff) and Terraform formatting; CI runs the same
	uv run ruff check .
	uv run ruff format --check .
	terraform fmt -check -recursive terraform/

format: ## auto-fix Python and Terraform formatting
	uv run ruff check --fix .
	uv run ruff format .
	terraform fmt -recursive terraform/

test: ## run unit tests (fails with "no tests collected" until we write some)
	uv run pytest -q

# ---------- Terraform ----------
# -chdir runs Terraform as if you had cd'd into TF_DIR (the plan file lands there too).
# `env -u NAME cmd` runs cmd WITHOUT the variable NAME. SNOWFLAKE_ACCOUNT is meant for
# dbt and the loader. The Terraform provider takes its account from providers.tf, so it
# ignores this variable and warns about it. Your terminal and .env are not changed.
TF = env -u SNOWFLAKE_ACCOUNT terraform -chdir=$(TF_DIR)

tf-init: ## terraform init      (bootstrap: make tf-init TF_DIR=terraform/bootstrap)
	$(TF) init

tf-fmt: ## auto-format the .tf/.tfvars files in TF_DIR (shows what changed)
	$(TF) fmt -diff

tf-validate: ## check formatting + syntax (no AWS calls)
	$(TF) fmt -check
	$(TF) validate

tf-plan: ## preview changes and save them to tfplan
	$(TF) plan -out=tfplan

tf-apply: ## apply EXACTLY the saved tfplan (run tf-plan first)
	$(TF) apply tfplan

tf-output: ## print outputs (bucket names, ARNs, ...)
	$(TF) output

# ---------- dbt (local, runs as DBT_SVC) ----------
# Where the dbt project + profiles.yml live, and where the dbt private key is.
# Both can be overridden:  make dbt-build DBT_KEY=/other/path.p8
DBT_DIR ?= dbt/cdebite
DBT_KEY ?= $(HOME)/.secrets/snowflake/dbt_rsa_key.p8

# Make runs recipes with /bin/sh, which has no `source`, so we use `.` instead.
# `set -a` exports every variable that .env defines, so profiles.yml can read
# them with env_var(). All of this runs in ONE shell, together with dbt itself.
DBT_ENV   = set -a; . ./.env; set +a; export DBT_PRIVATE_KEY_PATH="$(DBT_KEY)";
DBT_FLAGS = --project-dir $(DBT_DIR) --profiles-dir $(DBT_DIR)
DBT       = $(DBT_ENV) uv run dbt

dbt: ## any dbt command: make dbt CMD="ls -s staging"
	$(DBT) $(CMD) $(DBT_FLAGS)

dbt-debug: ## check the dbt connection to Snowflake
	$(DBT) debug $(DBT_FLAGS)

dbt-freshness: ## did the pipeline load every RAW table recently?
	$(DBT) source freshness $(DBT_FLAGS)

# $(if $(S),...) adds --select only when S is given.
dbt-build: ## run + test models; one layer only: make dbt-build S=staging
	$(DBT) build $(if $(S),--select $(S)) $(DBT_FLAGS)

# ---------- Docker / Airflow ----------
build: ## build the Airflow image
	docker compose build

init: ## one-time: migrate the Airflow DB and create the admin user
	docker compose up airflow-init

up: ## start Airflow (UI at http://localhost:8080)
	docker compose up -d

down: ## stop containers (the metadata DB volume is kept)
	docker compose down

logs: ## follow logs; one service only: make logs S=airflow-scheduler
	docker compose logs -f $(S)

ps: ## show containers and their health
	docker compose ps

# ---------- DAG tests (inside the running scheduler container) ----------
# The date passed to dag-test. A run for this date processes the day BEFORE it,
# so 2026-10-02 processes Oct 1.  Another day:  make dag-test DAY=2026-10-03
DAY ?= 2026-10-02

# dbt-debug (above) tests your LAPTOP's key file. This one tests the path Airflow
# uses: pipeline AWS user -> SSM -> temporary key file -> Snowflake.
dag-dbt-debug: ## check dbt inside the Airflow container (key from SSM)
	docker compose exec airflow-scheduler bash /opt/cdebite/dbt/run_dbt.sh debug

dag-test: ## run the whole DAG once, for real: make dag-test DAY=2026-10-02
	docker compose exec airflow-scheduler airflow dags test cdebite_pipeline $(DAY)

# "$$" is how a Makefile writes one "$": the CONTAINER's shell must expand the variable.
# -T turns off the terminal, so the script can be piped in from your laptop.
source-check: ## which days have data in each Postgres table? (read-only)
	docker compose exec -T airflow-scheduler bash -c '"$$INGESTION_PYTHON" -' < scripts/check_source_days.py

slack-test: ## send one test message to Slack (checks SSM + webhook)
	docker compose exec airflow-scheduler bash -c '"$$INGESTION_PYTHON" -m cdebite_ingestion notify --text "CDEBite: test message"'

alert-test: ## trigger a DAG that fails on purpose (checks the real alert path)
	docker compose exec airflow-scheduler airflow dags unpause cdebite_alert_test
	docker compose exec airflow-scheduler airflow dags trigger cdebite_alert_test
