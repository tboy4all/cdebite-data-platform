# =============================================================================
# ssm.tf: where the pipeline finds its config and secrets at runtime.
#
# Secrets pattern: Terraform creates the parameter (name, type, permissions)
# with a PLACEHOLDER value. You then put the real secret in with the CLI.
# `ignore_changes = [value]` stops Terraform from overwriting it later.
# Result: the real secret is never in Git and never in the Terraform state.
# =============================================================================

# --- Non-secret config: plain String, value managed by Terraform ------------
resource "aws_ssm_parameter" "raw_bucket" {
  name        = "${local.ssm_prefix}/config/raw_bucket"
  description = "Name of the raw data lake bucket."
  type        = "String"
  value       = aws_s3_bucket.raw.bucket
}

# --- Secrets: SecureString (encrypted with KMS), value set by hand ----------
resource "aws_ssm_parameter" "google_service_account" {
  name        = "${local.ssm_prefix}/google/service_account_json"
  description = "Google service-account JSON key used to read the 4 Sheets."
  type        = "SecureString"
  value       = "PLACEHOLDER_set_with_cli"

  lifecycle {
    ignore_changes = [value]
  }
}

# Anyone who has this URL can post to our Slack channel, so it is a secret.
resource "aws_ssm_parameter" "slack_webhook" {
  name        = "${local.ssm_prefix}/slack/webhook_url"
  description = "Slack incoming webhook for pipeline failure alerts."
  type        = "SecureString"
  value       = "PLACEHOLDER_set_with_cli"

  lifecycle {
    ignore_changes = [value]
  }
}

# One SecureString per Snowflake service user. Each user has its own key, so
# each key can be rotated on its own (the reason we chose two users).
# Key of the map = short name used in the parameter path.
locals {
  snowflake_key_params = {
    loader = "PKCS#8 private key for Snowflake user LOADER_SVC (ingestion, role LOADER)."
    dbt    = "PKCS#8 private key for Snowflake user DBT_SVC (dbt, role TRANSFORMER)."
  }
}

resource "aws_ssm_parameter" "snowflake_private_key" {
  for_each = local.snowflake_key_params

  # -> /cdebite/taiye/snowflake/loader_private_key and .../dbt_private_key
  name        = "${local.ssm_prefix}/snowflake/${each.key}_private_key"
  description = each.value
  type        = "SecureString"
  value       = "PLACEHOLDER_set_with_cli"

  lifecycle {
    ignore_changes = [value]
  }
}
