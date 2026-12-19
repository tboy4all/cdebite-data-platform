# =============================================================================
# Makefile: short, documented shortcuts for the commands we run often.
# Run `make` (or `make help`) to list them.
# IMPORTANT: lines under a target MUST start with a TAB, not spaces.
# We add targets for later steps (dbt, extract) as we build them.
# =============================================================================

# These names are commands, not files. Without .PHONY, a file called "test"
# in the folder would make `make test` print "up to date" and do nothing.
.PHONY: help setup lint format test build init up down logs ps \
        tf-init tf-fmt tf-validate tf-plan tf-apply tf-output

# Typing plain `make` runs `help`.
.DEFAULT_GOAL := help

# Which Terraform folder the tf-* targets act on. "?=" means "use this unless
# overridden", e.g.  make tf-plan TF_DIR=terraform/bootstrap
TF_DIR ?= terraform/platform

help: ## show available commands
	@grep -E '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  %-12s %s\n", $$1, $$2}'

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
tf-init: ## terraform init      (bootstrap: make tf-init TF_DIR=terraform/bootstrap)
	terraform -chdir=$(TF_DIR) init

tf-fmt: ## auto-format the .tf/.tfvars files in TF_DIR (shows what changed)
	terraform -chdir=$(TF_DIR) fmt -diff

tf-validate: ## check formatting + syntax (no AWS calls)
	terraform -chdir=$(TF_DIR) fmt -check
	terraform -chdir=$(TF_DIR) validate

tf-plan: ## preview changes and save them to tfplan
	terraform -chdir=$(TF_DIR) plan -out=tfplan

tf-apply: ## apply EXACTLY the saved tfplan (run tf-plan first)
	terraform -chdir=$(TF_DIR) apply tfplan

tf-output: ## print outputs (bucket names, ARNs, ...)
	terraform -chdir=$(TF_DIR) output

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