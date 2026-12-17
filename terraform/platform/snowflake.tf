# =============================================================================
# Snowflake: compute + storage containers (owned by SYSADMIN = default provider)
# =============================================================================
# Names are UPPERCASE on purpose. The provider wraps names in double quotes, and
# in Snowflake quoted identifiers are case-sensitive. "cdebite" (lowercase) would
# then have to be written with quotes forever, in dbt, in SQL, everywhere.
# UPPERCASE quoted == unquoted, so normal SQL like `use database cdebite` just works.

# --- Warehouse (compute) ----------------------------------------------------
# One XSMALL warehouse for loading, dbt and BI. At this data size a second
# warehouse would only add cost. Splitting by workload is a later optimisation.
resource "snowflake_warehouse" "main" {
  name           = "CDEBITE_WH"
  warehouse_size = "XSMALL"

  # Cost guards for the trial credits:
  # suspend after 60s idle (billing is per second, with a 60s minimum per resume)...
  auto_suspend = 60
  # ...and wake up automatically when a query arrives. In provider v2 this is a
  # STRING ("true"/"false"), not a bool, so the provider can tell
  # "not set" apart from "false".
  auto_resume = "true"
  # Don't start (and bill) the moment Terraform creates it.
  initially_suspended = true

  # Kill any query running over 1 hour, so a runaway query can't burn credits.
  statement_timeout_in_seconds = 3600

  comment = "CDEBite: shared compute for loading, dbt and reporting. Managed by Terraform."
}

# --- Database (storage container) -------------------------------------------
resource "snowflake_database" "cdebite" {
  name = "CDEBITE"

  # Time Travel: how many days you can UNDROP or query old versions of data.
  # Enterprise allows up to 90, but every retained day costs storage. Raw data
  # can be reloaded from S3 anyway, so 1 day is enough here.
  data_retention_time_in_days = 1

  comment = "CDEBite analytics warehouse. Managed by Terraform."
}


