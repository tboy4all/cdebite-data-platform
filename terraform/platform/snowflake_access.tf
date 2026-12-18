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