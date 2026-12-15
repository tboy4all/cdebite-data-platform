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

resource "aws_ssm_parameter" "snowflake_private_key" {
  name        = "${local.ssm_prefix}/snowflake/private_key"
  description = "PEM private key for the Snowflake pipeline user (key-pair auth)."
  type        = "SecureString"
  value       = "PLACEHOLDER_set_with_cli"

  lifecycle {
    ignore_changes = [value]
  }
}
