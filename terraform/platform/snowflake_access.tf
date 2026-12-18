# =============================================================================
# Snowflake access: roles + grants (owned/managed by SECURITYADMIN)
# =============================================================================
# Every resource here uses  provider = snowflake.security
# SYSADMIN built the objects (snowflake.tf). SECURITYADMIN decides who uses them.
# SECURITYADMIN can grant on objects it doesn't own because it has MANAGE GRANTS.

# --- 1. Functional roles ----------------------------------------------------
locals {
  snowflake_roles = {
    LOADER      = "Ingestion: creates and loads tables in RAW via COPY INTO."
    TRANSFORMER = "dbt: reads RAW, builds STAGING/INTERMEDIATE/MARTS/SNAPSHOTS."
    REPORTER    = "BI and analysts: read-only on MARTS."
  }
}

resource "snowflake_account_role" "this" {
  provider = snowflake.security
  for_each = local.snowflake_roles

  name    = each.key
  comment = each.value
}

# --- 2. Role hierarchy: every custom role rolls up to SYSADMIN --------------
# Snowflake's recommendation. Without this, tables owned by LOADER/TRANSFORMER
# would be invisible to SYSADMIN (and so to ACCOUNTADMIN, which sits above it).
resource "snowflake_grant_account_role" "to_sysadmin" {
  provider = snowflake.security
  for_each = snowflake_account_role.this

  role_name        = each.value.name
  parent_role_name = "SYSADMIN"
}

# --- 3. Compute + database entry: all three roles need these ----------------
# USAGE on the warehouse = can run queries (and auto-resume it). No OPERATE/MODIFY.
resource "snowflake_grant_privileges_to_account_role" "warehouse_usage" {
  provider = snowflake.security
  for_each = snowflake_account_role.this

  account_role_name = each.value.name
  privileges        = ["USAGE"]
  on_account_object {
    object_type = "WAREHOUSE"
    object_name = snowflake_warehouse.main.name
  }
}

# USAGE on the database = can see what's inside (it doesn't grant anything inside it).
resource "snowflake_grant_privileges_to_account_role" "database_usage" {
  provider = snowflake.security
  for_each = snowflake_account_role.this

  account_role_name = each.value.name
  privileges        = ["USAGE"]
  on_account_object {
    object_type = "DATABASE"
    object_name = snowflake_database.cdebite.name
  }
}

# --- 4. Schema-level privileges: the access matrix --------------------------
# Key = "ROLE.SCHEMA" so each grant has a stable, readable address in state.
# CREATE VIEW for TRANSFORMER: dbt views, plus the temporary views that
# incremental models build during a merge.
locals {
  schema_grants = {
    "LOADER.RAW"               = { role = "LOADER", schema = "RAW", privileges = ["USAGE", "CREATE TABLE"] }
    "TRANSFORMER.RAW"          = { role = "TRANSFORMER", schema = "RAW", privileges = ["USAGE"] }
    "TRANSFORMER.STAGING"      = { role = "TRANSFORMER", schema = "STAGING", privileges = ["USAGE", "CREATE TABLE", "CREATE VIEW"] }
    "TRANSFORMER.INTERMEDIATE" = { role = "TRANSFORMER", schema = "INTERMEDIATE", privileges = ["USAGE", "CREATE TABLE", "CREATE VIEW"] }
    "TRANSFORMER.MARTS"        = { role = "TRANSFORMER", schema = "MARTS", privileges = ["USAGE", "CREATE TABLE", "CREATE VIEW"] }
    "TRANSFORMER.SNAPSHOTS"    = { role = "TRANSFORMER", schema = "SNAPSHOTS", privileges = ["USAGE", "CREATE TABLE", "CREATE VIEW"] }
    "REPORTER.MARTS"           = { role = "REPORTER", schema = "MARTS", privileges = ["USAGE"] }
  }
}

