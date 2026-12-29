# CDEBite Data Platform

CDEBite is a food delivery company in Portugal (Lisbon, Porto, Braga and Coimbra). Its data sits in three separate places: a Postgres database, Parquet files in S3 and four Google Sheets.

This project joins that data in Snowflake with a daily pipeline. It answers four questions that leadership could not answer before:

| Question | Short answer, October 2026 |
|---|---|
| Do we make money on each order? | No. The average delivered order loses €10.07, mainly because of courier cost. |
| Why are deliveries late? | 15.5% take over 60 minutes. The extra time is split between the restaurant and the road. |
| Do promo codes bring customers back? | We see no sign of it. 84% order again within 7 days with a promo, 85% without. |
| Can we trust the numbers? | The data is complete: row counts match the source database exactly, and all tests pass. Courier cost also depends on an [assumption](#assumptions). |

Read the [main findings](#main-findings) or open the [management presentation](docs/slides/CDEBite_presentation.pdf).

**Contents:** [Architecture](#architecture) · [Daily run](#how-a-daily-run-works) · [Data cleaning](#data-cleaning) · [Data model](#data-model) · [Results](#results) · [Project structure](#project-structure) · [Setup](#getting-started) · [CI/CD](#cicd) · [Security](#security) · [Assumptions](#assumptions) · [Known limits](#known-limits) · [Shutdown](#cost-and-shutdown)

## Architecture

```mermaid
flowchart LR
  subgraph Sources
    PG["Supabase Postgres<br/>orders, payments, users,<br/>restaurants, order items, couriers"]
    S3S["S3 Parquet<br/>app events, GPS pings"]
    GS["Google Sheets<br/>shifts, promos,<br/>contracts, refunds"]
  end

  subgraph Airflow["Airflow (Docker), one run per day"]
    EX["Extract<br/>Python"]
    LD["Load<br/>COPY INTO"]
    DBT["dbt<br/>freshness, then build"]
  end

  RAW[("S3 raw bucket<br/>Parquet, one file per day")]

  subgraph Snowflake
    R[("RAW")]
    ST["STAGING<br/>clean, remove duplicates"]
    INT["INTERMEDIATE<br/>business rules"]
    M[("MARTS<br/>facts and dimensions")]
  end

  PG --> EX
  S3S --> EX
  GS --> EX
  EX --> RAW
  RAW --> LD
  LD --> R
  R --> ST
  ST --> INT
  INT --> M
  DBT -. runs .-> ST
  DBT -. runs .-> INT
  DBT -. runs .-> M
  Airflow -. on failure .-> SL["Slack alert"]
```

### Tools and why we chose them

| Job | Tool | Why |
|---|---|---|
| Create the infrastructure | Terraform | Everything is written as code, so it can be reviewed and created again |
| Keep the raw data | AWS S3 | We can rebuild Snowflake without asking the source again |
| Store and query | Snowflake | It pauses when nobody uses it, so we don't pay for idle compute |
| Clean and model | dbt | Business rules are SQL files with tests next to them |
| Run in order | Airflow | Schedules, retries, past days and alerts in one place |
| Package | Docker, uv | The same locked versions on a laptop and in CI |
| Check and publish | GitHub Actions, GitHub Container Registry | An image is published only after it passes its checks |

### Main design decisions

| Decision | Reason |
|---|---|
| Save to S3 before loading Snowflake | If a load fails or a rule changes, the original file is still there |
| Clean in dbt, not in Python | Raw data stays close to the source, and every cleaning rule can be seen and tested |
| Airflow only starts commands | Ingestion and dbt can each be run and tested without Airflow |
| Separate Python environments in one image | Airflow, ingestion and dbt need different library versions |
| Two Terraform folders | The bucket that stores Terraform's state must exist before the platform can use it |

## How a daily run works

| Step | What happens | Code |
|---|---|---|
| 1. Start | Airflow starts one run for one day of data (UTC) | `airflow/dags/cdebite_pipeline.py` |
| 2. Extract | Twelve tasks read the sources | `postgres.py`, `s3_events.py`, `sheets.py` |
| 3. Store | Each result is saved in S3, for example `postgres/orders/dt=2026-10-10/orders.parquet` | `raw.py` |
| 4. Load | Each file is copied into the `RAW` schema | `snowflake_loader.py` |
| 5. Check | After all twelve loads succeed, dbt checks that the data is fresh | `dbt/run_dbt.sh` |
| 6. Transform | dbt builds and tests every model | `dbt/cdebite/models/` |

The Python files are in `ingestion/cdebite_ingestion/`. Extraction adds `_ingested_at`, `_source` and `_run_id` to every row, and loading adds `_source_file`. Any row can be traced back to its file and its run.

### What keeps it reliable

- **Safe to run again.** A file name depends only on the day. Loading deletes that file's old rows and copies them again in one transaction, so repeating a run does not add rows twice.
- **Loads only what changed.** Orders, payments, users, restaurants and order items use a change date, plus a one-hour overlap to catch late records. Staging removes the repeated rows this creates.
- **Keeps courier history.** Couriers have no change date, so they are loaded in full every day, and a dbt snapshot records changes.
- **Stops on empty data.** If data that must exist returns 0 rows, the task fails before it writes anything, so good data is not replaced.
- **Retries, then alerts.** Ingestion tasks retry twice and dbt tasks once. Slack gets a message only when the last try fails.
- **Waits for everything.** dbt does not run if any load fails, so the marts keep their last complete data.

## Data cleaning

Python keeps the source values. Cleaning and correct types are handled in dbt, where the rules can be tested.

| Problem in the source | What we do |
|---|---|
| The same record is extracted more than once | Keep the latest version of each ID |
| One order has several payment attempts | Combine them into one row per order before joining, so amounts are not counted twice |
| Promo codes in mixed case (`save20`, `SAVE20`) | Convert to uppercase |
| Refund order IDs written as `#C2C3...` | Remove `#` and convert to lowercase, so they match the orders |
| Sheet times in different formats (`3:00:00`, `4:36`) | Convert to one UTC format |
| Commission stored as `25`, and changing over time | Convert to `0.25`, and use the contract valid on the order date |
| Shifts that cross midnight | Split the hours between the two days |
| Inaccurate GPS points | Ignore points with accuracy worse than 50 metres |
| A sheet name with a typo (`restuarant_...`) | Use the correct name in our platform |

We also checked customer emails. All 2,000 are present, valid, in lowercase and unique, so they needed no correction.

## Data model

| Table | One row per | Used to study |
|---|---|---|
| `fct_orders` | order | Revenue, costs and margin |
| `fct_deliveries` | delivered order | Speed, lateness and distance |
| `fct_sessions` | app session | Steps from opening the app to ordering |
| `fct_promo_redemptions` | order with a promo code | Whether promo rules were followed |
| `fct_courier_shifts` | planned shift | Shift use and pay |
| `dim_date` | Lisbon calendar day | Dates and complete days |
| `dim_users` | customer | Sign-up and repeat orders |
| `dim_restaurants` | restaurant | City, cuisine and current contract |
| `dim_couriers` | version of a courier | Courier details at a given time |

**Margin per order** = commission + delivery fee − discount − courier cost − approved refunds

Names, emails and phone numbers of customers and couriers are kept out of the marts.

## Results

The first full load covered 1 October to 12 November 2026 in 43 daily runs. Row counts match the source database exactly:

| Table | Rows |
|---|---|
| orders | 15,500 |
| order_items | 38,754 |
| payments | 17,327 |
| users | 2,000 |
| couriers | 150 |
| restaurants | 120 |

The dbt build completes all 149 steps (29 models, 1 snapshot and 119 tests) with no warnings.

### Main findings

1. **The average delivered order loses €10.07.** Courier cost (€318,460) is 1.4 times platform revenue (€228,028). Without any discounts or refunds, the loss would still be about €90,000.
2. **53% of courier shifts have no matching delivery**, worth up to €146,544 in pay. This is an upper limit, because the sheet holds planned shifts and couriers also deliver outside them.
3. **1,927 paid orders have no recorded delivery**, worth about €151,000. The food may not have arrived, or the status was never updated.
4. **The app and the marketing sheet disagree on promos.** The app gave all 4,283 promo orders 15% off, up to €7.00. The sheet has no €7.00 limit, and gives `SAVE20` and `VIP25` a fixed €5.00.
5. **Promos show no sign of bringing customers back.** Of customers whose first October order used a promo, 84% ordered again within 7 days. Without a promo it was 85%. This compares two groups and is not an experiment.
6. **15.5% of deliveries take over 60 minutes.** Late orders take 22 minutes longer: about 11 on the road and 10 between the start of cooking and pickup. Late trips are not longer in distance.
7. **City and cuisine matter more than the hour.** Porto is late most often (17.8%) and Lisbon least (12.9%). Pizza, Thai and tacos are late about 17% of the time, sushi 11.8%. There is no clear rush-hour pattern. Cancellations are between 6.5% and 8.4% for every cuisine.

### Recommendations

1. **Match courier shifts to demand.** Start with Coimbra, where 66% of shifts have no matching delivery.
2. **Check the 1,927 paid orders** and refund customers where needed.
3. **Agree one set of promo rules** between marketing and the app, then test whether each code brings extra orders.
4. **Reduce pickup and road time.** Start with Porto and the slowest restaurants.

## Project structure

```
├── .github/workflows/            CI checks, and CD to publish the image
├── airflow/
│   ├── dags/                     the daily pipeline
│   └── plugins/                  Slack failure alerts
├── dbt/
│   ├── cdebite/
│   │   ├── models/               staging, intermediate and marts
│   │   ├── macros/               reusable SQL
│   │   ├── snapshots/            courier history
│   │   └── tests/                our own data checks
│   └── run_dbt.sh                gets the Snowflake key, runs dbt, deletes the key
├── docs/slides/                  management presentation
├── ingestion/cdebite_ingestion/  Python package: extract and load
├── scripts/                      image test and source checks
├── terraform/
│   ├── bootstrap/                bucket for Terraform's state, and a cost alert
│   └── platform/                 AWS and Snowflake resources
├── Dockerfile                    builds one image: Airflow, ingestion and dbt
├── docker-compose.yml            runs Airflow locally
├── Makefile                      short commands: run `make` to list them
└── pyproject.toml, uv.lock       Python libraries and their exact versions
```

## Getting started

The commands below are for Linux and macOS. On Windows, use WSL.

**Accounts you need:** AWS, Snowflake (with the `ACCOUNTADMIN` role), Google Cloud, Slack, and read access to the source data.

### 1. Install the tools

| Tool | How to install |
|---|---|
| Docker | [Docker guide](https://docs.docker.com/get-docker/) |
| Terraform 1.17 | [Terraform guide](https://developer.hashicorp.com/terraform/install) |
| AWS CLI | [AWS guide](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html) |
| uv | The command below |
| make, openssl | Usually installed already. On Ubuntu: `sudo apt install make openssl` |

Install uv, then open a new terminal and check it:

```bash
curl -LsSf https://astral.sh/uv/install.sh | sh
uv --version
```

Now download the project and install its Python libraries. `make setup` needs uv. If Python 3.12 is missing, uv downloads it.

```bash
git clone https://github.com/tboy4all/cdebite-data-platform.git
cd cdebite-data-platform
make setup
```

### 2. Connect to AWS

Save two AWS logins as named profiles. Each command asks for an access key, a secret key and a region.

```bash
aws configure --profile cdebite      # your own account, with admin rights, used by Terraform
aws configure --profile cde-course   # the account that holds the source data, read-only
```

Check that the first one points to the right account:

```bash
aws sts get-caller-identity --profile cdebite
```

### 3. Create the Snowflake keys

We log in to Snowflake with key pairs, not passwords. Snowflake keeps the public key (`.pub`), and you keep the private key (`.p8`) secret.

This creates one pair each for Terraform, the loader and dbt. It skips any key that already exists.

```bash
mkdir -p ~/.secrets/snowflake
chmod 700 ~/.secrets/snowflake

for name in terraform loader dbt; do
  key=~/.secrets/snowflake/${name}_rsa_key
  if [ -f "$key.p8" ]; then echo "$name key exists, skipped"; continue; fi
  openssl genrsa 2048 | openssl pkcs8 -topk8 -inform PEM -nocrypt -out "$key.p8"
  openssl rsa -in "$key.p8" -pubout -out "$key.pub"
  chmod 600 "$key.p8"
done
```

Print Terraform's public key on one line, ready to copy:

```bash
grep -v -- '-----' ~/.secrets/snowflake/terraform_rsa_key.pub | tr -d '\n'; echo
```

### 4. Create the Terraform user in Snowflake

Terraform needs a user before it can create anything, so we make this one by hand. Open a SQL worksheet in Snowflake, paste your public key into the second statement, and run everything:

```sql
USE ROLE ACCOUNTADMIN;

-- A user for a program: no password, key-pair login only
CREATE USER IF NOT EXISTS TERRAFORM_SVC
  TYPE = SERVICE
  RSA_PUBLIC_KEY = 'PASTE_THE_PUBLIC_KEY_HERE'
  DEFAULT_ROLE = SYSADMIN
  COMMENT = 'Used by Terraform to manage CDEBite';

-- SYSADMIN creates the warehouse, database and schemas
GRANT ROLE SYSADMIN TO USER TERRAFORM_SVC;

-- SECURITYADMIN creates the users and roles, and gives access
GRANT ROLE SECURITYADMIN TO USER TERRAFORM_SVC;

-- Lets SYSADMIN create the connection between Snowflake and S3
GRANT CREATE INTEGRATION ON ACCOUNT TO ROLE SYSADMIN;

-- Check: both roles should be listed
SHOW GRANTS TO USER TERRAFORM_SVC;

-- Your organization and account names, needed in step 5
SELECT CURRENT_ORGANIZATION_NAME(), CURRENT_ACCOUNT_NAME();
```

You don't create the other users by hand. Terraform creates `LOADER_SVC` and `DBT_SVC`, with their roles and grants, in `terraform/platform/snowflake_access.tf`.

### 5. Create the infrastructure

Create your settings files:

```bash
cp terraform/bootstrap/terraform.tfvars.example terraform/bootstrap/terraform.tfvars
cp terraform/platform/terraform.tfvars.example terraform/platform/terraform.tfvars
```

Then make these changes:

- Fill in both `terraform.tfvars` files. Use the same `owner` in both.
- In `terraform/platform/variables.tf`, set your Snowflake organization and account names.
- In both `versions.tf` files, replace the bucket name in the `backend "s3"` block with `cdebite-<owner>-tfstate-<AWS account ID>`.

Run bootstrap first. For its very first run, comment out the `backend` block in `terraform/bootstrap/versions.tf`. That file explains how to move the state to S3 afterwards.

```bash
make tf-init TF_DIR=terraform/bootstrap
make tf-plan TF_DIR=terraform/bootstrap
make tf-apply TF_DIR=terraform/bootstrap

make tf-init
make tf-plan
make tf-apply
make tf-output       # shows the raw bucket name, needed in step 8
```

### 6. Create the pipeline's AWS key

The pipeline uses its own AWS user with few permissions. Terraform creates the user, but not its key, because the key would be stored in the state file.

```bash
aws iam create-access-key --profile cdebite \
  --user-name "$(terraform -chdir=terraform/platform output -raw pipeline_user_name)"

aws configure --profile cdebite-pipeline   # paste the two values from above
```

AWS shows the secret key only once.

### 7. Store the secrets in AWS

**Google key**

1. In the Google Cloud console, create a project and enable the Google Sheets API.
2. Create a service account, then create a JSON key for it.
3. Save the file as `~/.secrets/google/service_account.json`, outside the project folder.
4. Share your four sheets with the service account's email as a viewer.
5. Put the four sheet IDs in `ingestion/cdebite_ingestion/sheets.py`.

**Slack webhook**

Create a Slack app, turn on Incoming Webhooks, add one to your alert channel and copy its URL.

**Save everything in SSM**

Terraform has already created these parameters with a placeholder. Replace `<owner>` with your own, and the region if yours is different:

```bash
PREFIX=/cdebite/<owner>

put_secret() {
  aws ssm put-parameter --profile cdebite --region eu-north-1 \
    --type SecureString --overwrite --name "$PREFIX/$1" --value "$2"
}

put_secret snowflake/loader_private_key "file://$HOME/.secrets/snowflake/loader_rsa_key.p8"
put_secret snowflake/dbt_private_key    "file://$HOME/.secrets/snowflake/dbt_rsa_key.p8"
put_secret google/service_account_json  "file://$HOME/.secrets/google/service_account.json"

# Slack: paste the URL and press Enter. It stays hidden and out of your terminal history.
read -rs SLACK_URL
aws ssm put-parameter --profile cdebite --region eu-north-1 --type SecureString --overwrite \
  --cli-input-json "{\"Name\": \"$PREFIX/slack/webhook_url\", \"Value\": \"$SLACK_URL\"}"
unset SLACK_URL
```

### 8. Create your `.env` file

```bash
cp .env.example .env
```

Create the values that Airflow needs:

```bash
id -u                  # AIRFLOW_UID
openssl rand -hex 32   # AIRFLOW_JWT_SECRET
openssl rand -hex 32   # AIRFLOW_API_SECRET_KEY (run it again, don't reuse the first one)
uv run python -c "from cryptography.fernet import Fernet; print(Fernet.generate_key().decode())"   # AIRFLOW_FERNET_KEY
```

Then edit `.env`:

- Paste in the values above, and choose an `AIRFLOW_ADMIN_PASSWORD`.
- Set `RAW_BUCKET` to `raw_bucket_name` from `make tf-output`.
- Set `SNOWFLAKE_ACCOUNT` to `<organization>-<account>` from step 4.
- Set `SSM_PREFIX` to the prefix from step 7, and check the AWS profiles and regions.
- If your prefix is not `/cdebite/taiye`, add the line `DBT_KEY_SSM_PARAM=<your prefix>/snowflake/dbt_private_key`.

Git ignores `.env`, so it is never committed.

### 9. Start Airflow

```bash
make build
make init
make up
make dag-dbt-debug   # checks the key and the Snowflake connection
```

### 10. Run the pipeline

Open `http://localhost:8080` and switch on `cdebite_pipeline`. Airflow then processes every past day in order.

## CI/CD

| Workflow | When | What it does |
|---|---|---|
| CI | Pushes to other branches, and pull requests to `main` | Checks Python with ruff, Terraform formatting, and the dbt project with `dbt parse` |
| CD | Pushes to `main`, except changes to documentation only | Runs the CI checks, then builds, tests and publishes the image |

Images are published to `ghcr.io/tboy4all/cdebite-data-platform` with two tags: `latest`, and the commit ID to return to an exact version.

## Security

- Secrets are stored in AWS SSM Parameter Store, not in Git, the Docker image or Terraform's state.
- In our AWS account, the pipeline's user can reach only the raw bucket and its own SSM parameters.
- Loading and transforming use separate Snowflake users and roles, both with key-pair login.
- Snowflake can only read the raw bucket. It cannot write to it.
- CI needs no cloud credentials.

## Assumptions

The results depend on these rules. The business should review them before making decisions.

- Times in the Google Sheets are in UTC.
- A delivery is late after 60 minutes. This is a rule for analysis, not a promise to customers.
- CDEBite, not the restaurant, pays for promo discounts.
- Commission is calculated on the food subtotal.
- Courier cost is shared: a city's shift pay for the day is divided by its delivered orders, and the average peak bonus is added. We chose this because most deliveries we checked fell outside the courier's planned shift.
- Order items never change after they are created.
- GPS points with accuracy worse than 50 metres are ignored.

## Known limits

- **Order and courier history:** Postgres keeps only the current version of a row, so changes made before our first load cannot be recovered.
- **App sessions:** the data contains almost only sessions that ended in an order, so it cannot show where customers leave.
- **Late files:** if new event files arrive for a day that is already loaded, that day must be run again.
- **Networking:** there is no private network (VPC) to manage, because Snowflake is a managed service and Airflow runs locally. Snowflake logins are protected by keys, but are not limited to known IP addresses.
- **Hosting:** Airflow runs on one laptop. If it is off, nothing runs and no alert is sent.
- **Tests run after a table is built**, so a failed test does not undo bad data.

**Next improvements:** an outside monitor that alerts when no run happens, a check for unusually low row counts, unit tests for the Python code, and building in a separate schema before publishing.

## Cost and shutdown

The Snowflake warehouse is the smallest size and pauses after 60 seconds without use. Airflow runs locally at no cloud cost. An AWS budget sends an email when spending gets too high.

**Stop Airflow:** `make down`

**Delete everything.** This removes all loaded data and cannot be undone:

1. Delete the access key of the pipeline's AWS user.
2. Empty the raw bucket, including old versions.
3. Run `terraform -chdir=terraform/platform destroy`.
4. Remove bootstrap last, because its bucket holds the state. Move its state back to your laptop (comment out the `backend` block, then run `terraform init -migrate-state`), remove `prevent_destroy`, empty the bucket and run `destroy`.
