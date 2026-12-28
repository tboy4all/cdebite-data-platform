# CDEBite Data Platform

CDEBite is a food delivery company in Portugal (Lisbon, Porto, Braga and Coimbra). Its data lives in three separate places: a Postgres database, Parquet files in S3 and four Google Sheets.

This project brings that data together in Snowflake every day. It was built to answer four questions that leadership could not answer before:

| Question | Short answer from October 2026 |
|---|---|
| Do we make money on each order? | No. The average delivered order loses 10.07, mainly because of courier cost. |
| Why are deliveries late? | 15.5% take over 60 minutes. The extra time is split between the restaurant and the road. |
| Do promo codes bring customers back? | We see no sign of it. 84% return within 7 days with a promo, 85% without. |
| Can we trust the numbers? | Yes. Row counts match the source database exactly, and all data tests pass. |

See [Main findings](#main-findings) for the details, or the [management presentation](docs/slides/CDEBite_presentation.pdf).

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

| Part | Tool | Why |
|---|---|---|
| Infrastructure | Terraform | Everything is written as code and can be recreated |
| Raw storage | AWS S3 | Keeps every daily extract, so Snowflake can be rebuilt without the source |
| Warehouse | Snowflake | Separates storage from compute, and suspends itself when idle |
| Transformation | dbt | SQL models with tests and documentation |
| Orchestration | Airflow | Schedule, retries, backfill and alerts |
| Packaging | Docker, uv | The same locked versions on a laptop and in CI |
| CI/CD | GitHub Actions, GitHub Container Registry | Checks every push and publishes a tested image |

## How a daily run works

1. **Extract.** Twelve tasks read one day of data and write Parquet files to S3. Each row gets `_ingested_at`, `_source` and `_run_id`.
2. **Load.** Each file is copied into the `RAW` schema.
3. **Check and transform.** Once all twelve loads succeed, dbt checks freshness, then builds and tests every model.

### Reliability

- **Safe to re-run.** File names depend only on the day. A load deletes that file's rows and copies them again in one transaction, so a retry never creates duplicates.
- **Incremental.** Orders, payments, users, restaurants and order items load only changed rows, plus a one-hour overlap to catch late commits. Couriers have no change date, so they load in full, and a dbt snapshot records their history.
- **Fails on empty days.** If a table that must have data returns 0 rows, the task stops before writing anything, so good data is not replaced.
- **Retries and alerts.** Failed tasks retry with growing waits. Slack is alerted only when all retries are used.
- **All or nothing.** dbt does not run if any load fails, so the marts keep their last complete data.

## Data cleaning

Raw data is stored exactly as it arrives. Cleaning happens in the dbt staging models, where it can be tested and reviewed.

| Problem in the source | What we do |
|---|---|
| The same order or payment is extracted more than once | Keep only the latest version of each ID |
| Several payment attempts for one order | Combine them into one row per order before joining, so revenue is not counted twice |
| Promo codes in mixed case (`save20`, `SAVE20`) | Trim and convert to uppercase |
| Refund order IDs written as `#C2C3...` | Remove `#` and convert to lowercase, so they match the orders |
| Sheet times in different formats (`9:00:00`, `11:00`) | Convert to one timestamp format in UTC |
| Commission stored as `25`, not `0.25`, and changing over time | Convert to a rate, and use the contract valid on the order date |
| Shifts that cross midnight | Split between the two days |
| Inaccurate GPS points | Ignore points with accuracy worse than 50 metres |
| Sheet name misspelled (`restuarant_...`) | Map it to the correct name |

We also checked customer emails. All 2,000 are present, valid, in lowercase and unique, so they needed no correction.

## Data model

| Table | One row per | Answers |
|---|---|---|
| `fct_orders` | order | Revenue, costs and margin |
| `fct_deliveries` | delivered order | Speed, lateness, distance |
| `fct_sessions` | app session | Steps from opening the app to ordering |
| `fct_promo_redemptions` | order with a promo code | Whether promo rules were followed |
| `fct_courier_shifts` | scheduled shift | Shift use and pay |
| `dim_date`, `dim_users`, `dim_restaurants`, `dim_couriers` | day, user, restaurant, courier version | Shared details for filtering and grouping |

**Margin per order** = commission + delivery fee − discount − courier cost − approved refunds

Personal data such as names, emails and phone numbers of customers is kept out of the marts.

## Results

The backfill loaded 1 October to 12 November 2026 in 43 daily runs. Row counts match the source exactly:

| Table | Rows |
|---|---|
| orders | 15,500 |
| order_items | 38,754 |
| payments | 17,327 |
| users | 2,000 |
| couriers | 150 |
| restaurants | 120 |

The dbt build finishes with all 149 steps successful (29 models, 1 snapshot and 119 tests) and no warnings.

### Main findings

All amounts are in euros.

1. **The average delivered order loses 10.07.** Courier cost (318,460) is 1.4 times platform revenue (228,028). Removing every discount and refund would still leave a loss of about 90,000.
2. **53% of courier shifts have no matching delivery**, up to 146,544 in pay. This is an upper limit, because the sheet holds planned shifts and couriers also deliver outside them.
3. **1,927 paid orders have no recorded delivery**, worth about 151,000. They may be undelivered, or their status was never updated.
4. **The app and the marketing sheet disagree on promos.** All 4,283 promo orders got 15% off, up to 7.00, whatever the code. The sheet gives a different rule for each code.
5. **Promos show no sign of bringing customers back.** Of customers whose first October order used a promo, 84% ordered again within 7 days. Without a promo it was 85%.
6. **15.5% of deliveries take over 60 minutes.** Late orders take 22 minutes longer: about 11 more on the road and 10 more between the start of cooking and pickup. The trips themselves are not longer in distance.
7. **City and cuisine matter more than the hour.** Porto is late most often (17.8%) and Lisbon least (12.9%). Pizza, Thai and tacos are late about 17% of the time, sushi 11.8%. There is no clear rush-hour pattern, and cancellations stay between 6.5% and 8.4% for every cuisine.

### Recommendations

1. **Match courier shifts to demand**, starting with Coimbra, where 66% of shifts have no matching delivery.
2. **Check the 1,927 paid orders** with no recorded delivery, and refund customers where needed.
3. **Agree one set of promo rules** between marketing and the app, then test whether each code brings extra orders.
4. **Work on pickup and road time**, starting with Porto and with the restaurants that take longest.

## Project structure

```
├── .github/workflows/     CI checks, and CD to publish the image
├── airflow/
│   ├── dags/              the daily pipeline
│   └── plugins/           Slack failure alerts
├── dbt/
│   ├── cdebite/           models, tests, snapshot, macros
│   └── run_dbt.sh         gets the Snowflake key, runs dbt, deletes the key
├── docs/slides/           management presentation
├── ingestion/             Python package: extract and load
├── scripts/               image smoke test, source checks
├── terraform/
│   ├── bootstrap/         bucket for the Terraform state
│   └── platform/          AWS and Snowflake resources
├── Dockerfile             one image: Airflow, ingestion and dbt
├── docker-compose.yml     runs Airflow locally
└── Makefile               run `make` to list every command
```

## Getting started

**You need** Docker, uv, Terraform 1.17, the AWS CLI, an AWS account, a Snowflake account and read access to the sources.

1. **Install the Python tools**

   ```bash
   make setup
   ```

2. **Create the infrastructure.** Prepare these first:

   - In both Terraform folders, copy `terraform.tfvars.example` to `terraform.tfvars` and fill it in.
   - Create a Snowflake service user for Terraform by hand, with key-pair login. Its settings are in `terraform/platform/variables.tf`.
   - Create a key pair each for the loader and dbt users in `~/.secrets/snowflake/`.
   - Replace the bucket name in both `backend "s3"` blocks with your own.

   Run bootstrap first, because it creates the bucket that stores the Terraform state. For its very first run, comment out the `backend` block in `terraform/bootstrap/versions.tf`. That file explains how to move the state to S3 afterwards.

   ```bash
   make tf-init TF_DIR=terraform/bootstrap
   make tf-plan TF_DIR=terraform/bootstrap
   make tf-apply TF_DIR=terraform/bootstrap

   make tf-init
   make tf-plan
   make tf-apply
   ```

3. **Store the secrets.** Terraform creates each AWS SSM parameter with a placeholder. Put the real values in with `aws ssm put-parameter --overwrite`:

   | Parameter, under your SSM prefix | Value |
   |---|---|
   | `google/service_account_json` | Google service account key |
   | `snowflake/loader_private_key` | Key of the Snowflake loader user |
   | `snowflake/dbt_private_key` | Key of the Snowflake dbt user |
   | `slack/webhook_url` | Slack incoming webhook |

4. **Create your `.env` file** with `cp .env.example .env`, then fill it in. It is never committed. It needs:

   - **AWS:** `PLATFORM_AWS_PROFILE`, `PLATFORM_AWS_REGION`, `SOURCE_AWS_PROFILE`, `SOURCE_AWS_REGION`, `SOURCE_BUCKET`, `RAW_BUCKET`, `SUPABASE_SSM_PARAM`, `SSM_PREFIX`
   - **Snowflake:** `SNOWFLAKE_ACCOUNT`, `SNOWFLAKE_WAREHOUSE`, `SNOWFLAKE_DATABASE`, `SNOWFLAKE_LOADER_USER`, `SNOWFLAKE_LOADER_ROLE`, `SNOWFLAKE_DBT_USER`, `SNOWFLAKE_DBT_ROLE`
   - **Airflow:** `AIRFLOW_UID`, `AIRFLOW_FERNET_KEY`, `AIRFLOW_JWT_SECRET`, `AIRFLOW_API_SECRET_KEY`, `AIRFLOW_ADMIN_USER`, `AIRFLOW_ADMIN_PASSWORD`

5. **Start Airflow**

   ```bash
   make build
   make init
   make up
   make dag-dbt-debug   # checks the key and the Snowflake connection
   ```

6. **Run the pipeline.** Open `http://localhost:8080` and switch on `cdebite_pipeline`. Airflow then processes every past day in order.

## CI/CD

| Workflow | When | What it does |
|---|---|---|
| CI | Pushes to other branches, and pull requests | ruff, Terraform formatting, `dbt parse` |
| CD | Pushes to `main` | The CI checks, then builds, tests and publishes the image |

Images are published to `ghcr.io/tboy4all/cdebite-data-platform` with two tags: the commit ID, to return to an exact version, and `latest`.

## Security

- Secrets live in AWS SSM Parameter Store, not in Git, the Docker image or the Terraform state.
- The pipeline's AWS user can reach only the raw bucket and its own SSM parameters.
- Loading and transforming use separate Snowflake users and roles, both with key-pair login.
- CI needs no cloud credentials.

## Assumptions

**Confirmed by the project lead**

- Timestamps in the Google Sheets are in UTC.
- A delivery is late after 60 minutes. This is an analysis rule, not a customer promise.

**Our own, still to be confirmed by the business**

- CDEBite, not the restaurant, pays for promo discounts.
- Commission is calculated on the food subtotal.
- Courier cost is shared: a city's shift pay for the day is divided by its delivered orders, plus the average peak bonus.
- Order items never change after they are created.
- GPS points with accuracy worse than 50 metres are ignored.

## Known limits

- **Order history:** Postgres keeps only the current version of a row, so changes made before our first load cannot be recovered. The same is true for couriers.
- **App sessions:** the data contains almost only sessions that ended in an order, so it cannot show where customers leave.
- **Late files:** if new event files arrive for a day that is already loaded, that day must be run again.
- **Networking:** there is no private network (VPC) to manage, because Snowflake is a managed service and Airflow runs locally. Snowflake logins are protected by keys, but are not yet limited to known IP addresses.
- **Hosting:** Airflow runs on one laptop. If it is off, nothing runs and no alert is sent.
- **Tests run after a table is built**, so a failed test does not undo bad data.

**Next improvements:** an outside monitor that alerts when no run happens, a check for unusually low row counts, and building in a separate schema before publishing.

## Cost and shutdown

The Snowflake warehouse is the smallest size and suspends after 60 seconds. Airflow runs locally at no cloud cost.

- **Stop Airflow:** `make down`
- **Remove the cloud resources:** empty the S3 buckets, then run `terraform -chdir=terraform/platform destroy`. This deletes all loaded data. Remove `terraform/bootstrap` last, because it holds the state.