resource "snowflake_grant_privileges_to_account_role" "schema" {
  provider = snowflake.security
  for_each = local.schema_grants

  # Refer to the resources (not plain strings) so Terraform creates the role
  # and the schema before the grant.
  account_role_name = snowflake_account_role.this[each.value.role].name
  privileges        = each.value.privileges
  on_schema {
    schema_name = snowflake_schema.this[each.value.schema].fully_qualified_name
  }
}

# --- 5. Future grants: read access to tables that don't exist yet -----------
# The schemas are managed access, so table owners (LOADER, TRANSFORMER) can't
# grant SELECT themselves. Instead SECURITYADMIN says once: "any table created
# here from now on is readable by role X". dbt's `create or replace table`
# makes a new table on each run, and the future grant applies to each new table.
locals {
  future_select_grants = {
    "TRANSFORMER.RAW.TABLES" = { role = "TRANSFORMER", schema = "RAW", object_type_plural = "TABLES" }
    "REPORTER.MARTS.TABLES"  = { role = "REPORTER", schema = "MARTS", object_type_plural = "TABLES" }
    "REPORTER.MARTS.VIEWS"   = { role = "REPORTER", schema = "MARTS", object_type_plural = "VIEWS" }
  }
}

resource "snowflake_grant_privileges_to_account_role" "future_select" {
  provider = snowflake.security
  for_each = local.future_select_grants

  account_role_name = snowflake_account_role.this[each.value.role].name
  privileges        = ["SELECT"]
  on_schema_object {
    future {
      object_type_plural = each.value.object_type_plural
      in_schema          = snowflake_schema.this[each.value.schema].fully_qualified_name
    }
  }
}

# --- 6. Pipeline service users: one per job, one role each ------------------
# TYPE = SERVICE (snowflake_service_user): no password and no MFA possible,
# key-pair login only. That's the right type for machines.
locals {
  pipeline_users = {
    LOADER_SVC = { role = "LOADER", pub_key = "~/.secrets/snowflake/loader_rsa_key.pub", comment = "Airflow ingestion (COPY INTO RAW)." }
    DBT_SVC    = { role = "TRANSFORMER", pub_key = "~/.secrets/snowflake/dbt_rsa_key.pub", comment = "Airflow dbt runs." }
  }

  # Snowflake wants only the base64 body of the public key, without the
  # "-----BEGIN/END PUBLIC KEY-----" lines and without newlines. This keeps every
  # line except the header/footer and joins them into one string.
  pipeline_pub_keys = {
    for user, cfg in local.pipeline_users :
    user => join("", [
      for line in split("\n", trimspace(file(pathexpand(cfg.pub_key)))) :
      line if !startswith(line, "-----")
    ])
  }
}

# Users are created by SECURITYADMIN (it inherits USERADMIN).
resource "snowflake_service_user" "pipeline" {
  provider = snowflake.security
  for_each = local.pipeline_users

  name    = each.key
  comment = each.value.comment

  # Public key only. It isn't secret, so it's fine in Terraform state.
  # The private key never passes through Terraform.
  rsa_public_key = local.pipeline_pub_keys[each.key]

  # Defaults let connections work without USE ROLE / USE WAREHOUSE.
  # A default role does nothing unless the role is also GRANTED (below).
  default_role      = snowflake_account_role.this[each.value.role].name
  default_warehouse = snowflake_warehouse.main.name

  # New Snowflake users default to "secondary roles = ALL", which turns on every
  # granted role at the same time. Each user has only one role, but setting NONE
  # makes "one user = one role" explicit.
  default_secondary_roles_option = "NONE"
}

# The grant that actually gives each user its role.
resource "snowflake_grant_account_role" "pipeline_user" {
  provider = snowflake.security
  for_each = local.pipeline_users

  role_name = snowflake_account_role.this[each.value.role].name
  user_name = snowflake_service_user.pipeline[each.key].name
}